/// The decision part of sync: given what this phone has, what both sides
/// agreed on last time, and what changed on the server, work out what to do
/// for each item. It only compares numbers and texts, so it is easy to test.
///
/// A "version" is a whole number. It is the time of the last change in
/// milliseconds, and always at least one more than the version the phone saw
/// last, so a change made with a slow clock still counts as newer. When two
/// phones changed the same item, the higher version wins (last write wins).
/// When both are equal, the server's copy wins, so both phones end up with the
/// same item.

/// What this phone has for one synced item right now.
class LocalEntry {
  /// SHA-256 (hex) of the item's saved text. It changes when anything about
  /// the item changes, including the star, which does not touch the time.
  final String hash;

  /// When the item was last edited, in milliseconds since 1970.
  final int updatedMs;

  const LocalEntry(this.hash, this.updatedMs);
}

/// What this phone and the server agreed on at the last successful sync.
class BaseEntry {
  final int version;
  final String hash;

  const BaseEntry(this.version, this.hash);

  Map<String, dynamic> toJson() => {'v': version, 'h': hash};

  factory BaseEntry.fromJson(Map<String, dynamic> json) {
    return BaseEntry((json['v'] as num).toInt(), json['h'] as String);
  }
}

/// One item the server reported as changed since this phone last looked.
class RemoteEntry {
  final int version;
  final bool deleted;

  const RemoteEntry(this.version, this.deleted);
}

enum SyncAction {
  /// Send this phone's item to the server.
  pushItem,

  /// Tell the server this item was deleted here.
  pushDelete,

  /// Take the server's item.
  pullItem,

  /// The server says it was deleted: delete it here too.
  deleteHere,

  /// Nothing to do on either side, only stop remembering it.
  forget,
}

/// One thing to do. [version] is the version to send (push) or the version
/// that was received (pull). It is 0 for the other actions.
class SyncStep {
  final String id;
  final SyncAction action;
  final int version;

  const SyncStep(this.id, this.action, this.version);

  @override
  String toString() => '$id:${action.name}:$version';
}

class SyncPlanner {
  const SyncPlanner._();

  /// The version a push of [local] would carry.
  static int claim(LocalEntry local, BaseEntry? base) {
    final floor = (base?.version ?? 0) + 1;
    return local.updatedMs > floor ? local.updatedMs : floor;
  }

  /// The steps for every item, in id order. Items that need nothing are left
  /// out.
  static List<SyncStep> plan({
    required Map<String, LocalEntry> local,
    required Map<String, BaseEntry> base,
    required Map<String, RemoteEntry> remote,
  }) {
    final ids = <String>{...local.keys, ...base.keys, ...remote.keys}.toList()
      ..sort();
    final steps = <SyncStep>[];
    for (final id in ids) {
      final step = _planOne(id, local[id], base[id], remote[id]);
      if (step != null) steps.add(step);
    }
    return steps;
  }

  static SyncStep? _planOne(
    String id,
    LocalEntry? local,
    BaseEntry? base,
    RemoteEntry? remote,
  ) {
    final localChanged =
        local != null && (base == null || local.hash != base.hash);

    // The server has nothing new for this item.
    if (remote == null) {
      if (local == null) {
        if (base != null) return SyncStep(id, SyncAction.pushDelete, base.version + 1);
        return null;
      }
      if (localChanged) {
        return SyncStep(id, SyncAction.pushItem, claim(local, base));
      }
      return null;
    }

    // The server says the item was deleted.
    if (remote.deleted) {
      if (local == null) {
        if (base != null) return SyncStep(id, SyncAction.forget, 0);
        return null;
      }
      if (base == null || localChanged) {
        // Edited here after (or without) the delete: the newer one wins.
        final mine = claim(local, base);
        if (mine > remote.version) {
          return SyncStep(id, SyncAction.pushItem, mine);
        }
        return SyncStep(id, SyncAction.deleteHere, 0);
      }
      return SyncStep(id, SyncAction.deleteHere, 0);
    }

    // The server has a live item.
    if (local == null) {
      if (base == null) return SyncStep(id, SyncAction.pullItem, remote.version);
      if (remote.version <= base.version) {
        // Nothing new on the server and it is gone here: it was deleted here.
        return SyncStep(id, SyncAction.pushDelete, base.version + 1);
      }
      // Deleted here, but changed on another phone since: keep the change.
      return SyncStep(id, SyncAction.pullItem, remote.version);
    }

    if (base == null) {
      // The same id on both sides and never synced here.
      final mine = claim(local, base);
      if (remote.version >= mine) {
        return SyncStep(id, SyncAction.pullItem, remote.version);
      }
      return SyncStep(id, SyncAction.pushItem, mine);
    }

    if (remote.version <= base.version) {
      // The server shows nothing newer than what we agreed on (this is also
      // the echo of our own last push).
      if (localChanged) {
        return SyncStep(id, SyncAction.pushItem, claim(local, base));
      }
      return null;
    }

    // The server has a newer version than we agreed on.
    if (!localChanged) {
      return SyncStep(id, SyncAction.pullItem, remote.version);
    }
    final mine = claim(local, base);
    if (mine > remote.version) {
      return SyncStep(id, SyncAction.pushItem, mine);
    }
    return SyncStep(id, SyncAction.pullItem, remote.version);
  }
}
