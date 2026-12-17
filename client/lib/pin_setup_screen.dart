import 'dart:async';

import 'package:flutter/material.dart';

import 'app_settings.dart';
import 'home_shell.dart';
import 'password_tools.dart';
import 'recovery_phrase_screen.dart';
import 'security_service.dart';
import 'sync_service.dart';
import 'ui/pin_entry.dart';
import 'ui/theme.dart';
import 'ui/widgets.dart';
import 'vault_store.dart';

enum _Stage { create, confirm }

/// First run: the user picks a 6-digit Master PIN on a keypad and repeats it.
/// Then the app creates the vault, offers fingerprint unlock and moves on to
/// the recovery phrase.
///
/// With [restore] (Tier 3), the same screen sets up a new phone from the sync
/// server: the vault gets a new PIN and a new key, the 12 words typed to
/// restore become its recovery phrase, and the items found on the server are
/// put into it. The phrase step is then skipped, because it already exists.
class PinSetupScreen extends StatefulWidget {
  final SyncRestorePlan? restore;

  const PinSetupScreen({super.key, this.restore});

  @override
  State<PinSetupScreen> createState() => _PinSetupScreenState();
}

class _PinSetupScreenState extends State<PinSetupScreen> {
  final GlobalKey<PinEntryState> _pad = GlobalKey<PinEntryState>();

  _Stage _stage = _Stage.create;
  String _firstPin = '';
  String? _problem;
  bool _biometricSupported = false;
  bool _useBiometric = true;
  bool _working = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _checkBiometric();
  }

  Future<void> _checkBiometric() async {
    final supported = await SecurityService().isBiometricSupported();
    if (!mounted) return;
    setState(() {
      _biometricSupported = supported;
      _useBiometric = supported;
    });
  }

  Future<void> _onPin(String pin) async {
    if (_working) return;

    if (_stage == _Stage.create) {
      final problem = PinPolicy.validate(pin);
      if (problem != null) {
        setState(() => _problem = problem);
        unawaited(_pad.currentState?.showError());
        return;
      }
      setState(() {
        _firstPin = pin;
        _stage = _Stage.confirm;
        _problem = null;
      });
      _pad.currentState?.clear();
      return;
    }

    if (pin != _firstPin) {
      setState(() {
        _problem = 'The two PINs did not match. Please start again.';
        _stage = _Stage.create;
        _firstPin = '';
      });
      unawaited(_pad.currentState?.showError());
      return;
    }
    await _createVault(pin);
  }

  Future<void> _createVault(String pin) async {
    setState(() {
      _working = true;
      _problem = null;
    });
    try {
      // Creates the vault key, wraps it with the PIN and leaves it unlocked.
      final security = SecurityService();
      await security.setupVault(pin);
      await VaultStore.instance.load(force: true);

      // Fingerprint unlock is optional and needs one scan. If the user
      // cancels it, the vault is still created and it can be switched on
      // later in Settings.
      if (_useBiometric && _biometricSupported) {
        final enabled = await security.enableBiometrics();
        AppSettings.instance.setBiometricOn(enabled);
      }

      final plan = widget.restore;
      if (plan != null) {
        // The 12 words typed to restore are this vault's recovery phrase too,
        // so the same words keep working for recovery and for sync.
        await security.storeRecoveryWords(plan.words);
        await SyncService.instance.adoptRestore(plan);
        await AppSettings.instance.setOnboardingDone();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _stage = _Stage.create;
        _firstPin = '';
        _problem = 'Could not create the vault. Please try again.';
      });
      _pad.currentState?.clear();
      return;
    }
    if (!mounted) return;
    AppSettings.instance.recordUnlock();
    setState(() {
      _working = false;
      _done = true;
    });

    await Future<void>.delayed(const Duration(milliseconds: 1400));
    if (!mounted) return;
    if (widget.restore != null) {
      // The recovery phrase already exists (the 12 words just typed).
      Navigator.of(context).pushAndRemoveUntil(
        fadeRoute<void>(const HomeShell()),
        (route) => false,
      );
      return;
    }
    // Next comes the recovery phrase, so a forgotten PIN is not the end.
    Navigator.of(context).pushAndRemoveUntil(
      fadeRoute<void>(const RecoveryPhraseScreen(firstRun: true)),
      (route) => false,
    );
  }

  void _goBack() {
    setState(() {
      _stage = _Stage.create;
      _firstPin = '';
      _problem = null;
    });
    _pad.currentState?.clear();
  }

  Widget _header(Palette p) {
    final confirm = _stage == _Stage.confirm;
    final restore = widget.restore;
    final intro = restore == null
        ? 'Six digits that open everything. Next you will get a '
            '12-word recovery phrase, in case you ever forget it.'
        : 'Six digits that open the vault on this phone. They can be '
            'different from the PIN on your other phone. Your '
            '${restore.items.length} synced '
            '${restore.items.length == 1 ? 'item comes' : 'items come'} '
            'back after this.';
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      child: Column(
        key: ValueKey<_Stage>(_stage),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: p.primary.withAlpha(30),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              confirm ? 'SET PIN · 2 OF 2' : 'SET PIN · 1 OF 2',
              style: AppText.overline.copyWith(color: p.primary),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            confirm ? 'Confirm your PIN' : 'Create your Master PIN',
            textAlign: TextAlign.center,
            style: AppText.display.copyWith(fontSize: 26),
          ),
          const SizedBox(height: 10),
          Text(
            confirm ? 'Enter the same six digits once more.' : intro,
            textAlign: TextAlign.center,
            style: AppText.body.copyWith(color: p.muted),
          ),
        ],
      ),
    );
  }

  Widget _doneView(Palette p) {
    final restore = widget.restore;
    return Center(
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: 1),
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeOutBack,
        builder: (context, t, child) {
          final opacity = t > 1 ? 1.0 : (t < 0 ? 0.0 : t);
          return Opacity(
            opacity: opacity,
            child: Transform.scale(scale: 0.6 + 0.4 * t, child: child),
          );
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(colors: [p.success, p.accent]),
                boxShadow: [
                  BoxShadow(color: p.success.withAlpha(110), blurRadius: 40),
                ],
              ),
              child: const Icon(Icons.check_rounded, color: Colors.white, size: 60),
            ),
            const SizedBox(height: 24),
            const Text('Your vault is ready', style: AppText.display),
            const SizedBox(height: 10),
            Text(
              restore == null
                  ? 'Encrypted and stored only on this phone.'
                  : 'Restored ${restore.items.length} '
                      '${restore.items.length == 1 ? 'item' : 'items'} and '
                      'locked them with your new PIN.',
              textAlign: TextAlign.center,
              style: AppText.body.copyWith(color: p.muted),
            ),
            const SizedBox(height: 4),
            Text(
              restore == null
                  ? 'One more step: your recovery phrase.'
                  : 'Your 12 words are the recovery phrase of this vault.',
              textAlign: TextAlign.center,
              style: AppText.body.copyWith(color: p.muted),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Scaffold(
      body: AuroraBackground(
        child: SafeArea(
          child: _done
              ? _doneView(p)
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                  child: Column(
                    children: [
                      SizedBox(
                        height: 48,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: _stage == _Stage.confirm && !_working
                              ? IconButton(
                                  onPressed: _goBack,
                                  icon: Icon(Icons.arrow_back_rounded, color: p.text),
                                )
                              : null,
                        ),
                      ),
                      _header(p),
                      const SizedBox(height: 28),
                      PinEntry(
                        key: _pad,
                        enabled: !_working,
                        onCompleted: _onPin,
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 40,
                        child: Center(
                          child: _working
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    ),
                                    const SizedBox(width: 10),
                                    Text(
                                      'Securing your vault with Argon2id...',
                                      style: AppText.caption.copyWith(color: p.muted),
                                    ),
                                  ],
                                )
                              : _problem != null
                                  ? Text(
                                      _problem!,
                                      textAlign: TextAlign.center,
                                      style: AppText.caption.copyWith(
                                        color: p.danger,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    )
                                  : null,
                        ),
                      ),
                      if (_biometricSupported && _stage == _Stage.create) ...[
                        const SizedBox(height: 8),
                        AppCard(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          child: Row(
                            children: [
                              IconBadge(
                                icon: Icons.fingerprint_rounded,
                                color: p.accent,
                                size: 40,
                              ),
                              const SizedBox(width: 14),
                              const Expanded(
                                child: Text(
                                  'Unlock with fingerprint',
                                  style: AppText.subtitle,
                                ),
                              ),
                              Switch(
                                value: _useBiometric,
                                onChanged: (value) =>
                                    setState(() => _useBiometric = value),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
