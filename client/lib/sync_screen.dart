import 'package:flutter/material.dart';

import 'confirm_pin_sheet.dart';
import 'sync_client.dart';
import 'sync_service.dart';
import 'sync_state.dart';
import 'ui/format.dart';
import 'ui/theme.dart';
import 'ui/widgets.dart';

/// Settings > Sync (prototype).
///
/// Copies passwords and notes to the user's own KeyMaster server as sealed
/// items, and back. The server holds ciphertext only. The screen says plainly
/// what is and is not covered, because this is a prototype.
class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key});

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  final SyncService _service = SyncService.instance;
  final TextEditingController _server = TextEditingController();
  final TextEditingController _phrase = TextEditingController();

  SyncState? _state;
  bool _loading = true;

  /// What the last action said. [_isError] picks the colour.
  String? _message;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _server.dispose();
    _phrase.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final state = await _service.loadState();
    if (!mounted) return;
    setState(() {
      _state = state;
      _loading = false;
    });
  }

  void _say(String text, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _message = text;
      _isError = error;
    });
  }

  // ---------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------

  Future<void> _turnOn() async {
    FocusScope.of(context).unfocus();
    final ok = await confirmPin(
      context,
      title: 'Turn on sync',
      message: 'Enter your Master PIN to continue.',
    );
    if (!ok || !mounted) return;

    _say('Making the keys from your 12 words and contacting the server...');
    try {
      final report = await _service.enable(
        serverText: _server.text,
        phraseText: _phrase.text,
      );
      _phrase.clear();
      await _reload();
      _say('Sync is on. ${report.summary}');
    } catch (error) {
      _say(SyncService.explain(error), error: true);
    }
  }

  Future<void> _syncNow() async {
    _say('Syncing...');
    try {
      final report = await _service.syncNow();
      await _reload();
      _say(report.summary);
    } catch (error) {
      _say(SyncService.explain(error), error: true);
    }
  }

  Future<void> _showLog() async {
    _say('Asking the server for its log...');
    try {
      final entries = await _service.serverLog();
      if (!mounted) return;
      _say('The server log has ${entries.length} '
          '${entries.length == 1 ? 'entry' : 'entries'}.');
      await showAppSheet<void>(
        context,
        builder: (sheetContext) => _LogSheet(entries: entries),
      );
    } catch (error) {
      _say(SyncService.explain(error), error: true);
    }
  }

  Future<void> _turnOffHere() async {
    final sure = await confirmAction(
      context,
      title: 'Turn off sync on this phone?',
      message: 'This phone stops syncing and forgets the sync keys. Your '
          'passwords and notes stay here, and the sealed copies stay on the '
          'server. You can turn sync on again with the same 12 words.',
      confirmLabel: 'Turn off',
      icon: Icons.sync_disabled_rounded,
    );
    if (!sure || !mounted) return;
    await _service.turnOffHere();
    await _reload();
    _say('Sync is off on this phone.');
  }

  Future<void> _deleteServerCopy() async {
    final sure = await confirmAction(
      context,
      title: 'Delete the server copy?',
      message: 'Every sealed item and the account are deleted from the '
          'server, and sync turns off here. Your passwords and notes on this '
          'phone stay. Another phone that relied on the server loses its '
          'copy. This cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
      icon: Icons.delete_forever_rounded,
    );
    if (!sure || !mounted) return;
    final ok = await confirmPin(
      context,
      title: 'Delete the server copy',
      message: 'Enter your Master PIN to continue.',
    );
    if (!ok || !mounted) return;

    _say('Deleting the server copy...');
    try {
      await _service.deleteServerCopy();
      await _reload();
      _say('The server copy is deleted and sync is off.');
    } catch (error) {
      _say(SyncService.explain(error), error: true);
    }
  }

  // ---------------------------------------------------------------
  // Pieces
  // ---------------------------------------------------------------

  Widget _explain(Palette p) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconBadge(icon: Icons.enhanced_encryption_rounded, color: p.accent, size: 40),
              const SizedBox(width: 12),
              const Expanded(
                child: Text('The server cannot read it', style: AppText.subtitle),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Each password and note is locked on this phone before it is sent. '
            'The key that locks it is made from your 12 recovery words and '
            'never leaves the phone. The server stores only locked data, so '
            'even its owner cannot read your items. A second phone with the '
            'same 12 words can take them back.',
            style: AppText.body.copyWith(color: p.muted),
          ),
        ],
      ),
    );
  }

  Widget _limits(Palette p) {
    return InfoBanner(
      icon: Icons.info_outline_rounded,
      color: p.violet,
      text: 'Prototype limits: sync runs only when you press Sync now. Photos '
          'and the decoy vault are not synced. The server can see how many '
          'items you have, their size and when they changed, but not what '
          'they contain. Use a server on your own network, or one with '
          'https://.',
    );
  }

  Widget _setup(Palette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Turn on'),
        AppField(
          controller: _server,
          label: 'Server address',
          icon: Icons.dns_rounded,
          hint: 'http://192.168.1.20:3000',
          secret: true,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 12),
        AppField(
          controller: _phrase,
          label: 'Your 12 recovery words',
          icon: Icons.key_rounded,
          hint: 'The phrase of this vault',
          secret: true,
          maxLines: 3,
          minLines: 3,
        ),
        const SizedBox(height: 8),
        Text(
          'These must be the words you wrote down for this vault '
          '(Settings > Recovery phrase). They are checked here and never '
          'sent to the server.',
          style: AppText.caption.copyWith(color: p.muted),
        ),
        const SizedBox(height: 16),
        GradientButton(
          label: _service.busy ? 'Working...' : 'Turn on sync',
          icon: Icons.sync_rounded,
          loading: _service.busy,
          onPressed: _service.busy ? null : _turnOn,
        ),
      ],
    );
  }

  Widget _on(Palette p, SyncState state) {
    final last = state.lastSync;
    final busy = _service.busy;
    final shortId = '${state.accountId.substring(0, 8)}...';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconBadge(icon: Icons.check_circle_rounded, color: p.success, size: 40),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text('Sync is on', style: AppText.subtitle),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _fact(p, 'Server', state.serverUrl),
              _fact(p, 'Account', shortId),
              _fact(
                p,
                'Last sync',
                last == null ? 'Not yet' : '${timeAgo(last)} (${formatDateTime(last)})',
              ),
              _fact(p, 'Items tracked', '${state.base.length}'),
            ],
          ),
        ),
        const SizedBox(height: 16),
        GradientButton(
          label: busy ? 'Syncing...' : 'Sync now',
          icon: Icons.sync_rounded,
          loading: busy,
          onPressed: busy ? null : _syncNow,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: SoftButton(
                label: 'Server log',
                icon: Icons.receipt_long_rounded,
                onPressed: busy ? null : _showLog,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SoftButton(
                label: 'Turn off here',
                icon: Icons.sync_disabled_rounded,
                color: p.warning,
                onPressed: busy ? null : _turnOffHere,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SoftButton(
          label: 'Delete the server copy',
          icon: Icons.delete_forever_rounded,
          color: p.danger,
          onPressed: busy ? null : _deleteServerCopy,
        ),
      ],
    );
  }

  Widget _fact(Palette p, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: Text(label, style: AppText.caption.copyWith(color: p.muted)),
          ),
          Expanded(
            child: Text(
              value,
              style: AppText.caption.copyWith(
                color: p.text,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _status(Palette p) {
    final text = _message;
    if (text == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: InfoBanner(
        icon: _isError ? Icons.error_outline_rounded : Icons.info_outline_rounded,
        color: _isError ? p.danger : p.primary,
        text: text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return ListenableBuilder(
      listenable: _service,
      builder: (context, child) {
        final state = _state;
        return PopScope(
          // Leaving in the middle of a sync could stop it half way.
          canPop: !_service.busy,
          child: Scaffold(
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: [
                  Row(
                    children: [
                      RoundIconButton(
                        icon: Icons.arrow_back_rounded,
                        tooltip: 'Back',
                        onPressed: _service.busy
                            ? null
                            : () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const PageTitle(eyebrow: 'Prototype', title: 'Sync'),
                  const SizedBox(height: 16),
                  _explain(p),
                  const SizedBox(height: 12),
                  _limits(p),
                  const SizedBox(height: 8),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (state == null)
                    _setup(p)
                  else ...[
                    const SectionLabel('This phone'),
                    _on(p, state),
                  ],
                  _status(p),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The server's own record of what happened to this account. It lists events
/// and times, never the content of an item.
class _LogSheet extends StatelessWidget {
  final List<AuditEntry> entries;
  const _LogSheet({required this.entries});

  static String _name(String event) {
    switch (event) {
      case 'account_created':
        return 'Account created';
      case 'login_ok':
        return 'Login';
      case 'login_failed':
        return 'Wrong login key';
      case 'item_put':
        return 'Item saved';
      case 'item_deleted':
        return 'Item deleted';
      default:
        return event;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('What the server recorded', style: AppText.title),
          const SizedBox(height: 6),
          Text(
            'Newest first. Only events and times: the server never sees what '
            'an item contains.',
            style: AppText.body.copyWith(color: p.muted),
          ),
          const SizedBox(height: 14),
          if (entries.isEmpty)
            Text('Nothing recorded yet.', style: AppText.body.copyWith(color: p.muted))
          else
            for (final entry in entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        entry.detail.isEmpty
                            ? _name(entry.event)
                            : '${_name(entry.event)} (${entry.detail})',
                        style: AppText.body.copyWith(color: p.text),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      formatDateTime(entry.at),
                      style: AppText.caption.copyWith(color: p.muted),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}
