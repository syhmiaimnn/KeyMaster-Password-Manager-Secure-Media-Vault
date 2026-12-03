import 'dart:convert';

import 'package:client/crypto_service.dart';
import 'package:client/engine_vectors.dart';
import 'package:client/native_engine.dart' show hexToBytes;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

// These tests run the Dart code (the fallback) against answers that were made
// by OpenSSL and by the reference Argon2 library. The Rust engine has to give
// the same answers (engine/tests and native_engine_test.dart), so Rust and
// Dart must agree with each other, and with two tools that are not ours.

void main() {
  final crypto = CryptoService();

  group('AES-256-GCM, answers made by OpenSSL', () {
    for (final v in aesVectors) {
      test('opens: ${v.name}', () async {
        final clear = await crypto.decryptFromBytes(
          hexToBytes(v.sealed),
          hexToBytes(v.key),
          aad: hexToBytes(v.aad),
        );
        expect(clear, hexToBytes(v.plain));
      });

      test('seals the same bytes: ${v.name}', () async {
        final sealed = hexToBytes(v.sealed);
        final box = await AesGcm.with256bits().encrypt(
          hexToBytes(v.plain),
          secretKey: SecretKey(hexToBytes(v.key)),
          nonce: sealed.sublist(0, 12),
          aad: hexToBytes(v.aad),
        );
        expect([...box.nonce, ...box.cipherText, ...box.mac.bytes], sealed);
      });
    }

    test('the base64 form holds the same bytes', () async {
      final v = aesVectors.first;
      final clear = await crypto.decrypt(
        base64Encode(hexToBytes(v.sealed)),
        hexToBytes(v.key),
        aad: hexToBytes(v.aad),
      );
      expect(clear, hexToBytes(v.plain));
    });
  });

  group('Argon2id, answers made by the reference C library', () {
    for (final v in argonVectors) {
      // The case with the real settings is tested below through the real
      // function, so it is not run twice.
      if (v.memory == 19456) continue;
      test(v.name, () async {
        final argon2 = Argon2id(
          memory: v.memory,
          parallelism: v.lanes,
          iterations: v.iterations,
          hashLength: v.length,
        );
        final key = await argon2.deriveKeyFromPassword(
          password: utf8.decode(hexToBytes(v.password)),
          nonce: hexToBytes(v.salt),
        );
        expect(await key.extractBytes(), hexToBytes(v.hash));
      }, timeout: const Timeout(Duration(minutes: 3)));
    }

    test('deriveUnlockKey gives the reference key for the real settings', () async {
      final v = argonVectors.firstWhere(
        (v) =>
            v.memory == 19456 &&
            v.iterations == 2 &&
            v.lanes == 1 &&
            v.length == 32,
      );
      final key = await crypto.deriveUnlockKey(
        utf8.decode(hexToBytes(v.password)),
        hexToBytes(v.salt),
      );
      expect(key, hexToBytes(v.hash));
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
