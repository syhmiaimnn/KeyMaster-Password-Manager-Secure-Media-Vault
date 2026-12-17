// Generated from hand-written tables (mirror/sync_cases.py). The expected
// answers were written by hand and checked against a Python mirror of the
// planner and a random multi-phone simulation before this file was made.
import 'package:client/sync_planner.dart';
import 'package:flutter_test/flutter_test.dart';

class _Case {
  final String name;
  final Map<String, LocalEntry> local;
  final Map<String, BaseEntry> base;
  final Map<String, RemoteEntry> remote;
  final List<String> expected;

  const _Case(this.name, this.local, this.base, this.remote, this.expected);
}

final List<_Case> _cases = [
  _Case('nothing anywhere',
      <String, LocalEntry>{},
      <String, BaseEntry>{},
      <String, RemoteEntry>{},
      []),
  _Case('new local item is pushed',
      <String, LocalEntry>{'a': LocalEntry('h1', 100)},
      <String, BaseEntry>{},
      <String, RemoteEntry>{},
      ['a:pushItem:100']),
  _Case('new local item with no time gets version 1',
      <String, LocalEntry>{'a': LocalEntry('h1', 0)},
      <String, BaseEntry>{},
      <String, RemoteEntry>{},
      ['a:pushItem:1']),
  _Case('unchanged item does nothing',
      <String, LocalEntry>{'a': LocalEntry('h1', 100)},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{},
      []),
  _Case('edited item is pushed with its time',
      <String, LocalEntry>{'a': LocalEntry('h2', 150)},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{},
      ['a:pushItem:150']),
  _Case('change without a new time still beats the old version',
      <String, LocalEntry>{'a': LocalEntry('h2', 100)},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{},
      ['a:pushItem:101']),
  _Case('change with an older clock still beats the old version',
      <String, LocalEntry>{'a': LocalEntry('h2', 90)},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{},
      ['a:pushItem:101']),
  _Case('item deleted here is pushed as a delete',
      <String, LocalEntry>{},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{},
      ['a:pushDelete:101']),
  _Case('new remote item is pulled',
      <String, LocalEntry>{},
      <String, BaseEntry>{},
      <String, RemoteEntry>{'a': RemoteEntry(100, false)},
      ['a:pullItem:100']),
  _Case('echo of our own write does nothing',
      <String, LocalEntry>{'a': LocalEntry('h1', 100)},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(100, false)},
      []),
  _Case('echo plus a newer local edit pushes',
      <String, LocalEntry>{'a': LocalEntry('h2', 130)},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(100, false)},
      ['a:pushItem:130']),
  _Case('echo plus a local delete pushes the delete',
      <String, LocalEntry>{},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(100, false)},
      ['a:pushDelete:101']),
  _Case('remote older than the base is ignored (a server that went back)',
      <String, LocalEntry>{'a': LocalEntry('h1', 100)},
      <String, BaseEntry>{'a': BaseEntry(200, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(150, false)},
      []),
  _Case('remote older than the base: a local edit still pushes',
      <String, LocalEntry>{'a': LocalEntry('h2', 300)},
      <String, BaseEntry>{'a': BaseEntry(200, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(150, false)},
      ['a:pushItem:300']),
  _Case('remote older than the base: a local delete still pushes',
      <String, LocalEntry>{},
      <String, BaseEntry>{'a': BaseEntry(200, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(150, false)},
      ['a:pushDelete:201']),
  _Case('newer remote and no local change is pulled',
      <String, LocalEntry>{'a': LocalEntry('h1', 100)},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(200, false)},
      ['a:pullItem:200']),
  _Case('both changed and local is newer pushes',
      <String, LocalEntry>{'a': LocalEntry('h2', 300)},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(200, false)},
      ['a:pushItem:300']),
  _Case('both changed and remote is newer pulls',
      <String, LocalEntry>{'a': LocalEntry('h2', 150)},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(200, false)},
      ['a:pullItem:200']),
  _Case('both changed at the same moment: remote wins',
      <String, LocalEntry>{'a': LocalEntry('h2', 200)},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(200, false)},
      ['a:pullItem:200']),
  _Case('deleted here but edited elsewhere keeps the edit',
      <String, LocalEntry>{},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(200, false)},
      ['a:pullItem:200']),
  _Case('same id on both sides, never synced, same time: pull',
      <String, LocalEntry>{'a': LocalEntry('h1', 100)},
      <String, BaseEntry>{},
      <String, RemoteEntry>{'a': RemoteEntry(100, false)},
      ['a:pullItem:100']),
  _Case('same id on both sides, never synced, local newer: push',
      <String, LocalEntry>{'a': LocalEntry('h1', 300)},
      <String, BaseEntry>{},
      <String, RemoteEntry>{'a': RemoteEntry(200, false)},
      ['a:pushItem:300']),
  _Case('same id on both sides, never synced, remote newer: pull',
      <String, LocalEntry>{'a': LocalEntry('h1', 100)},
      <String, BaseEntry>{},
      <String, RemoteEntry>{'a': RemoteEntry(200, false)},
      ['a:pullItem:200']),
  _Case('delete marker for an item we never had does nothing',
      <String, LocalEntry>{},
      <String, BaseEntry>{},
      <String, RemoteEntry>{'a': RemoteEntry(5, true)},
      []),
  _Case('delete marker for an item we forgot is forgotten',
      <String, LocalEntry>{},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(150, true)},
      ['a:forget:0']),
  _Case('remote delete of an unchanged item deletes it here',
      <String, LocalEntry>{'a': LocalEntry('h1', 100)},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(150, true)},
      ['a:deleteHere:0']),
  _Case('local edit newer than the remote delete brings it back',
      <String, LocalEntry>{'a': LocalEntry('h2', 300)},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(150, true)},
      ['a:pushItem:300']),
  _Case('local edit older than the remote delete loses',
      <String, LocalEntry>{'a': LocalEntry('h2', 120)},
      <String, BaseEntry>{'a': BaseEntry(100, 'h1')},
      <String, RemoteEntry>{'a': RemoteEntry(150, true)},
      ['a:deleteHere:0']),
  _Case('unsynced local item newer than a delete marker is pushed',
      <String, LocalEntry>{'a': LocalEntry('h1', 300)},
      <String, BaseEntry>{},
      <String, RemoteEntry>{'a': RemoteEntry(150, true)},
      ['a:pushItem:300']),
  _Case('unsynced local item older than a delete marker is dropped',
      <String, LocalEntry>{'a': LocalEntry('h1', 100)},
      <String, BaseEntry>{},
      <String, RemoteEntry>{'a': RemoteEntry(150, true)},
      ['a:deleteHere:0']),
  _Case('steps come out in id order',
      <String, LocalEntry>{'c': LocalEntry('h3', 50), 'a': LocalEntry('h1', 10)},
      <String, BaseEntry>{'b': BaseEntry(7, 'hb')},
      <String, RemoteEntry>{'d': RemoteEntry(9, false)},
      ['a:pushItem:10', 'b:pushDelete:8', 'c:pushItem:50', 'd:pullItem:9']),
  _Case('real-size times work',
      <String, LocalEntry>{'1700000000000001': LocalEntry('h1', 1767000000000000)},
      <String, BaseEntry>{'1700000000000001': BaseEntry(1766000000000000, 'h0')},
      <String, RemoteEntry>{},
      ['1700000000000001:pushItem:1767000000000000']),
  _Case('an item pulled once is then quiet',
      <String, LocalEntry>{'a': LocalEntry('h9', 100)},
      <String, BaseEntry>{'a': BaseEntry(200, 'h9')},
      <String, RemoteEntry>{'a': RemoteEntry(200, false)},
      []),
];

void main() {
  group('SyncPlanner table', () {
    for (final c in _cases) {
      test(c.name, () {
        final steps = SyncPlanner.plan(
          local: c.local,
          base: c.base,
          remote: c.remote,
        );
        expect(steps.map((s) => s.toString()).toList(), c.expected);
      });
    }
  });

  group('SyncPlanner.claim', () {
    test('uses the item time when it is newer than the base', () {
      expect(
        SyncPlanner.claim(const LocalEntry('h', 500), const BaseEntry(100, 'x')),
        500,
      );
    });

    test('goes one past the base when the clock is older', () {
      expect(
        SyncPlanner.claim(const LocalEntry('h', 50), const BaseEntry(100, 'x')),
        101,
      );
    });

    test('is at least 1 for a brand new item with no time', () {
      expect(SyncPlanner.claim(const LocalEntry('h', 0), null), 1);
    });
  });
}
