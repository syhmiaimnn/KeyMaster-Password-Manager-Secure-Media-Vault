import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Why a sync step failed. The screens turn it into a sentence.
enum SyncProblem {
  /// The server could not be reached (wrong address, server off, other Wi-Fi).
  network,

  /// The server does not know this account or login key.
  unauthorized,

  /// Too many wrong logins: the server is waiting before it listens again.
  locked,

  /// Too many requests from this phone.
  tooMany,

  /// The account is full or something is too big.
  tooLarge,

  /// The server had an error.
  server,

  /// The server answered with something this app does not understand.
  badAnswer,

  /// The user typed something that cannot be used.
  input,

  /// Sync cannot start now (vault locked, decoy vault, already running).
  notReady,
}

class SyncException implements Exception {
  final SyncProblem problem;
  final String message;
  final int? status;

  const SyncException(this.problem, this.message, {this.status});

  @override
  String toString() => message;
}

/// One item as the server holds it. [ciphertext] is empty for a deleted item.
class RemoteItem {
  final String id;
  final int version;
  final bool deleted;
  final String ciphertext;
  final int seq;

  const RemoteItem({
    required this.id,
    required this.version,
    required this.deleted,
    required this.ciphertext,
    required this.seq,
  });

  factory RemoteItem.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const SyncException(SyncProblem.badAnswer, 'The server sent an item this app cannot read.');
    }
    final id = json['id'];
    final version = json['version'];
    final deleted = json['deleted'];
    final ciphertext = json['ciphertext'];
    final seq = json['seq'];
    if (id is! String || version is! num || deleted is! bool || ciphertext is! String || seq is! num) {
      throw const SyncException(SyncProblem.badAnswer, 'The server sent an item this app cannot read.');
    }
    return RemoteItem(
      id: id,
      version: version.toInt(),
      deleted: deleted,
      ciphertext: ciphertext,
      seq: seq.toInt(),
    );
  }
}

class ChangesPage {
  final List<RemoteItem> items;
  final bool more;
  final int latestSeq;

  const ChangesPage(this.items, this.more, this.latestSeq);
}

/// The answer to saving or deleting one item.
class PutOutcome {
  /// True when the server took it. False when it already holds a newer one.
  final bool accepted;
  final int seq;

  /// The newer item the server holds, when [accepted] is false.
  final RemoteItem? current;

  const PutOutcome({required this.accepted, this.seq = 0, this.current});
}

class AuditEntry {
  final DateTime at;
  final String event;
  final String detail;

  const AuditEntry(this.at, this.event, this.detail);
}

/// Talks to the KeyMaster blind sync server (server/ in the repository).
/// Uses only dart:io, so it needs no extra package.
class SyncClient {
  SyncClient(this.baseUrl)
      : _http = HttpClient()..connectionTimeout = const Duration(seconds: 10);

  final String baseUrl;
  final HttpClient _http;

  static const Duration _wait = Duration(seconds: 20);
  static const int _maxAnswerBytes = 8 * 1024 * 1024;

  void close() => _http.close(force: true);

  // ---------------------------------------------------------------
  // The one place that sends a request
  // ---------------------------------------------------------------

  Future<({int status, Map<String, dynamic> body})> _send(
    String method,
    String path, {
    Object? body,
    String? token,
  }) async {
    try {
      final request = await _http.openUrl(method, Uri.parse('$baseUrl$path'));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request.headers.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close().timeout(_wait);
      if (response.contentLength > _maxAnswerBytes) {
        throw const SyncException(SyncProblem.badAnswer, 'The server answer is too large.');
      }
      final text = await utf8.decodeStream(response).timeout(_wait);
      Map<String, dynamic> map = <String, dynamic>{};
      if (text.isNotEmpty) {
        final Object? decoded;
        try {
          decoded = jsonDecode(text);
        } on FormatException {
          throw const SyncException(
            SyncProblem.badAnswer,
            'The address answered, but it is not a KeyMaster server.',
          );
        }
        if (decoded is! Map<String, dynamic>) {
          throw const SyncException(
            SyncProblem.badAnswer,
            'The address answered, but it is not a KeyMaster server.',
          );
        }
        map = decoded;
      }
      return (status: response.statusCode, body: map);
    } on SyncException {
      rethrow;
    } on TimeoutException {
      throw const SyncException(
        SyncProblem.network,
        'The server did not answer in time. Check the address and the Wi-Fi.',
      );
    } on HandshakeException {
      throw const SyncException(
        SyncProblem.network,
        'The secure connection could not be set up. Check the address and the '
        "server's certificate.",
      );
    } on IOException {
      throw const SyncException(
        SyncProblem.network,
        'Could not reach the server. Check the address, that the server is '
        'running, and that this phone is on the same Wi-Fi.',
      );
    }
  }

  /// Turns a status the caller does not handle itself into an exception.
  SyncException _failure(int status, Map<String, dynamic> body) {
    final code = body['error'];
    if (status == 401) {
      return SyncException(
        SyncProblem.unauthorized,
        'The server does not accept this account. Check the 12 words, or turn '
        'sync off and on again.',
        status: status,
      );
    }
    if (status == 429) {
      final locked = code == 'locked';
      final text = body['message'];
      return SyncException(
        locked ? SyncProblem.locked : SyncProblem.tooMany,
        text is String ? text : 'Too many tries. Wait a while and try again.',
        status: status,
      );
    }
    if (status == 413) {
      return SyncException(
        SyncProblem.tooLarge,
        'The server refused: the account is full or the item is too large.',
        status: status,
      );
    }
    if (status >= 500) {
      return SyncException(
        SyncProblem.server,
        'The server had an error. Look at the server window for the reason.',
        status: status,
      );
    }
    return SyncException(
      SyncProblem.badAnswer,
      'The server answered with an unexpected status ($status).',
      status: status,
    );
  }

  // ---------------------------------------------------------------
  // Requests
  // ---------------------------------------------------------------

  /// Checks that a KeyMaster server answers at this address.
  Future<Map<String, dynamic>> health() async {
    final answer = await _send('GET', '/health');
    final name = answer.body['name'];
    if (answer.status != 200 || name is! String || !name.startsWith('keymaster')) {
      throw const SyncException(
        SyncProblem.badAnswer,
        'The address answered, but it is not a KeyMaster server.',
      );
    }
    return answer.body;
  }

  /// Creates the account. Returns false when it already exists (which is
  /// normal for a second phone using the same 12 words).
  Future<bool> register(String accountId, String authKeyText) async {
    final answer = await _send(
      'POST',
      '/v1/accounts',
      body: {'accountId': accountId, 'authKey': authKeyText},
    );
    if (answer.status == 201) return true;
    if (answer.status == 409) return false;
    throw _failure(answer.status, answer.body);
  }

  /// Logs in and returns a short-lived token.
  Future<String> login(String accountId, String authKeyText) async {
    final answer = await _send(
      'POST',
      '/v1/session',
      body: {'accountId': accountId, 'authKey': authKeyText},
    );
    if (answer.status == 200) {
      final token = answer.body['token'];
      if (token is String && token.isNotEmpty) return token;
      throw const SyncException(SyncProblem.badAnswer, 'The server sent no login token.');
    }
    throw _failure(answer.status, answer.body);
  }

  Future<ChangesPage> changes(String token, int since, {int limit = 200}) async {
    final answer = await _send('GET', '/v1/items?since=$since&limit=$limit', token: token);
    if (answer.status != 200) throw _failure(answer.status, answer.body);
    final list = answer.body['items'];
    final more = answer.body['more'];
    final latest = answer.body['latestSeq'];
    if (list is! List || more is! bool || latest is! num) {
      throw const SyncException(SyncProblem.badAnswer, 'The server sent a list this app cannot read.');
    }
    return ChangesPage(list.map(RemoteItem.fromJson).toList(), more, latest.toInt());
  }

  PutOutcome _outcome(({int status, Map<String, dynamic> body}) answer) {
    if (answer.status == 200) {
      final seq = answer.body['seq'];
      return PutOutcome(accepted: true, seq: seq is num ? seq.toInt() : 0);
    }
    if (answer.status == 409) {
      final current = answer.body['current'];
      return PutOutcome(
        accepted: false,
        current: current == null ? null : RemoteItem.fromJson(current),
      );
    }
    throw _failure(answer.status, answer.body);
  }

  Future<PutOutcome> putItem(
    String token,
    String id,
    int version,
    String ciphertext,
  ) async {
    final answer = await _send(
      'PUT',
      '/v1/items/${Uri.encodeComponent(id)}',
      body: {'version': version, 'ciphertext': ciphertext},
      token: token,
    );
    return _outcome(answer);
  }

  Future<PutOutcome> deleteItem(String token, String id, int version) async {
    final answer = await _send(
      'DELETE',
      '/v1/items/${Uri.encodeComponent(id)}?version=$version',
      token: token,
    );
    return _outcome(answer);
  }

  Future<void> deleteAccount(String token) async {
    final answer = await _send('DELETE', '/v1/account', token: token);
    if (answer.status != 200) throw _failure(answer.status, answer.body);
  }

  /// What happened to this account, newest first. No content, only events.
  Future<List<AuditEntry>> audit(String token, {int limit = 30}) async {
    final answer = await _send('GET', '/v1/audit?limit=$limit', token: token);
    if (answer.status != 200) throw _failure(answer.status, answer.body);
    final list = answer.body['entries'];
    if (list is! List) {
      throw const SyncException(SyncProblem.badAnswer, 'The server sent a log this app cannot read.');
    }
    final entries = <AuditEntry>[];
    for (final row in list) {
      if (row is! Map<String, dynamic>) continue;
      final at = row['at'];
      final event = row['event'];
      final detail = row['detail'];
      if (at is! String || event is! String) continue;
      entries.add(AuditEntry(
        DateTime.tryParse(at)?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0),
        event,
        detail is String ? detail : '',
      ));
    }
    return entries;
  }
}
