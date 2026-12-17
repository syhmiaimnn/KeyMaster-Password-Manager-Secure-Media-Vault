import 'dart:convert';

import 'package:client/sync_payload.dart';
import 'package:client/vault_item.dart';
import 'package:flutter_test/flutter_test.dart';

VaultItem _password() {
  return VaultItem(
    id: '1700000000000001',
    type: 'Password',
    title: 'Bank',
    username: 'luqman',
    password: 'made-up-password-1',
    website: 'bank.example',
    favorite: true,
    createdAt: DateTime.utc(2026, 12, 1, 8, 30, 15, 123, 456),
    updatedAt: DateTime.utc(2026, 12, 16, 14, 5, 30, 789, 12),
  );
}

void main() {
  test('only passwords and notes are synced', () {
    expect(SyncPayload.isSyncable(_password()), isTrue);
    expect(
      SyncPayload.isSyncable(VaultItem(id: '2', type: 'Note', title: 'n')),
      isTrue,
    );
    expect(
      SyncPayload.isSyncable(
        VaultItem(id: '3', type: 'Media', title: 'p', mimeType: 'image/jpeg'),
      ),
      isFalse,
    );
  });

  test('the dates are written in UTC', () {
    final map = jsonDecode(SyncPayload.encode(_password())) as Map<String, dynamic>;
    expect(map['createdAt'], '2026-12-01T08:30:15.123456Z');
    expect(map['updatedAt'], '2026-12-16T14:05:30.789012Z');
  });

  test('encode then decode keeps every field and the exact moment', () {
    final original = _password();
    final back = SyncPayload.decode(SyncPayload.encode(original));
    expect(back.id, original.id);
    expect(back.type, 'Password');
    expect(back.title, 'Bank');
    expect(back.username, 'luqman');
    expect(back.password, 'made-up-password-1');
    expect(back.website, 'bank.example');
    expect(back.favorite, isTrue);
    expect(back.createdAt.isAtSameMomentAs(original.createdAt), isTrue);
    expect(back.updatedAt.isAtSameMomentAs(original.updatedAt), isTrue);
  });

  test('the text is the same after a round trip (the change check relies on it)', () {
    final first = SyncPayload.encode(_password());
    final second = SyncPayload.encode(SyncPayload.decode(first));
    expect(second, first);
  });

  test('a favourite toggle changes the text', () {
    final item = _password();
    final toggled = item.copyWith(favorite: !item.favorite);
    expect(SyncPayload.encode(toggled), isNot(SyncPayload.encode(item)));
  });

  test('a photo is refused', () {
    final photo = VaultItem(
      id: '3',
      type: 'Media',
      title: 'p',
      mimeType: 'image/jpeg',
      createdAt: DateTime.utc(2026, 1, 1),
    );
    final text = jsonEncode({
      ...photo.toJson(),
      'createdAt': '2026-01-01T00:00:00.000Z',
      'updatedAt': '2026-01-01T00:00:00.000Z',
    });
    expect(() => SyncPayload.decode(text), throwsFormatException);
  });

  test('text that is not an item is refused', () {
    expect(() => SyncPayload.decode('[1]'), throwsFormatException);
    expect(() => SyncPayload.decode('{"id":"1"}'), throwsFormatException);
    expect(() => SyncPayload.decode('not json'), throwsFormatException);
  });
}
