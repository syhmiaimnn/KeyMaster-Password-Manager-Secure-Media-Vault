import 'package:flutter/material.dart';

import 'pin_setup_screen.dart';
import 'sync_service.dart';
import 'ui/theme.dart';
import 'ui/widgets.dart';

/// A new phone (or this phone after "Erase all data") takes its passwords and
/// notes back from the user's own KeyMaster server.
///
/// Only the 12 words are needed. They open the same account on the server and
/// the same seal key, so nothing else has to be carried between the phones.
/// Nothing is saved on this phone until a new PIN has been chosen.
class RestoreSyncScreen extends StatefulWidget {
  const RestoreSyncScreen({super.key});

  @override
  State<RestoreSyncScreen> createState() => _RestoreSyncScreenState();
}

class _RestoreSyncScreenState extends State<RestoreSyncScreen> {
  final TextEditingController _server = TextEditingController();
  final TextEditingController _phrase = TextEditingController();

  bool _working = false;
  String? _problem;
  SyncRestorePlan? _plan;

  @override
  void dispose() {
    _server.dispose();
    _phrase.dispose();
    super.dispose();
  }

  Future<void> _find() async {
    if (_working) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _working = true;
      _problem = null;
      _plan = null;
    });
    try {
      final plan = await SyncService.instance.prepareRestore(
        serverText: _server.text,
        phraseText: _phrase.text,
      );
      if (!mounted) return;
      setState(() {
        _working = false;
        _plan = plan;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _problem = SyncService.explain(error);
      });
    }
  }

  void _continue() {
    final plan = _plan;
    if (plan == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => PinSetupScreen(restore: plan),
      ),
    );
  }

  /// Typing again drops an earlier result, so the screen never offers items
  /// found with other words or another address.
  void _edited(String _) {
    if (_plan != null || _problem != null) {
      setState(() {
        _plan = null;
        _problem = null;
      });
    }
  }

  Widget _result(Palette p, SyncRestorePlan plan) {
    final count = plan.items.length;
    final text = count == 0
        ? 'The account was found, but it holds no passwords or notes yet. You '
            'can still continue and start with an empty vault.'
        : 'Found $count ${count == 1 ? 'item' : 'items'} '
            '(${_kinds(plan)}). They are opened here on this phone and locked '
            'again with the new PIN you choose next.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InfoBanner(
          icon: Icons.check_circle_rounded,
          color: p.success,
          text: text,
        ),
        if (plan.unreadable > 0) ...[
          const SizedBox(height: 10),
          InfoBanner(
            icon: Icons.warning_amber_rounded,
            color: p.warning,
            text: '${plan.unreadable} '
                '${plan.unreadable == 1 ? 'item' : 'items'} could not be '
                'opened and will be skipped.',
          ),
        ],
        const SizedBox(height: 16),
        GradientButton(
          label: 'Continue and set a PIN',
          icon: Icons.arrow_forward_rounded,
          onPressed: _continue,
        ),
      ],
    );
  }

  String _kinds(SyncRestorePlan plan) {
    var passwords = 0;
    var notes = 0;
    for (final item in plan.items) {
      if (item.isPassword) passwords++;
      if (item.isNote) notes++;
    }
    return '$passwords ${passwords == 1 ? 'password' : 'passwords'}, '
        '$notes ${notes == 1 ? 'note' : 'notes'}';
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final plan = _plan;
    return PopScope(
      canPop: !_working,
      child: Scaffold(
        body: AuroraBackground(
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: RoundIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: 'Back',
                      onPressed:
                          _working ? null : () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text('Restore from sync', style: AppText.display),
                  const SizedBox(height: 10),
                  Text(
                    'Take your passwords and notes back from your own KeyMaster '
                    'server. You need its address and the 12-word recovery '
                    'phrase of the vault that was synced. Photos are not '
                    'synced, so they do not come back.',
                    style: AppText.body.copyWith(color: p.muted),
                  ),
                  const SizedBox(height: 20),
                  AppField(
                    controller: _server,
                    label: 'Server address',
                    icon: Icons.dns_rounded,
                    hint: 'http://192.168.1.20:3000',
                    secret: true,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.next,
                    onChanged: _edited,
                  ),
                  const SizedBox(height: 12),
                  AppField(
                    controller: _phrase,
                    label: 'Your 12 recovery words',
                    icon: Icons.key_rounded,
                    hint: 'word1 word2 word3 ...',
                    secret: true,
                    maxLines: 3,
                    minLines: 3,
                    onChanged: _edited,
                  ),
                  const SizedBox(height: 18),
                  if (plan == null)
                    GradientButton(
                      label: _working ? 'Looking...' : 'Find my items',
                      icon: Icons.cloud_download_rounded,
                      loading: _working,
                      onPressed: _working ? null : _find,
                    )
                  else
                    _result(p, plan),
                  if (_working) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Making the keys from your words takes a few seconds.',
                      textAlign: TextAlign.center,
                      style: AppText.caption.copyWith(color: p.muted),
                    ),
                  ],
                  if (_problem != null) ...[
                    const SizedBox(height: 14),
                    InfoBanner(
                      icon: Icons.error_outline_rounded,
                      color: p.danger,
                      text: _problem!,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
