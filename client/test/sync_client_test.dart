import 'dart:convert';
import 'dart:io';

import 'package:client/sync_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the fake server saw.
class _Seen {
  final String method;
  final String path;
  final Map<String, String> query;
  final String? authorization;
  final String body;

  _Seen(this.method, this.path, this.query, this.authorization, this.body);
}

/// A tiny server on the loopback address that answers with a prepared reply.
class _Fake {
  late final HttpServer server;
  final List<_Seen> seen = [];

  /// Decides the answer for one request: status and body text.
  (int, String) Function(_Seen) answer = (seen) => (200, '{}');

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = await utf8.decodeStream(request);
      final entry = _Seen(
        request.method,
        request.uri.path,
        request.uri.queryParameters,
        request.headers.value(HttpHeaders.authorizationHeader),
        body,
      );
      seen.add(entry);
      final (status, text) = answer(entry);
      request.response.statusCode = status;
      request.response.headers.contentType = ContentType.json;
      request.response.write(text);
      await request.response.close();
    });
  }

  String get url => 'http://127.0.0.1:${server.port}';

  Future<void> stop() => server.close(force: true);
}

void main() {
  late _Fake fake;
  late SyncClient client;

  setUp(() async {
    fake = _Fake();
    await fake.start();
    client = SyncClient(fake.url);
  });

  tearDown(() async {
    client.close();
    await fake.stop();
  });

  Future<SyncException> failure(Future<Object?> call) async {
    try {
      await call;
    } on SyncException catch (e) {
      return e;
    }
    fail('The call should have thrown a SyncException.');
  }

  group('health', () {
    test('a KeyMaster server is accepted', () async {
      fake.answer = (_) => (200, '{"ok":true,"name":"keymaster-blind-server"}');
      final body = await client.health();
      expect(body['name'], 'keymaster-blind-server');
      expect(fake.seen.single.path, '/health');
    });

    test('another kind of server is refused', () async {
      fake.answer = (_) => (200, '{"name":"nginx"}');
      final e = await failure(client.health());
      expect(e.problem, SyncProblem.badAnswer);
    });

    test('an answer that is not JSON is refused', () async {
      fake.answer = (_) => (200, '<html>router login</html>');
      final e = await failure(client.health());
      expect(e.problem, SyncProblem.badAnswer);
      expect(e.message, contains('not a KeyMaster server'));
    });

    test('an address nobody listens on is a network problem', () async {
      final dead = SyncClient('http://127.0.0.1:1');
      final e = await failure(dead.health());
      dead.close();
      expect(e.problem, SyncProblem.network);
    });
  });

  group('register and login', () {
    test('register sends the id and the key, and 201 means created', () async {
      fake.answer = (_) => (201, '{"ok":true}');
      final created = await client.register('ab' * 16, 'a2V5');
      expect(created, isTrue);
      final seen = fake.seen.single;
      expect(seen.method, 'POST');
      expect(seen.path, '/v1/accounts');
      final sent = jsonDecode(seen.body) as Map<String, dynamic>;
      expect(sent['accountId'], 'ab' * 16);
      expect(sent['authKey'], 'a2V5');
    });

    test('409 means the account already exists, which is fine', () async {
      fake.answer = (_) => (409, '{"error":"exists","message":"x"}');
      expect(await client.register('ab' * 16, 'a2V5'), isFalse);
    });

    test('a server error is reported as such', () async {
      fake.answer = (_) => (500, '{"error":"server_error","message":"x"}');
      final e = await failure(client.register('ab' * 16, 'a2V5'));
      expect(e.problem, SyncProblem.server);
    });

    test('login returns the token', () async {
      fake.answer = (_) => (200, '{"token":"abc.def.ghi","expiresInSeconds":900}');
      expect(await client.login('ab' * 16, 'a2V5'), 'abc.def.ghi');
      expect(fake.seen.single.path, '/v1/session');
    });

    test('login without a token is refused', () async {
      fake.answer = (_) => (200, '{"expiresInSeconds":900}');
      final e = await failure(client.login('ab' * 16, 'a2V5'));
      expect(e.problem, SyncProblem.badAnswer);
    });

    test('401 is unauthorized', () async {
      fake.answer = (_) => (401, '{"error":"unauthorized","message":"x"}');
      final e = await failure(client.login('ab' * 16, 'a2V5'));
      expect(e.problem, SyncProblem.unauthorized);
    });

    test('429 with "locked" is a lockout and keeps the server message', () async {
      fake.answer = (_) => (
            429,
            '{"error":"locked","message":"Too many wrong logins. Try again in 600 seconds."}'
          );
      final e = await failure(client.login('ab' * 16, 'a2V5'));
      expect(e.problem, SyncProblem.locked);
      expect(e.message, contains('600 seconds'));
    });

    test('any other 429 is a rate limit', () async {
      fake.answer = (_) => (429, '{"error":"too_many_requests","message":"Slow down."}');
      final e = await failure(client.login('ab' * 16, 'a2V5'));
      expect(e.problem, SyncProblem.tooMany);
    });
  });

  group('changes', () {
    const page = '{"items":['
        '{"id":"a","version":100,"deleted":false,"ciphertext":"QUJD","seq":1},'
        '{"id":"b","version":200,"deleted":true,"ciphertext":"","seq":2}'
        '],"more":true,"latestSeq":9}';

    test('reads a page and sends the token and the position', () async {
      fake.answer = (_) => (200, page);
      final result = await client.changes('tok', 5, limit: 50);
      expect(result.items.length, 2);
      expect(result.items[0].id, 'a');
      expect(result.items[0].version, 100);
      expect(result.items[0].deleted, isFalse);
      expect(result.items[0].ciphertext, 'QUJD');
      expect(result.items[1].deleted, isTrue);
      expect(result.more, isTrue);
      expect(result.latestSeq, 9);

      final seen = fake.seen.single;
      expect(seen.method, 'GET');
      expect(seen.path, '/v1/items');
      expect(seen.query['since'], '5');
      expect(seen.query['limit'], '50');
      expect(seen.authorization, 'Bearer tok');
    });

    test('an item with a missing field is refused', () async {
      fake.answer = (_) => (
            200,
            '{"items":[{"id":"a","version":1}],"more":false,"latestSeq":1}'
          );
      final e = await failure(client.changes('tok', 0));
      expect(e.problem, SyncProblem.badAnswer);
    });

    test('a list of the wrong shape is refused', () async {
      fake.answer = (_) => (200, '{"items":"nope"}');
      final e = await failure(client.changes('tok', 0));
      expect(e.problem, SyncProblem.badAnswer);
    });

    test('an expired token is unauthorized', () async {
      fake.answer = (_) => (401, '{"error":"unauthorized","message":"x"}');
      final e = await failure(client.changes('tok', 0));
      expect(e.problem, SyncProblem.unauthorized);
    });
  });

  group('saving and deleting items', () {
    test('putItem sends the version and the sealed text', () async {
      fake.answer = (_) => (200, '{"ok":true,"seq":4}');
      final outcome = await client.putItem('tok', 'item-1', 123, 'QUJD');
      expect(outcome.accepted, isTrue);
      expect(outcome.seq, 4);
      final seen = fake.seen.single;
      expect(seen.method, 'PUT');
      expect(seen.path, '/v1/items/item-1');
      expect(seen.authorization, 'Bearer tok');
      final sent = jsonDecode(seen.body) as Map<String, dynamic>;
      expect(sent['version'], 123);
      expect(sent['ciphertext'], 'QUJD');
    });

    test('409 is not an error: the server holds a newer item', () async {
      fake.answer = (_) => (
            409,
            '{"error":"version_conflict","message":"x","current":'
                '{"id":"item-1","version":999,"deleted":false,"ciphertext":"QUJD","seq":7}}'
          );
      final outcome = await client.putItem('tok', 'item-1', 123, 'QUJD');
      expect(outcome.accepted, isFalse);
      expect(outcome.current!.version, 999);
      expect(outcome.current!.seq, 7);
    });

    test('deleteItem puts the version in the address', () async {
      fake.answer = (_) => (200, '{"ok":true,"seq":5}');
      final outcome = await client.deleteItem('tok', 'item-1', 124);
      expect(outcome.accepted, isTrue);
      final seen = fake.seen.single;
      expect(seen.method, 'DELETE');
      expect(seen.path, '/v1/items/item-1');
      expect(seen.query['version'], '124');
    });

    test('an item that is too large is reported', () async {
      fake.answer = (_) => (413, '{"error":"too_many_items","message":"x"}');
      final e = await failure(client.putItem('tok', 'item-1', 1, 'QUJD'));
      expect(e.problem, SyncProblem.tooLarge);
    });

    test('an id with special characters is encoded', () async {
      fake.answer = (_) => (200, '{"ok":true,"seq":1}');
      await client.putItem('tok', 'a b/c', 1, 'QUJD');
      // The raw path keeps the escapes, so a slash in an id cannot change the
      // route.
      expect(fake.seen.single.path, '/v1/items/a%20b%2Fc');
    });
  });

  group('account and log', () {
    test('deleteAccount calls DELETE /v1/account', () async {
      fake.answer = (_) => (200, '{"ok":true}');
      await client.deleteAccount('tok');
      final seen = fake.seen.single;
      expect(seen.method, 'DELETE');
      expect(seen.path, '/v1/account');
      expect(seen.authorization, 'Bearer tok');
    });

    test('audit entries are read, and a bad row is skipped', () async {
      fake.answer = (_) => (
            200,
            '{"entries":['
                '{"at":"2026-12-16T14:05:30.000Z","event":"login_ok","detail":""},'
                '{"at":"2026-12-16T14:05:31.000Z","event":"item_put","detail":"item-1"},'
                '{"event":"broken"}'
                ']}'
          );
      final entries = await client.audit('tok', limit: 10);
      expect(entries.length, 2);
      expect(entries[0].event, 'login_ok');
      expect(entries[1].detail, 'item-1');
      expect(entries[1].at.toUtc(), DateTime.utc(2026, 12, 16, 14, 5, 31));
      expect(fake.seen.single.query['limit'], '10');
    });
  });
}
