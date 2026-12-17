import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'crypto_service.dart';
import 'recovery_phrase.dart';
import 'security_service.dart';
import 'sync_client.dart';
import 'sync_crypto.dart';
import 'sync_payload.dart';
import 'sync_planner.dart';
import 'sync_state.dart';
import 'sync_url.dart';
import 'vault_item.dart';
import 'vault_store.dart';

/// What one sync did.
class SyncReport {
  /// Items this phone sent to the server.
  final int sent;

  /// Items this phone took from the server.
  final int received;

  /// Items deleted on this phone because they were deleted elsewhere.
  final int removedHere;

  /// Deletions this phone sent to the server.
  final int removedThere;

  /// Items from the server that could not be opened (wrong key or damaged).
  final int unreadable;

  /// Items still waiting for another sync because another phone changed them
  /// at the same time.
  final int waiting;

  const SyncReport({
    this.sent = 0,
    this.received = 0,
    this.removedHere = 0,
    this.removedThere = 0,
    this.unreadable = 0,
    this.waiting = 0,
  });

  bool get isQuiet =>
      sent == 0 && received == 0 && removedHere == 0 && removedThere == 0;

  String get summary {
    final parts = <String>[];
    if (sent > 0) parts.add('$sent sent');
    if (received > 0) parts.add('$received received');
    if (removedHere > 0) parts.add('$removedHere removed here');
    if (removedThere > 0) parts.add('$removedThere removed on the server');
    var text = parts.isEmpty ? 'Everything was already up to date.' : '${parts.join(', ')}.';
    if (unreadable > 0) {
      text += ' $unreadable could not be read.';
    }
    if (waiting > 0) {
      text += ' $waiting changed on another phone at the same time. Sync again.';
    }
    return text;
  }
}

/// What a second phone found on the server, before it has a vault of its own.
class SyncRestorePlan {
  final String serverUrl;
  final List<String> words;
  final SyncKeys keys;
  final List<VaultItem> items;
  final Map<String, BaseEntry> base;
  final int lastSeq;
  final int unreadable;

  const SyncRestorePlan({
    required this.serverUrl,
    required this.words,
    required this.keys,
    required this.items,
    required this.base,
    required this.lastSeq,
    required this.unreadable,
  });
}

/// Blind sync (Tier 3): copies passwords and notes to your own KeyMaster
/// server as sealed items, and back. The server cannot read them.
///
/// The recovery phrase is the only secret. The account id, the login key and
/// the seal key are all made from it (see sync_crypto.dart), so a second phone
/// with the same 12 words reaches the same account and opens the same items.
class SyncService extends ChangeNotifier {
  SyncService._();
  static final SyncService instance = SyncService._();

  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  final SecurityService _security = SecurityService();
  final CryptoService _crypto = CryptoService();
  final SyncCrypto _sync = SyncCrypto();

  static const String _stateKey = 'sync_state_v1';
  static final List<int> _stateAad = utf8.encode('keymaster:v1:sync-state');

  // These two repeat the names used in security_service.dart for the recovery
  // wrap. They are only read here, to check that the typed words are the ones
  // that belong to this vault.
  static const String _recoveryWrapKey = 'vault_recovery_wrap';
  static final List<int> _recoveryAad = utf8.encode('keymaster:v1:recovery-wrap');

  bool _busy = false;
  bool get busy => _busy;

  /// Sync belongs to the real vault. It does not exist in the decoy vault.
  bool get available => _security.isUnlocked && !_security.isDecoySession;

  void _begin() {
    if (_busy) {
      throw const SyncException(SyncProblem.notReady, 'A sync is already running.');
    }
    _busy = true;
    notifyListeners();
  }

  void _end() {
    _busy = false;
    notifyListeners();
  }

  void _requireAvailable() {
    if (!available) {
      throw const SyncException(
        SyncProblem.notReady,
        'Sync needs the real vault to be open.',
      );
    }
  }

  // ---------------------------------------------------------------
  // What is remembered
  // ---------------------------------------------------------------

  /// The saved sync state, or null when sync is off (or the vault is locked).
  Future<SyncState?> loadState() async {
    if (!available) return null;
    try {
      final packed = await _storage.read(key: _stateKey);
      if (packed == null || packed.isEmpty) return null;
      final plain = await _security.decryptForRealVault(packed, aad: _stateAad);
      return SyncState.parse(utf8.decode(plain));
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveState(SyncState state) async {
    final packed = await _security.encryptForRealVault(
      utf8.encode(state.serialize()),
      aad: _stateAad,
    );
    await _storage.write(key: _stateKey, value: packed);
  }

  /// Forgets the sync account on this phone. The copy on the server stays.
  Future<void> turnOffHere() async {
    await _storage.delete(key: _stateKey);
    notifyListeners();
  }

  // ---------------------------------------------------------------
  // Reading what the user typed
  // ---------------------------------------------------------------

  static String _explainPhrase(PhraseCheck check) {
    switch (check.problem) {
      case PhraseProblem.wrongCount:
        return 'A recovery phrase has 12 words. You typed ${check.words.length}.';
      case PhraseProblem.unknownWord:
        return 'Word number ${check.badIndex + 1} '
            '("${check.words[check.badIndex]}") is not in the word list. '
            'Check the spelling.';
      case PhraseProblem.badChecksum:
        return 'These 12 words are not a valid phrase. A word may be '
            'misspelled, in the wrong place or replaced.';
      case null:
        return '';
    }
  }

  Future<List<String>> _checkedWords(String text) async {
    final check = await RecoveryPhrase(_crypto).check(text);
    if (!check.isValid) {
      throw SyncException(SyncProblem.input, _explainPhrase(check));
    }
    return check.words;
  }

  static String _checkedUrl(String text) {
    final result = SyncUrl.normalize(text);
    final problem = result.problem;
    if (problem != null) throw SyncException(SyncProblem.input, problem);
    return result.url!;
  }

  /// True when [words] are the recovery phrase of this vault. Read-only: it
  /// opens a copy of the recovery wrap with the words and changes nothing.
  Future<bool> _phraseMatchesVault(List<String> words) async {
    final stored = await _storage.read(key: _recoveryWrapKey);
    if (stored == null) {
      throw const SyncException(
        SyncProblem.input,
        'This vault has no recovery phrase yet. Create one first '
        '(Settings > Recovery phrase), then turn sync on with those 12 words.',
      );
    }
    final parts = stored.split('.');
    if (parts.length != 3 || parts[0] != 'r1') return false;
    try {
      final salt = Uint8List.fromList(base64Decode(parts[1]));
      final key = await _crypto.deriveUnlockKey(SyncCrypto.secretFor(words), salt);
      final vaultKey = await _crypto.decrypt(parts[2], key, aad: _recoveryAad);
      vaultKey.fillRange(0, vaultKey.length, 0);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<String> _hash(String text) async {
    final bytes = await _crypto.sha256(utf8.encode(text));
    final out = StringBuffer();
    for (final b in bytes) {
      out.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return out.toString();
  }

  // ---------------------------------------------------------------
  // Turn on, sync, turn off
  // ---------------------------------------------------------------

  /// Turns sync on for this vault and runs the first sync.
  Future<SyncReport> enable({
    required String serverText,
    required String phraseText,
  }) async {
    _requireAvailable();
    final url = _checkedUrl(serverText);
    final words = await _checkedWords(phraseText);
    if (!await _phraseMatchesVault(words)) {
      throw const SyncException(
        SyncProblem.input,
        'These words are a valid phrase, but not the recovery phrase of this '
        'vault. Use the phrase you wrote down for this vault.',
      );
    }

    if (await loadState() != null) {
      throw const SyncException(SyncProblem.notReady, 'Sync is already on.');
    }

    _begin();
    final client = SyncClient(url);
    var saved = false;
    try {
      final keys = await _sync.deriveKeys(words);
      await client.health();
      // false means the account already exists: another phone made it from the
      // same 12 words, and this phone joins it.
      await client.register(keys.accountId, keys.authKeyText);

      final state = SyncState(
        serverUrl: url,
        accountId: keys.accountId,
        authKey: keys.authKey,
        encKey: keys.encKey,
        lastSeq: 0,
        lastSync: null,
        base: const <String, BaseEntry>{},
      );
      await _saveState(state);
      saved = true;
      return await _run(client, keys, state);
    } catch (_) {
      // A first sync that failed leaves sync off, so the screen shows the
      // setup form again instead of a half-made account.
      if (saved) await _storage.delete(key: _stateKey);
      rethrow;
    } finally {
      client.close();
      _end();
    }
  }

  /// Syncs now, using the saved account.
  Future<SyncReport> syncNow() async {
    _requireAvailable();
    final state = await loadState();
    if (state == null) {
      throw const SyncException(SyncProblem.notReady, 'Sync is off.');
    }
    _begin();
    final client = SyncClient(state.serverUrl);
    try {
      final keys = SyncKeys(
        accountId: state.accountId,
        authKey: state.authKey,
        encKey: state.encKey,
      );
      return await _run(client, keys, state);
    } finally {
      client.close();
      _end();
    }
  }

  /// The server's log of what happened to this account.
  Future<List<AuditEntry>> serverLog() async {
    _requireAvailable();
    final state = await loadState();
    if (state == null) {
      throw const SyncException(SyncProblem.notReady, 'Sync is off.');
    }
    final client = SyncClient(state.serverUrl);
    try {
      final token = await client.login(state.accountId, base64Encode(state.authKey));
      return await client.audit(token);
    } finally {
      client.close();
    }
  }

  /// Deletes the account and every sealed item from the server, then turns
  /// sync off here. The passwords on this phone stay.
  Future<void> deleteServerCopy() async {
    _requireAvailable();
    final state = await loadState();
    if (state == null) {
      throw const SyncException(SyncProblem.notReady, 'Sync is off.');
    }
    _begin();
    final client = SyncClient(state.serverUrl);
    try {
      try {
        final token = await client.login(state.accountId, base64Encode(state.authKey));
        await client.deleteAccount(token);
      } on SyncException catch (e) {
        // An account that is already gone is the result we wanted.
        if (e.problem != SyncProblem.unauthorized) rethrow;
      }
      await turnOffHere();
    } finally {
      client.close();
      _end();
    }
  }

  // ---------------------------------------------------------------
  // The sync itself
  // ---------------------------------------------------------------

  Future<SyncReport> _run(SyncClient client, SyncKeys keys, SyncState start) async {
    final token = await client.login(keys.accountId, keys.authKeyText);

    var state = start;
    var sent = 0;
    var received = 0;
    var removedHere = 0;
    var removedThere = 0;
    var unreadable = 0;
    var waiting = 0;

    // A change made on another phone while this one syncs makes the server
    // refuse one push. A second round then takes that change.
    for (var round = 1; round <= 3; round++) {
      final result = await _round(client, token, keys, state);
      state = result.state;
      sent += result.sent;
      received += result.received;
      removedHere += result.removedHere;
      removedThere += result.removedThere;
      unreadable += result.unreadable;
      waiting = result.conflicts;
      await _saveState(state);
      if (result.conflicts == 0) break;
    }

    state = state.copyWith(lastSync: DateTime.now());
    await _saveState(state);
    notifyListeners();
    return SyncReport(
      sent: sent,
      received: received,
      removedHere: removedHere,
      removedThere: removedThere,
      unreadable: unreadable,
      waiting: waiting,
    );
  }

  Future<({
    SyncState state,
    int sent,
    int received,
    int removedHere,
    int removedThere,
    int unreadable,
    int conflicts,
  })> _round(
    SyncClient client,
    String token,
    SyncKeys keys,
    SyncState state,
  ) async {
    // 1. What changed on the server since the last look.
    final remote = <String, RemoteItem>{};
    var maxSeq = state.lastSeq;
    var since = state.lastSeq;
    while (true) {
      final page = await client.changes(token, since);
      for (final item in page.items) {
        remote[item.id] = item;
        if (item.seq > maxSeq) maxSeq = item.seq;
      }
      if (!page.more || page.items.isEmpty) break;
      since = page.items.last.seq;
    }

    // 2. What this phone has now.
    final store = VaultStore.instance;
    final mine = <String, VaultItem>{
      for (final item in store.items)
        if (SyncPayload.isSyncable(item)) item.id: item,
    };
    final takenIds = <String>{for (final item in store.items) item.id};
    final local = <String, LocalEntry>{};
    for (final item in mine.values) {
      local[item.id] = LocalEntry(
        await _hash(SyncPayload.encode(item)),
        item.updatedAt.millisecondsSinceEpoch,
      );
    }

    // 3. Decide.
    final steps = SyncPlanner.plan(
      local: local,
      base: state.base,
      remote: {
        for (final entry in remote.entries)
          entry.key: RemoteEntry(entry.value.version, entry.value.deleted),
      },
    );

    // 4. Take from the server first.
    final base = Map<String, BaseEntry>.from(state.base);
    final toAdd = <VaultItem>[];
    final toUpdate = <VaultItem>[];
    final toRemove = <String>[];
    var unreadable = 0;
    for (final step in steps) {
      switch (step.action) {
        case SyncAction.pullItem:
          try {
            final item = await _open(keys, remote[step.id]!);
            if (item.id != step.id) throw const FormatException('Wrong id.');
            // An id that already belongs to a photo here is never overwritten.
            if (!mine.containsKey(step.id) && takenIds.contains(step.id)) {
              throw const FormatException('Id already used.');
            }
            (mine.containsKey(step.id) ? toUpdate : toAdd).add(item);
            base[step.id] = BaseEntry(step.version, await _hash(SyncPayload.encode(item)));
          } catch (_) {
            unreadable++;
          }
        case SyncAction.deleteHere:
          toRemove.add(step.id);
          base.remove(step.id);
        case SyncAction.forget:
          base.remove(step.id);
        case SyncAction.pushItem:
        case SyncAction.pushDelete:
          break;
      }
    }
    if (toAdd.isNotEmpty) await store.addAll(toAdd);
    if (toUpdate.isNotEmpty) await store.updateMany(toUpdate);
    if (toRemove.isNotEmpty) await store.removeMany(toRemove);

    // 5. Then send.
    var sent = 0;
    var removedThere = 0;
    var conflicts = 0;
    for (final step in steps) {
      if (step.action == SyncAction.pushItem) {
        final item = mine[step.id]!;
        final text = SyncPayload.encode(item);
        final sealed = await _sync.sealItem(keys, step.id, step.version, text);
        final outcome = await client.putItem(token, step.id, step.version, sealed);
        if (outcome.accepted) {
          base[step.id] = BaseEntry(step.version, await _hash(text));
          sent++;
        } else {
          conflicts++;
        }
      } else if (step.action == SyncAction.pushDelete) {
        final outcome = await client.deleteItem(token, step.id, step.version);
        if (outcome.accepted) {
          base.remove(step.id);
          removedThere++;
        } else {
          conflicts++;
        }
      }
    }

    return (
      state: state.copyWith(lastSeq: maxSeq, base: base),
      sent: sent,
      received: toAdd.length + toUpdate.length,
      removedHere: toRemove.length,
      removedThere: removedThere,
      unreadable: unreadable,
      conflicts: conflicts,
    );
  }

  Future<VaultItem> _open(SyncKeys keys, RemoteItem remote) async {
    final text = await _sync.openItem(keys, remote.id, remote.version, remote.ciphertext);
    return SyncPayload.decode(text);
  }

  // ---------------------------------------------------------------
  // A second phone: restore from the server
  // ---------------------------------------------------------------

  /// Used before this phone has a vault. Logs in with the 12 words, takes every
  /// item and keeps them in memory. Nothing is saved yet. Call [adoptRestore]
  /// once the new PIN has made the vault.
  Future<SyncRestorePlan> prepareRestore({
    required String serverText,
    required String phraseText,
  }) async {
    final url = _checkedUrl(serverText);
    final words = await _checkedWords(phraseText);

    _begin();
    final client = SyncClient(url);
    try {
      final keys = await _sync.deriveKeys(words);
      await client.health();

      final String token;
      try {
        token = await client.login(keys.accountId, keys.authKeyText);
      } on SyncException catch (e) {
        if (e.problem == SyncProblem.unauthorized) {
          throw const SyncException(
            SyncProblem.unauthorized,
            'This server has no sync account for these 12 words. Check the '
            'words and the address.',
          );
        }
        rethrow;
      }

      final remote = <String, RemoteItem>{};
      var maxSeq = 0;
      var since = 0;
      while (true) {
        final page = await client.changes(token, since);
        for (final item in page.items) {
          remote[item.id] = item;
          if (item.seq > maxSeq) maxSeq = item.seq;
        }
        if (!page.more || page.items.isEmpty) break;
        since = page.items.last.seq;
      }

      final items = <VaultItem>[];
      final base = <String, BaseEntry>{};
      var unreadable = 0;
      for (final entry in remote.values) {
        if (entry.deleted) continue;
        try {
          final item = await _open(keys, entry);
          if (item.id != entry.id) throw const FormatException('Wrong id.');
          items.add(item);
          base[entry.id] = BaseEntry(entry.version, await _hash(SyncPayload.encode(item)));
        } catch (_) {
          unreadable++;
        }
      }

      return SyncRestorePlan(
        serverUrl: url,
        words: words,
        keys: keys,
        items: items,
        base: base,
        lastSeq: maxSeq,
        unreadable: unreadable,
      );
    } finally {
      client.close();
      _end();
    }
  }

  /// Puts the restored items into the new vault and turns sync on. The vault
  /// must be open (real vault, just created).
  Future<void> adoptRestore(SyncRestorePlan plan) async {
    _requireAvailable();
    if (plan.items.isNotEmpty) {
      await VaultStore.instance.addAll(plan.items);
    }
    await _saveState(
      SyncState(
        serverUrl: plan.serverUrl,
        accountId: plan.keys.accountId,
        authKey: plan.keys.authKey,
        encKey: plan.keys.encKey,
        lastSeq: plan.lastSeq,
        lastSync: DateTime.now(),
        base: plan.base,
      ),
    );
    notifyListeners();
  }

  // ---------------------------------------------------------------
  // Messages
  // ---------------------------------------------------------------

  /// A sentence for the screen, whatever went wrong. An error this app does
  /// not know is shown with its type, so it can be reported.
  static String explain(Object error) {
    if (error is SyncException) return error.message;
    return 'Something unexpected went wrong. Technical detail: '
        '${error.runtimeType}';
  }
}
