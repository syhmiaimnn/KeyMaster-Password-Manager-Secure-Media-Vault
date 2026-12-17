import 'dart:typed_data';

import 'package:client/sync_planner.dart';
import 'package:client/sync_state.dart';
import 'package:flutter_test/flutter_test.dart';

SyncState _sample({DateTime? last}) {
  return SyncState(
    serverUrl: 'http://192.168.1.20:3000',
    accountId: '76124ca8e362082e26c4eb6097b43802',
    authKey: Uint8List.fromList(List<int>.generate(32, (i) => i)),
    encKey: Uint8List.fromList(List<int>.generate(32, (i) => 255 - i)),
    lastSeq: 17,
    lastSync: last,
    base: const {
      '1700000000000001': BaseEntry(1767000000123, 'aa11'),
      '1700000000000002': BaseEntry(5, 'bb22'),
    },
  );
}

void main() {
  test('save then read gives the same state', () {
    final when = DateTime.utc(2026, 12, 16, 14, 5, 30);
    final back = SyncState.parse(_sample(last: when).serialize());
    expect(back.serverUrl, 'http://192.168.1.20:3000');
    expect(back.accountId, '76124ca8e362082e26c4eb6097b43802');
    expect(back.authKey, List<int>.generate(32, (i) => i));
    expect(back.encKey, List<int>.generate(32, (i) => 255 - i));
    expect(back.lastSeq, 17);
    expect(back.lastSync!.isAtSameMomentAs(when), isTrue);
    expect(back.base.length, 2);
    expect(back.base['1700000000000001']!.version, 1767000000123);
    expect(back.base['1700000000000001']!.hash, 'aa11');
    expect(back.base['1700000000000002']!.version, 5);
  });

  test('a state that never synced has no last time', () {
    final back = SyncState.parse(_sample().serialize());
    expect(back.lastSync, isNull);
  });

  test('copyWith changes only what it is given', () {
    final start = _sample();
    final next = start.copyWith(lastSeq: 99);
    expect(next.lastSeq, 99);
    expect(next.serverUrl, start.serverUrl);
    expect(next.accountId, start.accountId);
    expect(next.base.length, 2);
    final emptied = start.copyWith(base: const <String, BaseEntry>{});
    expect(emptied.base, isEmpty);
    expect(emptied.lastSeq, 17);
  });

  test('text that is not sync state is refused', () {
    expect(() => SyncState.parse('{}'), throwsFormatException);
    expect(() => SyncState.parse('[1,2]'), throwsFormatException);
    expect(() => SyncState.parse('{"v":2}'), throwsFormatException);
  });

  test('the saved text holds the keys (it is locked by the vault key)', () {
    // The state is sealed with the vault key before it is written. This test
    // only documents that the plain form does contain the keys, which is why
    // it must never be written unsealed.
    expect(_sample().serialize().contains('"enc"'), isTrue);
  });
}
