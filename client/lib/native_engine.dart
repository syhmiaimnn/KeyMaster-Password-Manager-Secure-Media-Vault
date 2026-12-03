import 'dart:ffi';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'engine_vectors.dart';

/// Decodes lowercase or uppercase hex text ("0aff...") into bytes.
Uint8List hexToBytes(String hex) {
  if (hex.length.isOdd) {
    throw FormatException('A hex text needs an even number of digits.', hex);
  }
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

/// True when both lists hold the same numbers in the same order.
bool sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The engine said no. [code] is the number the Rust library returned.
/// The numbers are fixed: they are tested in engine/tests/ffi.rs.
class NativeEngineException implements Exception {
  const NativeEngineException(this.code, this.message);

  static const int nullPointer = -1;
  static const int badKeyLength = -2;
  static const int bufferTooSmall = -3;
  static const int authenticationFailed = -4;
  static const int badParameters = -5;
  static const int randomFailure = -6;
  static const int internal = -7;
  static const int inputTooShort = -8;

  final int code;
  final String message;

  /// The key was wrong, or the data (or its AAD) was changed.
  bool get isAuthenticationFailure => code == authenticationFailed;

  static String describe(int code) {
    switch (code) {
      case nullPointer:
        return 'A required pointer was null.';
      case badKeyLength:
        return 'The key must be exactly 32 bytes.';
      case bufferTooSmall:
        return 'The output buffer was too small.';
      case authenticationFailed:
        return 'The key is wrong or the data was changed.';
      case badParameters:
        return 'The numbers given to Argon2id are outside the allowed limits.';
      case randomFailure:
        return 'The system could not give random bytes.';
      case internal:
        return 'The engine stopped because of an internal error.';
      case inputTooShort:
        return 'The encrypted data is too short.';
      default:
        return 'Unknown engine error $code.';
    }
  }

  @override
  String toString() => 'NativeEngineException($code): $message';
}

/// The result of one start-up or self-test check.
class EngineCheck {
  const EngineCheck({
    required this.name,
    required this.passed,
    required this.milliseconds,
    this.detail,
  });

  final String name;
  final bool passed;
  final int milliseconds;

  /// What went wrong, when [passed] is false and an error was thrown.
  final String? detail;
}

// The C signatures of engine/src/ffi.rs. usize is the size of a pointer on
// every Android CPU the engine is built for, so Dart's IntPtr matches it.
typedef _AbiNative = Uint32 Function();
typedef _AbiDart = int Function();

typedef _RandomNative = Int32 Function(Pointer<Uint8> out, IntPtr outLen);
typedef _RandomDart = int Function(Pointer<Uint8> out, int outLen);

typedef _CryptNative = Int32 Function(
  Pointer<Uint8> key,
  IntPtr keyLen,
  Pointer<Uint8> aad,
  IntPtr aadLen,
  Pointer<Uint8> input,
  IntPtr inputLen,
  Pointer<Uint8> out,
  IntPtr outCapacity,
  Pointer<IntPtr> outLen,
);
typedef _CryptDart = int Function(
  Pointer<Uint8> key,
  int keyLen,
  Pointer<Uint8> aad,
  int aadLen,
  Pointer<Uint8> input,
  int inputLen,
  Pointer<Uint8> out,
  int outCapacity,
  Pointer<IntPtr> outLen,
);

typedef _ArgonNative = Int32 Function(
  Pointer<Uint8> password,
  IntPtr passwordLen,
  Pointer<Uint8> salt,
  IntPtr saltLen,
  Uint32 memoryKib,
  Uint32 iterations,
  Uint32 lanes,
  Pointer<Uint8> out,
  IntPtr outLen,
);
typedef _ArgonDart = int Function(
  Pointer<Uint8> password,
  int passwordLen,
  Pointer<Uint8> salt,
  int saltLen,
  int memoryKib,
  int iterations,
  int lanes,
  Pointer<Uint8> out,
  int outLen,
);

/// A copy of some bytes in native memory. [dispose] wipes it and frees it, so
/// a key or a PIN does not stay behind in memory the engine used.
class _Buf {
  _Buf._(this.pointer, this.length);

  /// A copy of [data]. Null or empty gives a null pointer with length 0, which
  /// the engine accepts for an empty buffer.
  factory _Buf.copyOf(Uint8List? data) {
    if (data == null || data.isEmpty) return _Buf._(nullptr, 0);
    final pointer = calloc<Uint8>(data.length);
    pointer.asTypedList(data.length).setAll(0, data);
    return _Buf._(pointer, data.length);
  }

  /// [length] zero bytes, for the engine to write into.
  factory _Buf.zeros(int length) {
    if (length <= 0) return _Buf._(nullptr, 0);
    return _Buf._(calloc<Uint8>(length), length);
  }

  final Pointer<Uint8> pointer;
  final int length;

  Uint8List copyOut([int? count]) {
    final n = count ?? length;
    if (n <= 0) return Uint8List(0);
    return Uint8List.fromList(pointer.asTypedList(n));
  }

  void dispose() {
    if (length > 0) {
      pointer.asTypedList(length).fillRange(0, length, 0);
      calloc.free(pointer);
    }
  }
}

/// The Rust crypto engine (engine/ in the repository), called with dart:ffi.
///
/// Use [tryOpen] to load it. It never throws: when the library is missing, has
/// another interface version or cannot be loaded, it gives null and a reason,
/// and the app keeps using the Dart code in CryptoService.
///
/// An instance is not shared between isolates. Each isolate opens its own with
/// [openLibrary]. That is cheap: the system loads the library once.
class NativeEngine {
  NativeEngine._(
    this.libraryPath,
    this.abiVersion,
    this._randomFn,
    this._sealFn,
    this._openFn,
    this._argonFn,
  );

  /// The interface version this Dart code was written for.
  static const int expectedAbiVersion = 1;

  /// Android finds this name in the app's native libraries (jniLibs).
  static const String defaultLibraryName = 'libkeymaster_engine.so';

  static const int keyLength = 32;
  static const int nonceLength = 12;
  static const int tagLength = 16;

  /// nonce + tag: what a sealed message is longer than its text.
  static const int overhead = nonceLength + tagLength;

  final String libraryPath;
  final int abiVersion;

  final _RandomDart _randomFn;
  final _CryptDart _sealFn;
  final _CryptDart _openFn;
  final _ArgonDart _argonFn;

  /// Loads the library. [libraryPath] is for tests and for Linux; leave it out
  /// on Android. Does not test the engine: see [runChecks].
  static ({NativeEngine? engine, String? problem}) tryOpen({String? libraryPath}) {
    if (libraryPath == null && !(Platform.isAndroid || Platform.isLinux)) {
      return (
        engine: null,
        problem: 'The Rust engine is built for Android only. '
            'This platform uses the Dart code.',
      );
    }
    final path = libraryPath ?? defaultLibraryName;
    try {
      final library = DynamicLibrary.open(path);
      final abi = library.lookupFunction<_AbiNative, _AbiDart>(
        'km_engine_abi_version',
      );
      final version = abi();
      if (version != expectedAbiVersion) {
        return (
          engine: null,
          problem: 'The library has interface version $version, but this app '
              'expects $expectedAbiVersion.',
        );
      }
      final engine = NativeEngine._(
        path,
        version,
        library.lookupFunction<_RandomNative, _RandomDart>('km_random_bytes'),
        library.lookupFunction<_CryptNative, _CryptDart>('km_aes256gcm_seal'),
        library.lookupFunction<_CryptNative, _CryptDart>('km_aes256gcm_open'),
        library.lookupFunction<_ArgonNative, _ArgonDart>('km_argon2id'),
      );
      return (engine: engine, problem: null);
    } catch (error) {
      return (
        engine: null,
        problem: 'The library $path could not be loaded ($error).',
      );
    }
  }

  /// [tryOpen] without the reason.
  ///
  /// This is not called `open`, because an instance method [open] (the partner
  /// of [seal]) already has that name and Dart does not allow a static and an
  /// instance member with the same name.
  static NativeEngine? openLibrary({String? libraryPath}) {
    return tryOpen(libraryPath: libraryPath).engine;
  }

  void _check(int code) {
    if (code != 0) {
      throw NativeEngineException(code, NativeEngineException.describe(code));
    }
  }

  /// [length] random bytes from the operating system.
  Uint8List randomBytes(int length) {
    if (length < 0) throw ArgumentError.value(length, 'length');
    if (length == 0) return Uint8List(0);
    final out = _Buf.zeros(length);
    try {
      _check(_randomFn(out.pointer, out.length));
      return out.copyOut();
    } finally {
      out.dispose();
    }
  }

  /// AES-256-GCM. Gives nonce (12) + ciphertext + tag (16), the same layout
  /// CryptoService has always written. The nonce is random and made inside
  /// the engine, so it cannot be reused by mistake.
  Uint8List seal(Uint8List key, Uint8List plain, {Uint8List? aad}) {
    final keyBuf = _Buf.copyOf(key);
    final aadBuf = _Buf.copyOf(aad);
    final plainBuf = _Buf.copyOf(plain);
    final out = _Buf.zeros(plain.length + overhead);
    final written = calloc<IntPtr>();
    try {
      _check(
        _sealFn(
          keyBuf.pointer,
          keyBuf.length,
          aadBuf.pointer,
          aadBuf.length,
          plainBuf.pointer,
          plainBuf.length,
          out.pointer,
          out.length,
          written,
        ),
      );
      return out.copyOut(written.value);
    } finally {
      keyBuf.dispose();
      aadBuf.dispose();
      plainBuf.dispose();
      out.dispose();
      calloc.free(written);
    }
  }

  /// Reverses [seal]. Throws [FormatException] when [sealed] is too short to
  /// be a sealed message, and [NativeEngineException] (with
  /// [NativeEngineException.isAuthenticationFailure]) when the key or the AAD
  /// is wrong or even one byte was changed.
  Uint8List open(Uint8List key, Uint8List sealed, {Uint8List? aad}) {
    if (sealed.length < overhead) {
      throw const FormatException('Encrypted data is too short');
    }
    final keyBuf = _Buf.copyOf(key);
    final aadBuf = _Buf.copyOf(aad);
    final sealedBuf = _Buf.copyOf(sealed);
    final out = _Buf.zeros(sealed.length - overhead);
    final written = calloc<IntPtr>();
    try {
      _check(
        _openFn(
          keyBuf.pointer,
          keyBuf.length,
          aadBuf.pointer,
          aadBuf.length,
          sealedBuf.pointer,
          sealedBuf.length,
          out.pointer,
          out.length,
          written,
        ),
      );
      return out.copyOut(written.value);
    } finally {
      keyBuf.dispose();
      aadBuf.dispose();
      sealedBuf.dispose();
      out.dispose();
      calloc.free(written);
    }
  }

  /// Argon2id (version 1.3). KeyMaster uses 19456 KiB, 2 passes, 1 lane and
  /// 32 bytes. The engine refuses numbers outside its safety limits.
  Uint8List argon2id({
    required Uint8List password,
    required Uint8List salt,
    required int memoryKib,
    required int iterations,
    required int lanes,
    required int length,
  }) {
    const maxUint32 = 0xFFFFFFFF;
    for (final value in [memoryKib, iterations, lanes]) {
      if (value < 0 || value > maxUint32) {
        throw ArgumentError.value(value, 'Argon2id number', 'out of range');
      }
    }
    if (length < 0) throw ArgumentError.value(length, 'length');

    final passwordBuf = _Buf.copyOf(password);
    final saltBuf = _Buf.copyOf(salt);
    final out = _Buf.zeros(length);
    try {
      _check(
        _argonFn(
          passwordBuf.pointer,
          passwordBuf.length,
          saltBuf.pointer,
          saltBuf.length,
          memoryKib,
          iterations,
          lanes,
          out.pointer,
          out.length,
        ),
      );
      return out.copyOut();
    } finally {
      passwordBuf.dispose();
      saltBuf.dispose();
      out.dispose();
    }
  }

  /// Runs known-answer checks. Every reference answer in engine_vectors.dart
  /// was made by OpenSSL or the reference Argon2 library, not by this engine.
  ///
  /// With [full] false it skips the Argon2id case that uses the real 19 MiB
  /// settings, so it is fast enough to run when the app starts.
  List<EngineCheck> runChecks({bool full = false}) {
    final results = <EngineCheck>[];

    void run(String name, bool Function() test) {
      final watch = Stopwatch()..start();
      var passed = false;
      String? detail;
      try {
        passed = test();
      } catch (error) {
        detail = error.toString();
      }
      watch.stop();
      results.add(
        EngineCheck(
          name: name,
          passed: passed,
          milliseconds: watch.elapsedMilliseconds,
          detail: detail,
        ),
      );
    }

    for (final v in aesVectors) {
      run('AES-256-GCM opens: ${v.name}', () {
        final clear = open(
          hexToBytes(v.key),
          hexToBytes(v.sealed),
          aad: hexToBytes(v.aad),
        );
        return sameBytes(clear, hexToBytes(v.plain));
      });
    }

    final testKey = Uint8List.fromList(List<int>.generate(keyLength, (i) => i));
    final testText = Uint8List.fromList([75, 101, 121, 77, 97, 115, 116, 101, 114]);

    run('AES-256-GCM: seal, then open', () {
      final sealed = seal(testKey, testText, aad: Uint8List.fromList([1, 2, 3]));
      if (sealed.length != testText.length + overhead) return false;
      final clear = open(testKey, sealed, aad: Uint8List.fromList([1, 2, 3]));
      return sameBytes(clear, testText);
    });

    run('AES-256-GCM: one changed byte is refused', () {
      final sealed = seal(testKey, testText);
      sealed[sealed.length - 1] ^= 1;
      try {
        open(testKey, sealed);
        return false;
      } on NativeEngineException catch (error) {
        return error.isAuthenticationFailure;
      }
    });

    run('AES-256-GCM: a wrong key is refused', () {
      final sealed = seal(testKey, testText);
      final other = Uint8List.fromList(testKey)..[0] ^= 1;
      try {
        open(other, sealed);
        return false;
      } on NativeEngineException catch (error) {
        return error.isAuthenticationFailure;
      }
    });

    for (final v in argonVectors) {
      final isRealSettings = v.memory > 4096;
      if (isRealSettings && !full) continue;
      run('Argon2id: ${v.name}', () {
        final key = argon2id(
          password: hexToBytes(v.password),
          salt: hexToBytes(v.salt),
          memoryKib: v.memory,
          iterations: v.iterations,
          lanes: v.lanes,
          length: v.length,
        );
        return sameBytes(key, hexToBytes(v.hash));
      });
    }

    run('Random bytes: two draws differ', () {
      final a = randomBytes(32);
      final b = randomBytes(32);
      return !sameBytes(a, b) && !sameBytes(a, Uint8List(32));
    });

    return results;
  }
}
