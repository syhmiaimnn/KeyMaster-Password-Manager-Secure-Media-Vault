import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'native_engine.dart';

/// Which code does the cryptography right now.
enum EngineKind { rust, dart }

/// What [CryptoService.prepareEngine] found. The engine status screen shows it.
class EngineStatus {
  const EngineStatus({
    required this.kind,
    required this.detail,
    this.abiVersion,
    this.startupChecks = 0,
    this.startupMilliseconds = 0,
  });

  final EngineKind kind;

  /// One sentence in plain words: why this engine is the one in use.
  final String detail;

  /// The interface version of the Rust library, when it is in use.
  final int? abiVersion;

  /// How many start-up checks passed, and how long they took.
  final int startupChecks;
  final int startupMilliseconds;

  String get label => kind == EngineKind.rust ? 'Rust engine' : 'Dart code';
}

/// All cryptography for KeyMaster lives in this one class, so the rest of
/// the app never handles ciphers directly.
///
/// Since Tier 2 the work is done by the Rust engine (engine/ in the repository)
/// when it is installed and passes its start-up checks, and by the Dart code
/// below when it is not. Both write and read exactly the same bytes, so a vault
/// made with one opens with the other. Call [prepareEngine] once when the app
/// starts. Until then, and in the unit tests, the Dart code is used.
class CryptoService {
  static final AesGcm _aes = AesGcm.with256bits();
  static const int _nonceLength = 12;
  static const int _macLength = 16;

  // The Argon2id settings of the app (see deriveUnlockKey).
  static const int _argonMemoryKib = 19456; // 19 MiB
  static const int _argonIterations = 2;
  static const int _argonLanes = 1;
  static const int _unlockKeyLength = 32;

  // ---------------------------------------------------------------
  // Tier 2: the Rust engine
  // ---------------------------------------------------------------

  // These belong to the main isolate. A background isolate has its own copy
  // of every static field, so the background methods below receive the
  // answer as plain values and open the library again themselves.
  static NativeEngine? _engine;
  static String? _enginePath;
  static EngineStatus _status = const EngineStatus(
    kind: EngineKind.dart,
    detail: 'The Rust engine has not been loaded, so the Dart code is used.',
  );

  /// What [prepareEngine] decided.
  static EngineStatus get engineStatus => _status;

  /// Loads the Rust engine and tests it against known answers made by OpenSSL
  /// and the reference Argon2 library. Only an engine that passes every check
  /// is used. Otherwise the Dart code is used, so a missing or broken library
  /// can never lock anyone out of the vault. This never throws.
  ///
  /// [libraryPath] is for tests. Leave it out in the app.
  static void prepareEngine({String? libraryPath}) {
    _engine = null;
    _enginePath = null;
    try {
      final opened = NativeEngine.tryOpen(libraryPath: libraryPath);
      final engine = opened.engine;
      if (engine == null) {
        _status = EngineStatus(
          kind: EngineKind.dart,
          detail: opened.problem ?? 'The Rust engine could not be loaded.',
        );
        return;
      }

      final watch = Stopwatch()..start();
      final checks = engine.runChecks();
      watch.stop();
      final failed = checks.where((check) => !check.passed).toList();
      if (failed.isNotEmpty) {
        _status = EngineStatus(
          kind: EngineKind.dart,
          detail: 'The Rust engine failed a start-up check '
              '(${failed.first.name}), so the Dart code is used.',
          abiVersion: engine.abiVersion,
        );
        return;
      }

      _engine = engine;
      _enginePath = libraryPath;
      _status = EngineStatus(
        kind: EngineKind.rust,
        detail: 'The Rust engine is loaded and passed ${checks.length} '
            'start-up checks.',
        abiVersion: engine.abiVersion,
        startupChecks: checks.length,
        startupMilliseconds: watch.elapsedMilliseconds,
      );
    } catch (error) {
      _engine = null;
      _enginePath = null;
      _status = EngineStatus(
        kind: EngineKind.dart,
        detail: 'The Rust engine could not be started ($error), so the Dart '
            'code is used.',
      );
    }
  }

  /// Back to the Dart code. For tests.
  @visibleForTesting
  static void resetEngine() {
    _engine = null;
    _enginePath = null;
    _status = const EngineStatus(
      kind: EngineKind.dart,
      detail: 'The Rust engine has not been loaded, so the Dart code is used.',
    );
  }

  /// Runs the engine's known-answer checks in a background isolate. [full]
  /// adds the Argon2id case with the real 19 MiB settings. Gives an empty
  /// list when the Rust engine is not in use.
  static Future<List<EngineCheck>> runEngineChecks({bool full = true}) {
    if (_engine == null) return Future.value(const <EngineCheck>[]);
    final path = _enginePath;
    return Isolate.run<List<EngineCheck>>(() {
      final engine = NativeEngine.openLibrary(libraryPath: path);
      if (engine == null) return const <EngineCheck>[];
      return engine.runChecks(full: full);
    });
  }

  static Uint8List _asBytes(List<int> data) {
    return data is Uint8List ? data : Uint8List.fromList(data);
  }

  // ---------------------------------------------------------------
  // Random bytes
  // ---------------------------------------------------------------

  /// Cryptographically secure random bytes (salts and the vault key).
  Uint8List randomBytes(int length) {
    final engine = _engine;
    if (engine != null && length > 0) {
      try {
        return engine.randomBytes(length);
      } catch (_) {
        // Both sources are secure. Use the Dart one below.
      }
    }
    final rng = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => rng.nextInt(256)),
    );
  }

  // ---------------------------------------------------------------
  // PIN to key
  // ---------------------------------------------------------------

  /// PIN + salt -> 32-byte unlock key, using Argon2id.
  /// It runs in a background isolate so the screen does not freeze.
  /// Debug builds are several times slower than release builds. If the
  /// pause bothers you, test with `flutter run --release` instead of
  /// lowering these numbers.
  Future<Uint8List> deriveUnlockKey(String pin, Uint8List salt) {
    return _derive(pin, salt, native: _engine != null);
  }

  /// One Argon2id derivation, by the Rust engine ([native] true) or by the
  /// Dart code. Both give the same key.
  static Future<Uint8List> _derive(
    String pin,
    Uint8List salt, {
    required bool native,
  }) {
    final path = _enginePath;
    return Isolate.run<Uint8List>(() async {
      if (native) {
        final engine = NativeEngine.openLibrary(libraryPath: path);
        if (engine != null) {
          try {
            return engine.argon2id(
              password: Uint8List.fromList(utf8.encode(pin)),
              salt: salt,
              memoryKib: _argonMemoryKib,
              iterations: _argonIterations,
              lanes: _argonLanes,
              length: _unlockKeyLength,
            );
          } on NativeEngineException {
            // Use the Dart code below.
          }
        }
      }
      final argon2 = Argon2id(
        memory: _argonMemoryKib, // 19 MiB (the unit is 1 KiB blocks)
        parallelism: _argonLanes,
        iterations: _argonIterations,
        hashLength: _unlockKeyLength,
      );
      final key = await argon2.deriveKeyFromPassword(
        password: pin,
        nonce: salt,
      );
      return Uint8List.fromList(await key.extractBytes());
    });
  }

  // ---------------------------------------------------------------
  // AES-256-GCM (shared by the methods below)
  // ---------------------------------------------------------------

  /// nonce (12) + ciphertext + tag (16). [engine] null means the Dart code.
  static Future<Uint8List> _sealBytes(
    NativeEngine? engine,
    List<int> plainText,
    Uint8List key,
    List<int> aad,
  ) async {
    if (engine != null) {
      try {
        return engine.seal(key, _asBytes(plainText), aad: _asBytes(aad));
      } on NativeEngineException {
        // Use the Dart code below. It reports the problem in its own way.
      }
    }
    final box = await _aes.encrypt(
      plainText,
      secretKey: SecretKey(key),
      aad: aad,
    );
    final out = BytesBuilder(copy: false)
      ..add(box.nonce)
      ..add(box.cipherText)
      ..add(box.mac.bytes);
    return out.takeBytes();
  }

  /// Reverses [_sealBytes]. Throws if the key or [aad] is wrong, or if even
  /// one byte was changed.
  static Future<Uint8List> _openBytes(
    NativeEngine? engine,
    Uint8List packed,
    Uint8List key,
    List<int> aad,
  ) async {
    if (packed.length < _nonceLength + _macLength) {
      throw const FormatException('Encrypted data is too short');
    }
    if (engine != null) {
      try {
        return engine.open(key, packed, aad: _asBytes(aad));
      } on NativeEngineException catch (error) {
        // A wrong key or changed data is the answer. Do not try again.
        if (error.isAuthenticationFailure) rethrow;
        // Anything else: use the Dart code below.
      }
    }
    final box = SecretBox(
      Uint8List.sublistView(packed, _nonceLength, packed.length - _macLength),
      nonce: Uint8List.sublistView(packed, 0, _nonceLength),
      mac: Mac(Uint8List.sublistView(packed, packed.length - _macLength)),
    );
    final clear = await _aes.decrypt(
      box,
      secretKey: SecretKey(key),
      aad: aad,
    );
    return Uint8List.fromList(clear);
  }

  /// AES-256-GCM. Returns base64 of: nonce (12 bytes) + ciphertext + tag (16 bytes).
  /// [aad] is extra data that is checked but not encrypted. It ties the
  /// ciphertext to its purpose, so the wrapped key cannot be swapped in
  /// as if it were the item list.
  Future<String> encrypt(
    List<int> plainText,
    Uint8List key, {
    List<int> aad = const [],
  }) async {
    final packed = await _sealBytes(_engine, plainText, key, aad);
    return base64Encode(packed);
  }

  /// Reverses [encrypt]. Throws if the key is wrong or the data was changed.
  Future<Uint8List> decrypt(
    String packed,
    Uint8List key, {
    List<int> aad = const [],
  }) async {
    // async, so a damaged base64 text fails the Future, as it always did.
    return _openBytes(_engine, base64Decode(packed), key, aad);
  }

  // ---------------------------------------------------------------
  // Phase 2: raw bytes for photo files
  // ---------------------------------------------------------------

  /// Same cipher as [encrypt], but the result is raw bytes:
  /// nonce (12) + ciphertext + tag (16). No base64, so files stay small.
  Future<Uint8List> encryptToBytes(
    List<int> plainText,
    Uint8List key, {
    List<int> aad = const [],
  }) {
    return _sealBytes(_engine, plainText, key, aad);
  }

  /// Reverses [encryptToBytes]. Throws if the key or [aad] is wrong, or if
  /// even one byte of the file was changed.
  Future<Uint8List> decryptFromBytes(
    Uint8List packed,
    Uint8List key, {
    List<int> aad = const [],
  }) {
    return _openBytes(_engine, packed, key, aad);
  }

  /// [encryptToBytes] in a background isolate. Use this for whole photos.
  Future<Uint8List> encryptToBytesInBackground(
    List<int> plainText,
    Uint8List key, {
    List<int> aad = const [],
  }) {
    final native = _engine != null;
    final path = _enginePath;
    return Isolate.run<Uint8List>(() {
      final engine = native ? NativeEngine.openLibrary(libraryPath: path) : null;
      return _sealBytes(engine, plainText, key, aad);
    });
  }

  /// [decryptFromBytes] in a background isolate. Use this for whole photos.
  Future<Uint8List> decryptFromBytesInBackground(
    Uint8List packed,
    Uint8List key, {
    List<int> aad = const [],
  }) {
    final native = _engine != null;
    final path = _enginePath;
    return Isolate.run<Uint8List>(() {
      final engine = native ? NativeEngine.openLibrary(libraryPath: path) : null;
      return _openBytes(engine, packed, key, aad);
    });
  }

  // ---------------------------------------------------------------
  // New in Phase 4
  // ---------------------------------------------------------------

  /// SHA-256 of [data]. The recovery phrase uses it for its checksum, which
  /// catches a mistyped word before any key is derived.
  /// (Still the Dart code. The Rust engine does not do hashing yet.)
  Future<Uint8List> sha256(List<int> data) async {
    final hash = await Sha256().hash(data);
    return Uint8List.fromList(hash.bytes);
  }

  /// Times [runs] rounds of Argon2id key derivation with the real settings and
  /// returns the milliseconds each round took. This is the main cost of
  /// unlocking, so it is the number to report for the "unlock speed"
  /// requirement (NFR4). It uses the engine that [engineStatus] names.
  ///
  /// A round starts [parallel] derivations at the same time and waits for all
  /// of them. Since Phase 7 an unlock checks both vault slots at once, so the
  /// speed test uses 2 to measure what the user really waits.
  Future<List<int>> benchmarkKeyDerivation(int runs, {int parallel = 1}) {
    return _benchmark(runs, parallel, native: _engine != null);
  }

  /// [benchmarkKeyDerivation] with one chosen engine, for the engine status
  /// screen. Asking for the Rust engine when it is not in use is an error.
  Future<List<int>> benchmarkEngine(
    int runs, {
    required bool native,
    int parallel = 1,
  }) {
    if (native && _engine == null) {
      throw StateError('The Rust engine is not in use.');
    }
    return _benchmark(runs, parallel, native: native);
  }

  Future<List<int>> _benchmark(
    int runs,
    int parallel, {
    required bool native,
  }) async {
    final salt = randomBytes(16);
    final results = <int>[];
    for (var i = 0; i < runs; i++) {
      final watch = Stopwatch()..start();
      await Future.wait([
        for (var k = 0; k < parallel; k++)
          _derive('benchmark-pin', salt, native: native),
      ]);
      watch.stop();
      results.add(watch.elapsedMilliseconds);
    }
    return results;
  }

  /// Derives one key with the Rust engine and one with the Dart code, from the
  /// same PIN and salt and the real settings, and says whether they are equal.
  /// They must be: that is what lets a vault open with either engine.
  Future<bool> enginesAgree() async {
    if (_engine == null) {
      throw StateError('The Rust engine is not in use.');
    }
    final salt = randomBytes(16);
    final fromRust = await _derive('agree-check-pin', salt, native: true);
    final fromDart = await _derive('agree-check-pin', salt, native: false);
    return sameBytes(fromRust, fromDart);
  }
}
