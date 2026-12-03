import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';

import 'crypto_service.dart';
import 'native_engine.dart';
import 'ui/theme.dart';
import 'ui/widgets.dart';

/// Shows which code does the cryptography (the Rust engine or the Dart
/// fallback), runs its self-test, and times both on this phone. The numbers
/// are evidence for the report (Tier 2, and the unlock-speed requirement).
class EngineStatusScreen extends StatefulWidget {
  const EngineStatusScreen({super.key});

  @override
  State<EngineStatusScreen> createState() => _EngineStatusScreenState();
}

class _EngineStatusScreenState extends State<EngineStatusScreen> {
  static const int _runs = 3;

  final CryptoService _crypto = CryptoService();

  List<EngineCheck>? _checks;
  bool _checking = false;

  List<int>? _rustTimes;
  List<int>? _dartTimes;
  bool? _agree;
  bool _timing = false;

  String? _error;

  bool get _rustActive => CryptoService.engineStatus.kind == EngineKind.rust;

  Future<void> _runChecks() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final checks = await CryptoService.runEngineChecks(full: true);
      if (!mounted) return;
      setState(() => _checks = checks);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'The self-test could not run.');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _runTiming() async {
    if (_timing) return;
    setState(() {
      _timing = true;
      _error = null;
      _rustTimes = null;
      _dartTimes = null;
      _agree = null;
    });
    try {
      final rust = await _crypto.benchmarkEngine(_runs, native: true);
      final dart = await _crypto.benchmarkEngine(_runs, native: false);
      final agree = await _crypto.enginesAgree();
      if (!mounted) return;
      setState(() {
        _rustTimes = rust;
        _dartTimes = dart;
        _agree = agree;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'The speed test could not run.');
    } finally {
      if (mounted) setState(() => _timing = false);
    }
  }

  int _average(List<int> times) {
    var total = 0;
    for (final ms in times) {
      total += ms;
    }
    return (total / times.length).round();
  }

  Widget _checkRow(Palette p, EngineCheck check) {
    final color = check.passed ? p.success : p.danger;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            check.passed ? Icons.check_circle_rounded : Icons.cancel_rounded,
            color: color,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              check.detail == null ? check.name : '${check.name}\n${check.detail}',
              style: AppText.caption.copyWith(color: p.text),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${check.milliseconds} ms',
            style: AppText.caption.copyWith(color: p.muted),
          ),
        ],
      ),
    );
  }

  Widget _checksCard(Palette p, List<EngineCheck> checks) {
    final passed = checks.where((check) => check.passed).length;
    final allPassed = checks.isNotEmpty && passed == checks.length;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            checks.isEmpty
                ? 'No checks ran.'
                : '$passed of ${checks.length} checks passed',
            style: AppText.subtitle.copyWith(
              color: allPassed ? p.success : p.danger,
            ),
          ),
          const SizedBox(height: 8),
          for (final check in checks) _checkRow(p, check),
          const SizedBox(height: 6),
          Text(
            'Every expected answer was made by OpenSSL or the reference '
            'Argon2 library, not by the engine.',
            style: AppText.caption.copyWith(color: p.muted),
          ),
        ],
      ),
    );
  }

  Widget _timeColumn(Palette p, String label, List<int> times, Color color) {
    final average = _average(times);
    return Expanded(
      child: Column(
        children: [
          Text(
            '$average',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text('$label (ms)', style: AppText.caption.copyWith(color: p.muted)),
          const SizedBox(height: 6),
          Text(
            times.join(', '),
            textAlign: TextAlign.center,
            style: AppText.caption.copyWith(color: p.muted),
          ),
        ],
      ),
    );
  }

  Widget _timingCard(Palette p, List<int> rust, List<int> dart, bool agree) {
    final rustAverage = _average(rust);
    final dartAverage = _average(dart);
    final ratio = rustAverage == 0 ? 0.0 : dartAverage / rustAverage;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _timeColumn(p, 'Rust, average', rust, p.accent),
              _timeColumn(p, 'Dart, average', dart, p.violet),
            ],
          ),
          const SizedBox(height: 14),
          InfoBanner(
            icon: agree ? Icons.check_circle_rounded : Icons.error_rounded,
            color: agree ? p.success : p.danger,
            text: agree
                ? 'Both engines made exactly the same key from the same PIN '
                    'and salt. That is why a vault opens with either one.'
                : 'The two engines made DIFFERENT keys. Do not use the Rust '
                    'engine, and send this result to your supervisor.',
          ),
          if (ratio > 0) ...[
            const SizedBox(height: 10),
            Text(
              'One Argon2id derivation (19 MiB, 2 passes), $_runs runs each. '
              'On this phone the Rust engine is ${ratio.toStringAsFixed(1)} '
              'times as fast as the Dart code.',
              textAlign: TextAlign.center,
              style: AppText.caption.copyWith(color: p.muted),
            ),
          ],
          if (!kReleaseMode) ...[
            const SizedBox(height: 10),
            InfoBanner(
              icon: Icons.bug_report_rounded,
              color: p.violet,
              text: 'This is a debug build. The Dart code is much slower in '
                  'debug builds, so the comparison is not fair. Run the app '
                  'with flutter run --release and test again before you copy '
                  'these numbers.',
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final status = CryptoService.engineStatus;
    final rust = _rustActive;
    final checks = _checks;
    final rustTimes = _rustTimes;
    final dartTimes = _dartTimes;
    final agree = _agree;

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Row(
              children: [
                RoundIconButton(
                  icon: Icons.arrow_back_rounded,
                  tooltip: 'Back',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const PageTitle(eyebrow: 'Tier 2', title: 'Crypto engine'),
            const SizedBox(height: 16),
            InfoBanner(
              icon: rust ? Icons.check_circle_rounded : Icons.info_rounded,
              color: rust ? p.success : p.warning,
              text: status.detail,
            ),
            const SectionLabel('In use'),
            SettingGroup(
              children: [
                SettingTile(
                  icon: Icons.memory_rounded,
                  color: rust ? p.success : p.warning,
                  title: status.label,
                  subtitle: rust
                      ? 'PIN to key, encrypting, decrypting and random bytes '
                          'are done in Rust.'
                      : 'Everything is done by the Dart code. It is slower '
                          'but makes the same bytes.',
                ),
                if (status.abiVersion != null)
                  SettingTile(
                    icon: Icons.numbers_rounded,
                    color: p.primary,
                    title: 'Interface version ${status.abiVersion}',
                    subtitle: rust
                        ? 'Passed ${status.startupChecks} start-up checks in '
                            '${status.startupMilliseconds} ms.'
                        : null,
                  ),
                SettingTile(
                  icon: Icons.lock_rounded,
                  color: p.accent,
                  title: 'AES-256-GCM and Argon2id',
                  subtitle: 'Sealed-box sharing, SHA-256 and the photo '
                      'metadata scanner are still Dart code.',
                ),
              ],
            ),
            const SectionLabel('Self-test'),
            if (checks != null) ...[
              _checksCard(p, checks),
              const SizedBox(height: 12),
            ],
            GradientButton(
              label: 'Run the self-test',
              icon: Icons.fact_check_rounded,
              loading: _checking,
              onPressed: rust && !_checking ? _runChecks : null,
            ),
            const SectionLabel('Speed'),
            if (rustTimes != null && dartTimes != null && agree != null) ...[
              _timingCard(p, rustTimes, dartTimes, agree),
              const SizedBox(height: 12),
            ],
            GradientButton(
              label: 'Compare Rust and Dart',
              icon: Icons.speed_rounded,
              loading: _timing,
              onPressed: rust && !_timing ? _runTiming : null,
            ),
            if (_timing) ...[
              const SizedBox(height: 10),
              Text(
                'Timing $_runs unlocks with each engine...',
                textAlign: TextAlign.center,
                style: AppText.caption.copyWith(color: p.muted),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              InfoBanner(
                icon: Icons.error_rounded,
                color: p.danger,
                text: _error!,
              ),
            ],
            if (!rust) ...[
              const SizedBox(height: 16),
              Text(
                'The buttons work when the Rust engine is in use. To install '
                'it, follow the Tier 2 guide: build the libraries on GitHub, '
                'run install_engine_libs.ps1, then run the app again.',
                textAlign: TextAlign.center,
                style: AppText.caption.copyWith(color: p.muted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
