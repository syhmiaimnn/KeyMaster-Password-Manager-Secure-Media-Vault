import 'dart:convert';
import 'dart:typed_data';

import 'sync_planner.dart';

/// What the phone remembers about sync. It is saved locked with the real vault
/// key, so it can only be read while the vault is open.
class SyncState {
  final String serverUrl;

  /// 32 lowercase hex characters. It names the account on the server.
  final String accountId;

  /// 32 bytes sent to the server to log in. Made from the recovery phrase.
  final Uint8List authKey;

  /// 32 bytes that seal every item before it leaves the phone. Never sent.
  final Uint8List encKey;

  /// The highest change number seen on the server so far.
  final int lastSeq;

  final DateTime? lastSync;

  /// What was agreed at the last sync: item id -> version and content hash.
  final Map<String, BaseEntry> base;

  const SyncState({
    required this.serverUrl,
    required this.accountId,
    required this.authKey,
    required this.encKey,
    required this.lastSeq,
    required this.lastSync,
    required this.base,
  });

  SyncState copyWith({
    int? lastSeq,
    DateTime? lastSync,
    Map<String, BaseEntry>? base,
  }) {
    return SyncState(
      serverUrl: serverUrl,
      accountId: accountId,
      authKey: authKey,
      encKey: encKey,
      lastSeq: lastSeq ?? this.lastSeq,
      lastSync: lastSync ?? this.lastSync,
      base: base ?? this.base,
    );
  }

  String serialize() {
    return jsonEncode({
      'v': 1,
      'url': serverUrl,
      'account': accountId,
      'auth': base64Encode(authKey),
      'enc': base64Encode(encKey),
      'seq': lastSeq,
      'last': lastSync?.toUtc().toIso8601String(),
      'base': {for (final e in base.entries) e.key: e.value.toJson()},
    });
  }

  /// Reads saved text. Throws [FormatException] when it is not sync state.
  static SyncState parse(String text) {
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic> || decoded['v'] != 1) {
      throw const FormatException('Unknown sync state.');
    }
    final baseJson = decoded['base'];
    final base = <String, BaseEntry>{};
    if (baseJson is Map<String, dynamic>) {
      for (final entry in baseJson.entries) {
        base[entry.key] = BaseEntry.fromJson(entry.value as Map<String, dynamic>);
      }
    }
    final last = decoded['last'];
    return SyncState(
      serverUrl: decoded['url'] as String,
      accountId: decoded['account'] as String,
      authKey: Uint8List.fromList(base64Decode(decoded['auth'] as String)),
      encKey: Uint8List.fromList(base64Decode(decoded['enc'] as String)),
      lastSeq: (decoded['seq'] as num).toInt(),
      lastSync: last is String ? DateTime.parse(last) : null,
      base: base,
    );
  }
}
