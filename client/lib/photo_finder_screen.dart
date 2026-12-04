import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'photo_finder_service.dart';
import 'sensitive_rules.dart';
import 'ui/format.dart';
import 'ui/theme.dart';
import 'ui/widgets.dart';

enum _Phase { intro, scanning, results, moving, done }

String _photos(int count) => '$count ${count == 1 ? 'photo' : 'photos'}';

/// ID Guard: finds photos of ID cards, bank cards, passports and password
/// screens in the gallery, moves them into the vault (hidden data removed,
/// encrypted) and then asks Android to delete the originals. The picture
/// itself is not blurred: faces and numbers are covered when a photo is
/// shared from the vault.
///
/// Nothing is changed in the gallery until the user has seen the list and
/// chosen. The vault copy is read back and decrypted before any original is
/// offered for deletion.
class PhotoFinderScreen extends StatefulWidget {
  const PhotoFinderScreen({super.key});

  @override
  State<PhotoFinderScreen> createState() => _PhotoFinderScreenState();
}

class _PhotoFinderScreenState extends State<PhotoFinderScreen>
    with WidgetsBindingObserver {
  final PhotoFinderService _finder = PhotoFinderService();

  // How many of the newest photos to look at. 0 means all of them.
  static const List<int> _limits = <int>[100, 300, 1000, 0];

  _Phase _phase = _Phase.intro;
  FinderAccess? _access;
  bool _checkingAccess = false;
  bool _waitingForSettings = false;
  int _limit = 100;

  // Scan
  bool _stop = false;
  int _checked = 0;
  int _total = 0;
  ScanSummary? _summary;
  final List<ScanHit> _hits = <ScanHit>[];
  final Set<String> _selected = <String>{};
  final Map<String, Future<Uint8List?>> _thumbs = <String, Future<Uint8List?>>{};

  // Move and delete
  int _moveDone = 0;
  int _moveTotal = 0;
  MoveSummary? _moved;
  bool _askedToDelete = false;
  bool _deleting = false;
  List<String> _deletedIds = <String>[];

  bool get _busy => _phase == _Phase.moving || _deleting || _checkingAccess;

  // ---------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(PhotoFinderService.clearTemporaryFiles());
  }

  @override
  void dispose() {
    _stop = true; // a running scan or move stops at the next photo
    WidgetsBinding.instance.removeObserver(this);
    _thumbs.clear();
    unawaited(PhotoFinderService.clearTemporaryFiles());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the Android settings page: look at the permission again.
    if (state == AppLifecycleState.resumed && _waitingForSettings) {
      _waitingForSettings = false;
      _finder.endSettingsPause();
      unawaited(_recheckAccess());
    }
  }

  // ---------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------

  Future<void> _recheckAccess() async {
    final access = await _finder.requestAccess();
    if (!mounted) return;
    setState(() => _access = access);
  }

  Future<void> _openSettings() async {
    _waitingForSettings = true;
    await _finder.openSettings();
  }

  Future<void> _start() async {
    setState(() => _checkingAccess = true);
    final access = await _finder.requestAccess();
    if (!mounted) return;
    setState(() {
      _access = access;
      _checkingAccess = false;
    });
    if (access == FinderAccess.denied) return; // the intro explains what to do
    await _runScan();
  }

  Future<void> _runScan() async {
    setState(() {
      _phase = _Phase.scanning;
      _stop = false;
      _checked = 0;
      _total = 0;
      _summary = null;
      _moved = null;
      _askedToDelete = false;
      _deletedIds = <String>[];
      _hits.clear();
      _selected.clear();
      _thumbs.clear();
    });

    ScanSummary? summary;
    try {
      summary = await _finder.scan(
        limit: _limit,
        onProgress: (checked, total) {
          if (!mounted) return;
          setState(() {
            _checked = checked;
            _total = total;
          });
        },
        onHit: (hit) {
          if (!mounted) return;
          setState(() {
            _hits.add(hit);
            // Strong matches start ticked. Weak ones (words only, or a card
            // number that nearly fits) start unticked.
            if (hit.hasStrongMatch) _selected.add(hit.id);
          });
        },
        shouldStop: () => _stop || !mounted,
      );
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          'The scan could not finish. Please try again.',
          kind: ToastKind.error,
        );
      }
    }

    if (!mounted) return;
    setState(() {
      _summary = summary;
      _phase = _Phase.results;
    });
  }

  void _toggle(String id) {
    tapFeedback();
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  void _selectAll(bool on) {
    setState(() {
      _selected.clear();
      if (on) _selected.addAll(_hits.map((hit) => hit.id));
    });
  }

  Future<void> _move({required bool deleteAfter}) async {
    final chosen = _hits.where((hit) => _selected.contains(hit.id)).toList();
    if (chosen.isEmpty) return;
    final count = _photos(chosen.length);

    final ok = await confirmAction(
      context,
      title: deleteAfter ? 'Move $count and delete?' : 'Copy $count to the vault?',
      message: deleteAfter
          ? 'Each photo has its hidden data (location, camera, time) '
              'removed, then it is encrypted and saved in the '
              '"${PhotoFinderService.folderName}" folder and read back to '
              'check it. The picture itself is not blurred. Only after that '
              'does Android ask you to delete the original.\n\nThe vault '
              'copy is scaled down to at most 2048 pixels. Once the original '
              'is deleted, the full-size picture is gone.'
          : 'Each photo has its hidden data (location, camera, time) '
              'removed, then it is encrypted and saved in the '
              '"${PhotoFinderService.folderName}" folder. The picture itself '
              'is not blurred. The originals stay in your gallery.',
      confirmLabel: deleteAfter ? 'Move and delete' : 'Copy',
      destructive: deleteAfter,
      icon: deleteAfter
          ? Icons.delete_forever_rounded
          : Icons.enhanced_encryption_rounded,
    );
    if (!ok || !mounted) return;

    setState(() {
      _phase = _Phase.moving;
      _stop = false;
      _moveDone = 0;
      _moveTotal = chosen.length;
    });

    MoveSummary summary;
    try {
      summary = await _finder.moveToVault(
        chosen,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _moveDone = done;
            _moveTotal = total;
          });
        },
        shouldStop: () => _stop || !mounted,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _phase = _Phase.results);
      showToast(
        context,
        'The photos could not be moved. Nothing was deleted.',
        kind: ToastKind.error,
      );
      return;
    }
    if (!mounted) return;

    var deleted = <String>[];
    var asked = false;
    if (deleteAfter && summary.verifiedIds.isNotEmpty) {
      asked = true;
      setState(() => _deleting = true);
      deleted = await _finder.deleteOriginals(summary.verifiedIds);
      if (!mounted) return;
    }

    setState(() {
      _moved = summary;
      _askedToDelete = asked;
      _deletedIds = deleted;
      _deleting = false;
      _phase = _Phase.done;
    });
  }

  Future<void> _retryDelete() async {
    final moved = _moved;
    if (moved == null) return;
    final remaining =
        moved.verifiedIds.where((id) => !_deletedIds.contains(id)).toList();
    if (remaining.isEmpty) return;

    setState(() => _deleting = true);
    final deleted = await _finder.deleteOriginals(remaining);
    if (!mounted) return;
    setState(() {
      _deleting = false;
      _deletedIds = <String>[..._deletedIds, ...deleted];
    });
  }

  // ---------------------------------------------------------------
  // Small pieces
  // ---------------------------------------------------------------

  Widget _header(Palette p) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      child: Row(
        children: [
          RoundIconButton(
            icon: Icons.arrow_back_rounded,
            tooltip: 'Back',
            onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: PageTitle(eyebrow: 'On this phone only', title: 'ID Guard'),
          ),
        ],
      ),
    );
  }

  Widget _row(Palette p, IconData icon, Color color, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconBadge(icon: icon, color: color, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(text, style: AppText.body),
            ),
          ),
        ],
      ),
    );
  }

  Widget _step(Palette p, int number, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 26,
            child: Text(
              '$number',
              style: AppText.subtitle.copyWith(color: p.primary),
            ),
          ),
          Expanded(
            child: Text(text, style: AppText.body.copyWith(color: p.muted)),
          ),
        ],
      ),
    );
  }

  Widget _kindLabel(Palette p, SensitiveKind kind) {
    final color = kind.strong ? p.danger : p.warning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withAlpha(30),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withAlpha(90)),
      ),
      child: Text(
        kind.label,
        style: AppText.caption.copyWith(
          color: color,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _thumb(Palette p, ScanHit hit) {
    final future = _thumbs.putIfAbsent(hit.id, () => _finder.thumbnail(hit));
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 68,
        height: 68,
        child: FutureBuilder<Uint8List?>(
          future: future,
          builder: (context, snapshot) {
            final data = snapshot.data;
            if (data == null) {
              return ColoredBox(
                color: p.surfaceAlt,
                child: Icon(Icons.image_rounded, color: p.muted),
              );
            }
            return Image.memory(data, fit: BoxFit.cover, gaplessPlayback: true);
          },
        ),
      ),
    );
  }

  // ---------------------------------------------------------------
  // Phase: intro
  // ---------------------------------------------------------------

  Widget _intro(Palette p) {
    final access = _access;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IconBadge(icon: Icons.badge_rounded, color: p.violet),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Text(
                        'Find private photos in your gallery',
                        style: AppText.subtitle,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'KeyMaster looks through your photos for ID cards, bank '
                  'cards, passports and screens with passwords or codes. It '
                  'reads the text on your phone. Nothing is uploaded, and '
                  'nothing changes until you choose.',
                  style: AppText.body.copyWith(color: p.muted),
                ),
              ],
            ),
          ),
          const SectionLabel('What it looks for'),
          const SettingGroup(
            children: [
              SettingTile(
                icon: Icons.badge_rounded,
                title: 'MyKad numbers',
                subtitle: '12 digits with a real birth date',
              ),
              SettingTile(
                icon: Icons.credit_card_rounded,
                title: 'Bank card numbers',
                subtitle: 'Checked with the card number formula. A number '
                    'that nearly fits is shown, but not ticked',
              ),
              SettingTile(
                icon: Icons.menu_book_rounded,
                title: 'Passport pages',
                subtitle: 'The two lines at the bottom of the page',
              ),
              SettingTile(
                icon: Icons.vpn_key_rounded,
                title: 'Password and code words',
                subtitle: 'Shown, but not ticked for you',
              ),
            ],
          ),
          const SectionLabel('How it works'),
          _step(p, 1, 'KeyMaster reads the text of your photos, newest first.'),
          _step(p, 2, 'You see what was found and tick the photos to move.'),
          _step(p, 3, 'Each one has its hidden data (location, camera, time) '
              'removed, then it is encrypted, saved in the vault and read '
              'back to check it. The picture itself is not blurred.'),
          _step(p, 4, 'Android asks you to confirm deleting the originals.'),
          const SectionLabel('How many photos?'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final limit in _limits)
                PillChip(
                  label: limit == 0 ? 'All photos' : 'Newest $limit',
                  selected: _limit == limit,
                  onTap: () => setState(() => _limit = limit),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Reading text takes about a second per photo on many phones, so '
            'start with the newest 100.',
            style: AppText.caption.copyWith(color: p.muted),
          ),
          const SizedBox(height: 18),
          InfoBanner(
            icon: Icons.warning_amber_rounded,
            color: p.warning,
            text: 'The vault keeps a copy (hidden data removed) that is '
                'scaled down to at most 2048 pixels. When you delete the '
                'original, the full-size picture is gone.',
          ),
          const SizedBox(height: 10),
          const InfoBanner(
            icon: Icons.info_outline_rounded,
            text: 'This is a helper, not a guarantee. A blurry or tilted card '
                'can be missed, and a harmless photo can be flagged. Copies '
                'in a cloud backup (such as Google Photos) or in chat apps '
                'are not touched.',
          ),
          if (access == FinderAccess.denied) ...[
            const SizedBox(height: 10),
            InfoBanner(
              icon: Icons.lock_outline_rounded,
              color: p.danger,
              text: 'KeyMaster does not have access to your photos. Allow it '
                  'in the Android settings, then come back here.',
            ),
            const SizedBox(height: 10),
            SoftButton(
              label: 'Open Android settings',
              icon: Icons.tune_rounded,
              onPressed: _openSettings,
            ),
          ],
          const SizedBox(height: 18),
          GradientButton(
            label: 'Scan my photos',
            icon: Icons.photo_library_rounded,
            loading: _checkingAccess,
            onPressed: _checkingAccess ? null : _start,
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------
  // Phase: scanning
  // ---------------------------------------------------------------

  Widget _scanning(Palette p) {
    final progress = _total == 0 ? null : _checked / _total;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _total == 0
                      ? 'Getting ready...'
                      : 'Reading photo $_checked of $_total',
                  style: AppText.subtitle,
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(value: progress, minHeight: 6),
                ),
                const SizedBox(height: 12),
                Text(
                  _hits.isEmpty
                      ? 'Nothing found so far.'
                      : 'Found so far: ${_photos(_hits.length)}.',
                  style: AppText.body.copyWith(color: p.muted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const InfoBanner(
            icon: Icons.lock_outline_rounded,
            text: 'Keep KeyMaster open. If you leave the app, the vault locks '
                'and the scan stops.',
          ),
          const SizedBox(height: 14),
          SoftButton(
            label: 'Stop and show what was found',
            icon: Icons.close_rounded,
            onPressed: () => setState(() => _stop = true),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------
  // Phase: results
  // ---------------------------------------------------------------

  Widget _hitTile(Palette p, ScanHit hit) {
    final on = _selected.contains(hit.id);
    return AppCard(
      padding: const EdgeInsets.all(12),
      borderColor: on ? p.primary : null,
      onTap: () => _toggle(hit.id),
      child: Row(
        children: [
          _thumb(p, hit),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final kind in hit.kinds) _kindLabel(p, kind),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  formatDate(hit.when),
                  style: AppText.caption.copyWith(color: p.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(
            on ? Icons.check_circle_rounded : Icons.circle_outlined,
            color: on ? p.primary : p.border,
          ),
        ],
      ),
    );
  }

  Widget _resultNotes(Palette p) {
    final summary = _summary;
    final notes = <Widget>[];

    if (summary != null && summary.readingFailed) {
      notes.add(
        InfoBanner(
          icon: Icons.error_outline_rounded,
          color: p.danger,
          text: 'KeyMaster could not read the text of any photo, so this '
              'result means nothing. Please try again.',
        ),
      );
      if (summary.firstError != null) {
        notes.add(
          Text(
            'Technical detail: ${summary.firstError}',
            style: AppText.caption.copyWith(color: p.muted),
          ),
        );
      }
    } else if (summary != null && summary.unreadable > 0) {
      notes.add(
        Text(
          '${_photos(summary.unreadable)} could not be read and '
          '${summary.unreadable == 1 ? 'was' : 'were'} skipped.',
          style: AppText.caption.copyWith(color: p.muted),
        ),
      );
      if (summary.firstError != null) {
        notes.add(
          Text(
            'Technical detail: ${summary.firstError}',
            style: AppText.caption.copyWith(color: p.muted),
          ),
        );
      }
    }
    if (_total > 0 && _checked < _total) {
      notes.add(
        Text(
          'The scan stopped after $_checked of $_total photos.',
          style: AppText.caption.copyWith(color: p.muted),
        ),
      );
    }
    if (_access == FinderAccess.limited) {
      notes.add(
        InfoBanner(
          icon: Icons.photo_library_rounded,
          color: p.warning,
          text: 'You allowed only some photos in Android. Only those could '
              'be scanned.',
        ),
      );
    }

    if (notes.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < notes.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            notes[i],
          ],
        ],
      ),
    );
  }

  Widget _results(Palette p) {
    if (_hits.isEmpty) {
      final summary = _summary;
      final failed = summary != null && summary.readingFailed;
      return Column(
        children: [
          _resultNotes(p),
          Expanded(
            child: EmptyState(
              icon: failed
                  ? Icons.error_outline_rounded
                  : _checked == 0
                      ? Icons.photo_library_rounded
                      : Icons.verified_user_rounded,
              color: failed
                  ? p.danger
                  : _checked == 0
                      ? p.muted
                      : p.success,
              title: failed
                  ? 'The photos could not be read'
                  : _checked == 0
                      ? 'No photos to read'
                      : 'Nothing found',
              message: failed
                  ? 'Nothing can be said about your photos yet.'
                  : _checked == 0
                      ? 'KeyMaster could not find any photos to read. If you '
                          'chose "Select photos" in Android, only those are '
                          'visible to it.'
                      : 'KeyMaster read ${_photos(_checked)} and did not see '
                          'an ID number, a card number, a passport page or '
                          'password words. This is a helper, not a guarantee: '
                          'a blurry or tilted card can be missed.',
              actionLabel: 'Done',
              onAction: () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
      );
    }

    final count = _selected.length;
    return Column(
      children: [
        _resultNotes(p),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${_photos(_hits.length)} found in ${_photos(_checked)}',
                  style: AppText.subtitle.copyWith(fontSize: 15),
                ),
              ),
              TextButton(
                onPressed: () => _selectAll(count != _hits.length),
                child: Text(count == _hits.length ? 'Untick all' : 'Tick all'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            itemCount: _hits.length,
            separatorBuilder: (context, index) => const SizedBox(height: 10),
            itemBuilder: (context, index) => _hitTile(p, _hits[index]),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          decoration: BoxDecoration(
            color: p.surface,
            border: Border(top: BorderSide(color: p.border)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GradientButton(
                  label: count == 0
                      ? 'Tick the photos to move'
                      : 'Move ${_photos(count)} and delete originals',
                  icon: Icons.enhanced_encryption_rounded,
                  danger: true,
                  onPressed: count == 0 ? null : () => _move(deleteAfter: true),
                ),
                const SizedBox(height: 8),
                SoftButton(
                  label: 'Copy to the vault only, keep originals',
                  icon: Icons.copy_rounded,
                  onPressed: count == 0 ? null : () => _move(deleteAfter: false),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------
  // Phase: moving
  // ---------------------------------------------------------------

  Widget _moving(Palette p) {
    final progress = _moveTotal == 0 ? null : _moveDone / _moveTotal;
    final current = _moveDone >= _moveTotal ? _moveTotal : _moveDone + 1;
    final text = _deleting
        ? 'Waiting for Android to delete the originals...'
        : 'Saving photo $current of $_moveTotal';

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: AppText.subtitle),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: _deleting ? null : progress,
                    minHeight: 6,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Each photo has its hidden data removed, then it is '
                  'encrypted, saved and read back. This can take a little '
                  'while.',
                  style: AppText.body.copyWith(color: p.muted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const InfoBanner(
            icon: Icons.lock_outline_rounded,
            text: 'Keep KeyMaster open until this is finished.',
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------
  // Phase: done
  // ---------------------------------------------------------------

  Widget _done(Palette p) {
    final moved = _moved;
    if (moved == null) return const SizedBox.shrink();

    final saved = moved.verifiedIds.length;
    final deleted = _deletedIds.length;
    final stillThere = saved - deleted;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Finished', style: AppText.title),
                const SizedBox(height: 14),
                if (saved > 0)
                  _row(
                    p,
                    Icons.verified_rounded,
                    p.success,
                    '${_photos(saved)} saved in the "${PhotoFinderService.folderName}" '
                    'folder. Each copy was read back and decrypted to check '
                    'it.',
                  ),
                if (_askedToDelete && deleted > 0)
                  _row(
                    p,
                    Icons.delete_forever_rounded,
                    p.success,
                    '${_photos(deleted)} deleted from your gallery.',
                  ),
                if (_askedToDelete && stillThere > 0)
                  _row(
                    p,
                    Icons.warning_amber_rounded,
                    p.warning,
                    stillThere == 1
                        ? '1 original is still in your gallery. Android did '
                            'not delete it (you may have said no).'
                        : '$stillThere originals are still in your gallery. '
                            'Android did not delete them (you may have said '
                            'no).',
                  ),
                if (!_askedToDelete && saved > 0)
                  _row(
                    p,
                    Icons.photo_library_rounded,
                    p.primary,
                    'The originals were not touched. They are still in your '
                    'gallery.',
                  ),
                if (moved.failed > 0)
                  _row(
                    p,
                    Icons.error_outline_rounded,
                    p.danger,
                    '${_photos(moved.failed)} could not be moved. Their '
                    'originals were not touched.',
                  ),
                if (moved.stoppedBecause != null)
                  _row(
                    p,
                    Icons.info_outline_rounded,
                    p.muted,
                    moved.stoppedBecause!,
                  ),
              ],
            ),
          ),
          if (_askedToDelete && stillThere > 0) ...[
            const SizedBox(height: 14),
            GradientButton(
              label: 'Ask Android to delete them again',
              icon: Icons.delete_forever_rounded,
              danger: true,
              loading: _deleting,
              onPressed: _deleting ? null : _retryDelete,
            ),
          ],
          const SizedBox(height: 14),
          const InfoBanner(
            icon: Icons.cloud_off_rounded,
            text: 'KeyMaster cannot remove copies that a cloud backup (such as '
                'Google Photos) or a chat app already made. Check those '
                'separately.',
          ),
          const SizedBox(height: 18),
          GradientButton(
            label: 'Done',
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------
  // Screen
  // ---------------------------------------------------------------

  Widget _unavailable(Palette p) {
    return Column(
      children: [
        _header(p),
        Expanded(
          child: EmptyState(
            icon: Icons.lock_outline_rounded,
            color: p.muted,
            title: 'Not available here',
            message: 'ID Guard works in your real vault only.',
            actionLabel: 'Back',
            onAction: () => Navigator.of(context).maybePop(),
          ),
        ),
      ],
    );
  }

  Widget _phaseBody(Palette p) {
    switch (_phase) {
      case _Phase.intro:
        return _intro(p);
      case _Phase.scanning:
        return _scanning(p);
      case _Phase.results:
        return _results(p);
      case _Phase.moving:
        return _moving(p);
      case _Phase.done:
        return _done(p);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);

    if (!_finder.available) {
      return Scaffold(body: SafeArea(bottom: false, child: _unavailable(p)));
    }

    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          showToast(
            context,
            'Please wait until KeyMaster has finished.',
            kind: ToastKind.info,
          );
        }
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _header(p),
              Expanded(child: _phaseBody(p)),
            ],
          ),
        ),
      ),
    );
  }
}
