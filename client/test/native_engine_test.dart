import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:client/crypto_service.dart';
import 'package:client/engine_vectors.dart';
import 'package:client/native_engine.dart';
import 'package:flutter_test/flutter_test.dart';

// The first group needs no library. The second group runs the real Rust
// library through dart:ffi. It runs when KEYMASTER_ENGINE_LIB holds the path
// of libkeymaster_engine.so (GitHub sets it) and is skipped otherwise, for
// example on Windows.

void main() {
  final libraryPath = Platform.environment['KEYMASTER_ENGINE_LIB'];
  final hasLibrary =
      libraryPath != null && libraryPath.isNotEmpty && File(libraryPath).existsSync();
  final skipReason = hasLibrary
      ? null
      : 'Set KEYMASTER_ENGINE_LIB to the path of libkeymaster_engine.so to run '
          'these tests.';

  final crypto = CryptoService();
  final key = Uint8List.fromList(List<int>.generate(32, (i) => i));

  group('without the library', () {
    tearDown(CryptoService.resetEngine);

    test('a missing library gives null and a reason, not a crash', () {
      final opened = NativeEngine.tryOpen(libraryPath: '/no/such/folder/lib.so');
      expect(opened.engine, isNull);
      expect(opened.problem, isNotNull);
    });

    test('prepareEngine falls back to the Dart code', () {
      CryptoService.prepareEngine(libraryPath: '/no/such/folder/lib.so');
      expect(CryptoService.engineStatus.kind, EngineKind.dart);
      expect(CryptoService.engineStatus.detail, isNotEmpty);
    });

    test('encrypting and decrypting still work after a failed prepare', () async {
      CryptoService.prepareEngine(libraryPath: '/no/such/folder/lib.so');
      final packed = await crypto.encrypt(utf8.encode('still works'), key);
      expect(utf8.decode(await crypto.decrypt(packed, key)), 'still works');
    });

    test('hexToBytes reads hex and refuses a damaged text', () {
      expect(hexToBytes('00ff10'), [0, 255, 16]);
      expect(() => hexToBytes('abc'), throwsFormatException);
      expect(() => hexToBytes('zz'), throwsFormatException);
    });
  });

  group('with the Rust library', skip: skipReason, () {
    late NativeEngine engine;

    setUp(() {
      engine = NativeEngine.openLibrary(libraryPath: libraryPath)!;
    });

    tearDown(CryptoService.resetEngine);

    test('opens and reports interface version 1', () {
      expect(engine.abiVersion, 1);
      expect(NativeEngine.expectedAbiVersion, 1);
    });

    test('passes every known-answer check, including the real settings', () {
      final checks = engine.runChecks(full: true);
      final failed = checks.where((c) => !c.passed).map((c) => '${c.name} ${c.detail ?? ''}');
      expect(failed, isEmpty);
      expect(checks.length, greaterThan(10));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('seal then open gives back the text, for many sizes', () {
      for (final size in [0, 1, 15, 16, 17, 1000, 100000]) {
        final plain = Uint8List.fromList(List<int>.generate(size, (i) => i % 251));
        final sealed = engine.seal(key, plain, aad: Uint8List.fromList([9, 8, 7]));
        expect(sealed.length, size + NativeEngine.overhead);
        expect(engine.open(key, sealed, aad: Uint8List.fromList([9, 8, 7])), plain);
      }
    });

    test('every seal uses a new nonce', () {
      final a = engine.seal(key, Uint8List.fromList([1, 2, 3]));
      final b = engine.seal(key, Uint8List.fromList([1, 2, 3]));
      expect(a, isNot(b));
    });

    test('a wrong key, a wrong AAD and a changed byte are refused', () {
      final sealed = engine.seal(key, Uint8List.fromList([5, 6, 7]), aad: Uint8List.fromList([1]));

      final wrongKey = Uint8List.fromList(key)..[0] ^= 1;
      expect(
        () => engine.open(wrongKey, sealed, aad: Uint8List.fromList([1])),
        throwsA(isA<NativeEngineException>().having((e) => e.isAuthenticationFailure, 'auth', true)),
      );
      expect(
        () => engine.open(key, sealed, aad: Uint8List.fromList([2])),
        throwsA(isA<NativeEngineException>().having((e) => e.isAuthenticationFailure, 'auth', true)),
      );
      for (var i = 0; i < sealed.length; i++) {
        final changed = Uint8List.fromList(sealed)..[i] ^= 1;
        expect(
          () => engine.open(key, changed, aad: Uint8List.fromList([1])),
          throwsA(isA<NativeEngineException>()),
          reason: 'byte $i',
        );
      }
    });

    test('too short data and a bad key length are reported', () {
      expect(() => engine.open(key, Uint8List(27)), throwsFormatException);
      expect(
        () => engine.seal(Uint8List(16), Uint8List(1)),
        throwsA(isA<NativeEngineException>().having((e) => e.code, 'code', NativeEngineException.badKeyLength)),
      );
    });

    test('Argon2id refuses numbers outside its limits', () {
      expect(
        () => engine.argon2id(
          password: Uint8List.fromList([1, 2, 3]),
          salt: Uint8List(16),
          memoryKib: 0,
          iterations: 1,
          lanes: 1,
          length: 32,
        ),
        throwsA(isA<NativeEngineException>().having((e) => e.code, 'code', NativeEngineException.badParameters)),
      );
    });

    test('random bytes differ', () {
      expect(engine.randomBytes(32), isNot(engine.randomBytes(32)));
      expect(engine.randomBytes(0), isEmpty);
    });

    test('Rust seals, Dart opens, and the other way round', () async {
      CryptoService.resetEngine(); // the Dart code
      final aad = utf8.encode('keymaster:v1:interop');
      final text = Uint8List.fromList(utf8.encode('both directions'));

      final fromRust = engine.seal(key, text, aad: Uint8List.fromList(aad));
      expect(await crypto.decryptFromBytes(fromRust, key, aad: aad), text);

      final fromDart = await crypto.encryptToBytes(text, key, aad: aad);
      expect(engine.open(key, fromDart, aad: Uint8List.fromList(aad)), text);
    });

    test('CryptoService uses the engine once it is prepared', () async {
      CryptoService.prepareEngine(libraryPath: libraryPath);
      expect(CryptoService.engineStatus.kind, EngineKind.rust);
      expect(CryptoService.engineStatus.abiVersion, 1);

      final packed = await crypto.encrypt(utf8.encode('through the engine'), key);
      expect(utf8.decode(await crypto.decrypt(packed, key)), 'through the engine');

      final photo = Uint8List.fromList(List<int>.generate(50000, (i) => i % 256));
      final sealed = await crypto.encryptToBytesInBackground(photo, key);
      expect(await crypto.decryptFromBytesInBackground(sealed, key), photo);

      await expectLater(
        crypto.decrypt(packed, Uint8List.fromList(key)..[3] ^= 1),
        throwsA(anything),
      );
      expect(crypto.randomBytes(16), isNot(crypto.randomBytes(16)));
    });

    test('the unlock key from the engine is the reference key', () async {
      CryptoService.prepareEngine(libraryPath: libraryPath);
      final v = argonVectors.firstWhere((v) => v.memory == 19456 && v.lanes == 1);
      final derived = await crypto.deriveUnlockKey(
        utf8.decode(hexToBytes(v.password)),
        hexToBytes(v.salt),
      );
      expect(derived, hexToBytes(v.hash));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('both engines make the same key, and the speed test runs', () async {
      CryptoService.prepareEngine(libraryPath: libraryPath);
      expect(await crypto.enginesAgree(), isTrue);
      final times = await crypto.benchmarkEngine(1, native: true);
      expect(times.length, 1);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
