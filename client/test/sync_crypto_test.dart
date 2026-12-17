// Argon2id in plain Dart takes a while, so the whole file may run for 5 minutes.
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:client/sync_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

// Known answers made by a separate program (Python "cryptography" package:
// Argon2id, HKDF-SHA256 and AES-256-GCM). If the Dart code and that program
// agree, the key derivation and the sealing follow the written design and not
// only themselves. The two phrases are the standard test phrases of the
// recovery-phrase format, so they hold no secret.
const List<String> _wordsA = [
  'abandon', 'abandon', 'abandon', 'abandon', 'abandon', 'abandon', //
  'abandon', 'abandon', 'abandon', 'abandon', 'abandon', 'about',
];
const List<String> _wordsB = [
  'legal', 'winner', 'thank', 'year', 'wave', 'sausage', //
  'worth', 'useful', 'legal', 'winner', 'thank', 'yellow',
];

const String _accountA = '76124ca8e362082e26c4eb6097b43802';
const String _authA = 'hNOnMYwbgYD56+8tBD7a76Uyx9oYa67+hLzd2eLadq8=';
const String _encA = 'PJ+fpEOx9x8VsYNc6C9W3rZi8HOMMN3XKh//DwcQcpY=';

const String _accountB = '30e5b81ee91b4a4e4854cfcccab896cd';
const String _authB = '033otwyObM74m0l60z6Fsvytyg+rUB9Fbaetv0bvmFY=';
const String _encB = '+0zryvFvtibmX1Y5ua1nr22WaF+jcx9czY3dC61BT8U=';

// One item sealed by the Python program with key _encA, account _accountA,
// nonce bytes 1..12.
const String _itemId = '1700000000000001';
const int _version = 1767000000123;
const String _plain = '{"id":"1700000000000001","title":"Test"}';
const String _sealed =
    'AQIDBAUGBwgJCgsMkMjMXIj8n5rHJcLDU18fF4pGdczUcTJqA6TXvm218SrMdZvbV7XMZPK+'
    'LMu+Ik30PzEhg3euRLE=';

SyncKeys _keysA() => SyncKeys(
      accountId: _accountA,
      authKey: Uint8List.fromList(base64Decode(_authA)),
      encKey: Uint8List.fromList(base64Decode(_encA)),
    );

void main() {
  final sync = SyncCrypto();

  group('key derivation (known answers)', () {
    // Argon2id with the real settings is slow in pure Dart, so each phrase is
    // derived once and shared by the tests below.
    late SyncKeys a;
    late SyncKeys b;

    setUpAll(() async {
      a = await sync.deriveKeys(_wordsA);
      b = await sync.deriveKeys(_wordsB);
    });

    test('phrase A gives the known account id', () {
      expect(a.accountId, _accountA);
    });

    test('phrase A gives the known login key', () {
      expect(a.authKeyText, _authA);
    });

    test('phrase A gives the known seal key', () {
      expect(base64Encode(a.encKey), _encA);
    });

    test('phrase B gives the known values too', () {
      expect(b.accountId, _accountB);
      expect(b.authKeyText, _authB);
      expect(base64Encode(b.encKey), _encB);
    });

    test('the three values are different from each other', () {
      expect(base64Encode(a.authKey), isNot(base64Encode(a.encKey)));
      expect(a.accountId, isNot(b.accountId));
    });

    test('the account id is 32 lower-case hex characters', () {
      expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(a.accountId), isTrue);
    });

    test('the login key is the canonical base64 of 32 bytes', () {
      expect(base64Decode(a.authKeyText).length, 32);
      expect(base64Encode(base64Decode(a.authKeyText)), a.authKeyText);
    });

    test('capitals and extra spaces in the words change nothing', () async {
      final messy = _wordsA.map((w) => ' ${w.toUpperCase()} ').toList();
      final again = await sync.deriveKeys(messy);
      expect(again.accountId, _accountA);
      expect(again.authKeyText, _authA);
    });
  });

  group('secretFor', () {
    test('joins lower-case words with single spaces', () {
      expect(SyncCrypto.secretFor([' Legal', 'WINNER ']), 'legal winner');
    });

    test('is the same text the recovery wrap uses', () {
      // security_service.dart: words.map(trim + lowerCase).join(' ')
      expect(
        SyncCrypto.secretFor(_wordsA),
        _wordsA.map((w) => w.trim().toLowerCase()).join(' '),
      );
    });
  });

  group('sealing items', () {
    test('an item sealed by the Python program opens in Dart', () async {
      final text = await sync.openItem(_keysA(), _itemId, _version, _sealed);
      expect(text, _plain);
    });

    test('seal then open gives the same text', () async {
      final keys = _keysA();
      const text = '{"title":"Bank","password":"correct horse"}';
      final sealed = await sync.sealItem(keys, 'item-1', 42, text);
      expect(await sync.openItem(keys, 'item-1', 42, sealed), text);
    });

    test('the sealed text does not contain the plain text', () async {
      final sealed = await sync.sealItem(_keysA(), 'item-1', 42, 'correct horse');
      expect(sealed.contains('correct'), isFalse);
      expect(utf8.decode(base64Decode(sealed), allowMalformed: true).contains('correct'), isFalse);
    });

    test('the same item sealed twice gives different text', () async {
      final keys = _keysA();
      final one = await sync.sealItem(keys, 'item-1', 42, 'same');
      final two = await sync.sealItem(keys, 'item-1', 42, 'same');
      expect(one, isNot(two));
    });

    test('size is nonce 12 + text + tag 16, as base64', () async {
      final sealed = await sync.sealItem(_keysA(), 'item-1', 42, 'abcd');
      expect(base64Decode(sealed).length, 12 + 4 + 16);
    });

    test('the wrong seal key is refused', () async {
      final other = SyncKeys(
        accountId: _accountA,
        authKey: Uint8List(32),
        encKey: Uint8List.fromList(base64Decode(_encB)),
      );
      await expectLater(
        sync.openItem(other, _itemId, _version, _sealed),
        throwsA(anything),
      );
    });

    test('another item id is refused (the server cannot move an item)', () async {
      await expectLater(
        sync.openItem(_keysA(), '1700000000000002', _version, _sealed),
        throwsA(anything),
      );
    });

    test('another version is refused (the server cannot relabel an item)', () async {
      await expectLater(
        sync.openItem(_keysA(), _itemId, _version + 1, _sealed),
        throwsA(anything),
      );
    });

    test('another account is refused', () async {
      final other = SyncKeys(
        accountId: _accountB,
        authKey: Uint8List(32),
        encKey: Uint8List.fromList(base64Decode(_encA)),
      );
      await expectLater(
        sync.openItem(other, _itemId, _version, _sealed),
        throwsA(anything),
      );
    });

    test('one changed byte is refused', () async {
      final bytes = base64Decode(_sealed);
      bytes[20] ^= 1;
      await expectLater(
        sync.openItem(_keysA(), _itemId, _version, base64Encode(bytes)),
        throwsA(anything),
      );
    });

    test('text that is not base64 is refused', () async {
      await expectLater(
        sync.openItem(_keysA(), _itemId, _version, 'not base64 !!'),
        throwsA(anything),
      );
    });

    test('the purpose label names account, id and version', () {
      expect(
        utf8.decode(SyncCrypto.aadFor(_accountA, 'x', 7)),
        'keymaster:v1:sync-item:$_accountA:x:7',
      );
    });
  });

  group('SyncKeys', () {
    test('wipe overwrites both keys', () {
      final keys = _keysA()..wipe();
      expect(keys.authKey.every((b) => b == 0), isTrue);
      expect(keys.encKey.every((b) => b == 0), isTrue);
    });
  });
}