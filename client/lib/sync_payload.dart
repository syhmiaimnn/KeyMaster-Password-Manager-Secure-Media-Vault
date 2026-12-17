import 'dart:convert';

import 'vault_item.dart';

/// How an item is written into the text that gets sealed and sent.
///
/// It is the item's normal saved text, with one change: the two dates are
/// written in UTC (with a trailing Z). A phone in another time zone then reads
/// the very same moment, and the same item always gives the same text, which is
/// what the "did it change" check (a hash of this text) needs.
///
/// Only passwords and notes are synced. Photos stay on the phone they were
/// added on: their files are large and are not part of this prototype.
class SyncPayload {
  const SyncPayload._();

  static bool isSyncable(VaultItem item) => item.isPassword || item.isNote;

  static String encode(VaultItem item) {
    final json = item.toJson();
    json['createdAt'] = item.createdAt.toUtc().toIso8601String();
    json['updatedAt'] = item.updatedAt.toUtc().toIso8601String();
    return jsonEncode(json);
  }

  /// Reads the text made by [encode]. Throws [FormatException] when the text is
  /// not a password or a note.
  static VaultItem decode(String text) {
    final Object? parsed = jsonDecode(text);
    if (parsed is! Map<String, dynamic>) {
      throw const FormatException('A synced item must be a JSON object.');
    }
    // Back to the phone's own time zone, like every other item on this phone.
    for (final key in const ['createdAt', 'updatedAt']) {
      final value = parsed[key];
      if (value is! String) {
        throw const FormatException('A synced item has no date.');
      }
      parsed[key] = DateTime.parse(value).toLocal().toIso8601String();
    }
    final item = VaultItem.fromJson(parsed);
    if (!isSyncable(item)) {
      throw const FormatException('Only passwords and notes are synced.');
    }
    return item;
  }
}
