import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'crypto_service.dart';

/// The three values made from a recovery phrase for sync.
class SyncKeys {
  /// Names the account on the server (32 hex characters).
  final String accountId;

  /// The login key. Sent to the server, which stores only a hash of it.
  final Uint8List authKey;

  /// The key that seals every item. It never leaves the phone.
  final Uint8List encKey;

  const SyncKeys({
    required this.accountId,
    required this.authKey,
    required this.encKey,
  });

  String get authKeyText => base64Encode(authKey);

  /// Overwrites the key bytes. Call it when the keys are no longer needed.
  void wipe() {
    authKey.fillRange(0, authKey.length, 0);
    encKey.fillRange(0, encKey.length, 0);
  }
}

/// Key making and item sealing for sync. All the cipher work is done by
/// [CryptoService] (Rust engine or Dart code); this class only decides what is
/// fed into it.
///
/// One recovery phrase gives everything:
///
///   phrase -> Argon2id -> root key -> HKDF -> account id, login key, seal key
///
/// The three are independent: knowing the account id or the login key tells
/// nothing about the seal key. The phrase has 128 bits of randomness, so the
/// slow hash is for caution, not because the phrase could be guessed.
class SyncCrypto {
  SyncCrypto([CryptoService? crypto]) : _crypto = crypto ?? CryptoService();

  final CryptoService _crypto;

  static final Uint8List _argonSalt =
      Uint8List.fromList(utf8.encode('keymaster/sync/v1/argon2-salt'));
  static final List<int> _hkdfSalt = utf8.encode('keymaster/sync/v1/hkdf-salt');
  static final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  /// The phrase as text, written the same way as for the recovery wrap.
  static String secretFor(List<String> words) {
    return words.map((word) => word.trim().toLowerCase()).join(' ');
  }

  Future<Uint8List> _expand(Uint8List root, String purpose) async {
    final key = await _hkdf.deriveKey(
      secretKey: SecretKey(root),
      nonce: _hkdfSalt,
      info: utf8.encode('keymaster:v1:sync:$purpose'),
    );
    return Uint8List.fromList(await key.extractBytes());
  }

  static String _hex(List<int> bytes) {
    final out = StringBuffer();
    for (final b in bytes) {
      out.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return out.toString();
  }

  /// Makes the three values from the 12 words. Takes about as long as an
  /// unlock (one Argon2id run).
  Future<SyncKeys> deriveKeys(List<String> words) async {
    final root = await _crypto.deriveUnlockKey(secretFor(words), _argonSalt);
    try {
      final id = await _expand(root, 'account-id');
      final auth = await _expand(root, 'auth-key');
      final enc = await _expand(root, 'enc-key');
      return SyncKeys(
        accountId: _hex(id.sublist(0, 16)),
        authKey: auth,
        encKey: enc,
      );
    } finally {
      root.fillRange(0, root.length, 0);
    }
  }

  /// Ties a sealed item to its account, its id and its version. The server
  /// cannot move a sealed item to another id or give it another version
  /// without opening failing.
  static List<int> aadFor(String accountId, String itemId, int version) {
    return utf8.encode('keymaster:v1:sync-item:$accountId:$itemId:$version');
  }

  /// Seals the item text. The result is base64 text for the server.
  Future<String> sealItem(
    SyncKeys keys,
    String itemId,
    int version,
    String plainText,
  ) {
    return _crypto.encrypt(
      utf8.encode(plainText),
      keys.encKey,
      aad: aadFor(keys.accountId, itemId, version),
    );
  }

  /// Reverses [sealItem]. Throws when the key, the id, the version or any byte
  /// is wrong.
  Future<String> openItem(
    SyncKeys keys,
    String itemId,
    int version,
    String sealed,
  ) async {
    final plain = await _crypto.decrypt(
      sealed,
      keys.encKey,
      aad: aadFor(keys.accountId, itemId, version),
    );
    return utf8.decode(plain);
  }
}
