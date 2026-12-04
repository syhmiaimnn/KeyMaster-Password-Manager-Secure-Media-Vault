// Flutter and ML Kit constructors may or may not be const depending on the
// package version. Plain constructor calls always compile, so the const lints
// are switched off here.
// ignore_for_file: prefer_const_constructors, prefer_const_literals_to_create_immutables

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'image_fit.dart';
import 'media_vault_service.dart';
import 'redaction_rules.dart';
import 'share_shield_service.dart';
import 'shield_painter.dart';
import 'shield_planner.dart';
import 'ui/theme.dart';
import 'ui/widgets.dart';

/// What the screen hands back to the viewer: the photo to share.
class ShieldResult {
  const ShieldResult({required this.bytes, required this.coveredCount});

  /// A clean JPEG, ready for the share sheet.
  final Uint8List bytes;

  /// How many areas were covered. 0 means the user chose to share the clean
  /// copy as it is.
  final int coveredCount;

  bool get isCovered => coveredCount > 0;
}

/// Shows a photo that is about to be shared, with the faces, ID and card
/// numbers, plates and addresses that KeyMaster found marked on it. The user
/// checks the marks, adds or removes some, looks at the After view, and then
/// shares the covered copy. The photo in the vault is never changed.
///
/// Pops with a [ShieldResult], or with null when the user goes back.
class ShareShieldScreen extends StatefulWidget {
  const ShareShieldScreen({
    super.key,
    required this.source,
    required this.media,
  });

  /// The clean copy of the vault photo (no hidden data, upright).
  final Uint8List source;

  final MediaVaultService media;

  @override
  State<ShareShieldScreen> createState() => _ShareShieldScreenState();
}

class _ShareShieldScreenState extends State<ShareShieldScreen> {
  static const List<ShieldKind> _categories = <ShieldKind>[
    ShieldKind.face,
    ShieldKind.idNumber,
    ShieldKind.plate,
    ShieldKind.address,
  ];

  final ShareShieldService _service = ShareShieldService();
  final TransformationController _view = TransformationController();

  ui.Image? _image;
  ShieldPlanner? _planner;
  ShieldAnalysis? _analysis;
  String? _loadError;

  // Boxes the user switched off (found boxes only) and boxes the user added.
  final Set<ShieldBox> _off = <ShieldBox>{};
  final List<ShieldBox> _manual = <ShieldBox>[];

  List<PlannedRect> _rects = const <PlannedRect>[];
  List<ShieldOverlay> _overlays = const <ShieldOverlay>[];

  bool _showAfter = false;
  bool _drawing = false;
  bool _busy = false;
  double _zoom = 1;

  // A box that is being drawn, in photo pixels.
  Rect? _draft;
  Offset? _dragStart;
  int? _dragPointer;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _view.dispose();
    _image?.dispose();
    unawaited(ShareShieldService.clearTemporaryFiles());
    super.dispose();
  }

  // ---------------------------------------------------------------
  // Loading
  // ---------------------------------------------------------------

  Future<void> _load() async {
    try {
      final image = await _service.decode(widget.source);
      final pixels = await _service.pixelsOf(image);
      final analysis = await _service.analyse(widget.source);
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() {
        _image = image;
        _planner = ShieldPlanner(pixels, image.width, image.height);
        _analysis = analysis;
        _rebuildCovers();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e is ShieldException
            ? e.message
            : 'This photo could not be checked.';
      });
    }
  }

  // ---------------------------------------------------------------
  // What is covered
  // ---------------------------------------------------------------

  List<ShieldBox> get _faces => _analysis?.faces ?? const <ShieldBox>[];
  List<ShieldBox> get _found => _analysis?.found ?? const <ShieldBox>[];

  List<ShieldBox> get _all => <ShieldBox>[..._faces, ..._found, ..._manual];

  List<ShieldBox> get _active => <ShieldBox>[
        for (final box in _all)
          if (!_off.contains(box)) box,
      ];

  List<ShieldBox> _ofKind(ShieldKind kind) => <ShieldBox>[
        for (final box in <ShieldBox>[..._faces, ..._found])
          if (box.kind == kind) box,
      ];

  Color _colorFor(Palette p, ShieldKind kind) {
    switch (kind) {
      case ShieldKind.face:
        return p.violet;
      case ShieldKind.idNumber:
        return p.danger;
      case ShieldKind.plate:
        return p.warning;
      case ShieldKind.address:
        return p.accent;
      case ShieldKind.manual:
        return p.primary;
    }
  }

  // Builds the lists that the painter uses. Call inside setState.
  void _rebuildCovers() {
    final planner = _planner;
    if (planner == null) return;
    final p = Palette.of(context);
    _rects = planner.rectsForAll(_active);
    _overlays = <ShieldOverlay>[
      for (final box in _all)
        ShieldOverlay(
          box: box,
          color: _colorFor(p, box.kind),
          active: !_off.contains(box),
        ),
    ];
  }

  void _changed(VoidCallback change) {
    setState(() {
      change();
      _rebuildCovers();
    });
  }

  void _toggleKind(ShieldKind kind) {
    final boxes = _ofKind(kind);
    if (boxes.isEmpty) return;
    final allOn = boxes.every((box) => !_off.contains(box));
    _changed(() {
      if (allOn) {
        _off.addAll(boxes);
      } else {
        _off.removeAll(boxes);
      }
    });
  }

  // ---------------------------------------------------------------
  // Touch
  // ---------------------------------------------------------------

  void _onTap(Offset local, ImageFit fit) {
    final analysis = _analysis;
    final image = _image;
    if (analysis == null || image == null || _busy || _drawing) return;
    if (!fit.covers(local.dx, local.dy)) return;

    final x = fit.toImageX(local.dx);
    final y = fit.toImageY(local.dy);
    final width = image.width.toDouble();
    final height = image.height.toDouble();

    // About 10 screen pixels of slack, so a small box is easy to hit.
    final slack = 10 / (fit.scale * _zoom);

    // 1. A box that is already there: switch it off or on (a box that the
    //    user added is removed).
    ShieldBox? hit;
    for (final box in _all) {
      if (!box.paddedBy(slack, width, height).contains(x, y)) continue;
      if (hit == null || box.area < hit.area) hit = box;
    }
    if (hit != null) {
      final box = hit;
      _changed(() {
        if (_manual.contains(box)) {
          _manual.remove(box);
        } else if (_off.contains(box)) {
          _off.remove(box);
        } else {
          _off.add(box);
        }
      });
      return;
    }

    // 2. A line of text that the rules did not mark: cover it.
    ShieldBox? line;
    for (final candidate in analysis.lines) {
      if (!candidate.paddedBy(slack, width, height).contains(x, y)) continue;
      if (line == null || candidate.area < line.area) line = candidate;
    }
    if (line != null) {
      final picked = line;
      _changed(() {
        _manual.add(
          ShieldBox(
            kind: ShieldKind.manual,
            left: picked.left,
            top: picked.top,
            right: picked.right,
            bottom: picked.bottom,
          ),
        );
      });
      return;
    }

    showToast(
      context,
      'Nothing to cover here. Use "Draw a box" to cover any part of the photo.',
    );
  }

  void _pointerDown(PointerDownEvent event, ImageFit fit) {
    if (!_drawing || _busy || _dragPointer != null) return;
    final local = event.localPosition;
    if (!fit.covers(local.dx, local.dy)) return;
    _dragPointer = event.pointer;
    final start = Offset(fit.toImageX(local.dx), fit.toImageY(local.dy));
    _dragStart = start;
    setState(() => _draft = Rect.fromPoints(start, start));
  }

  void _pointerMove(PointerMoveEvent event, ImageFit fit) {
    if (event.pointer != _dragPointer) return;
    final start = _dragStart;
    final image = _image;
    if (start == null || image == null) return;
    final local = event.localPosition;
    final end = Offset(
      _within(fit.toImageX(local.dx), image.width.toDouble()),
      _within(fit.toImageY(local.dy), image.height.toDouble()),
    );
    setState(() => _draft = Rect.fromPoints(start, end));
  }

  // [value] kept between 0 and [limit].
  static double _within(double value, double limit) {
    if (value < 0) return 0;
    if (value > limit) return limit;
    return value;
  }

  void _pointerUp(PointerEvent event, ImageFit fit) {
    if (event.pointer != _dragPointer) return;
    final draft = _draft;
    final image = _image;
    _dragPointer = null;
    _dragStart = null;
    if (draft == null || image == null) {
      setState(() => _draft = null);
      return;
    }
    final minimum = 12 / (fit.scale * _zoom);
    if (event is PointerCancelEvent ||
        draft.width < minimum ||
        draft.height < minimum) {
      setState(() => _draft = null);
      return;
    }
    _changed(() {
      _draft = null;
      _manual.add(
        ShieldBox(
          kind: ShieldKind.manual,
          left: draft.left,
          top: draft.top,
          right: draft.right,
          bottom: draft.bottom,
        ),
      );
    });
  }

  // ---------------------------------------------------------------
  // Sharing
  // ---------------------------------------------------------------

  Future<void> _shareCovered() async {
    final image = _image;
    final planner = _planner;
    if (image == null || planner == null || _busy) return;
    final active = _active;
    if (active.isEmpty) return;

    setState(() => _busy = true);
    try {
      final jpeg = await _service.exportCovered(
        source: image,
        rects: planner.rectsForAll(active),
        media: widget.media,
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        ShieldResult(bytes: jpeg, coveredCount: active.length),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showToast(
        context,
        e is ShieldException ? e.message : 'The covered copy could not be made.',
        kind: ToastKind.error,
      );
    }
  }

  void _shareUncovered() {
    if (_busy) return;
    Navigator.of(context).pop(
      ShieldResult(bytes: widget.source, coveredCount: 0),
    );
  }

  // ---------------------------------------------------------------
  // Screen
  // ---------------------------------------------------------------

  Widget _header(Palette p) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Row(
        children: [
          RoundIconButton(
            icon: Icons.arrow_back_rounded,
            tooltip: 'Back',
            onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: PageTitle(eyebrow: 'Before you share', title: 'Protect this photo'),
          ),
        ],
      ),
    );
  }

  Widget _centered(Palette p, Widget child) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: child,
      ),
    );
  }

  Widget _checking(Palette p) {
    return _centered(
      p,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 36,
            height: 36,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
          const SizedBox(height: 20),
          Text(
            'Looking for faces, ID and card numbers, plates and addresses',
            textAlign: TextAlign.center,
            style: AppText.subtitle.copyWith(color: p.text),
          ),
          const SizedBox(height: 8),
          Text(
            'This happens on this phone. Nothing is sent anywhere.',
            textAlign: TextAlign.center,
            style: AppText.caption.copyWith(color: p.muted),
          ),
        ],
      ),
    );
  }

  Widget _failed(Palette p, String message) {
    return _centered(
      p,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InfoBanner(
            icon: Icons.warning_amber_rounded,
            color: p.warning,
            text: '$message KeyMaster cannot show what is private in this photo. '
                'Look at it yourself before you share it.',
          ),
          const SizedBox(height: 16),
          GradientButton(
            label: 'Share without covering anything',
            icon: Icons.share_rounded,
            onPressed: _shareUncovered,
          ),
          const SizedBox(height: 8),
          SoftButton(
            label: 'Go back',
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }

  Widget _preview(Palette p) {
    final image = _image!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final fit = ImageFit(
          imageWidth: image.width.toDouble(),
          imageHeight: image.height.toDouble(),
          areaWidth: size.width,
          areaHeight: size.height,
        );
        return ColoredBox(
          color: const Color(0xFF05070D),
          child: ClipRect(
            child: InteractiveViewer(
              transformationController: _view,
              minScale: 1,
              maxScale: 8,
              panEnabled: !_drawing,
              scaleEnabled: !_drawing,
              onInteractionEnd: (details) {
                final zoom = _view.value.getMaxScaleOnAxis();
                if ((zoom - _zoom).abs() > 0.01) setState(() => _zoom = zoom);
              },
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: Listener(
                  onPointerDown: (event) => _pointerDown(event, fit),
                  onPointerMove: (event) => _pointerMove(event, fit),
                  onPointerUp: (event) => _pointerUp(event, fit),
                  onPointerCancel: (event) => _pointerUp(event, fit),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: _drawing
                        ? null
                        : (details) => _onTap(details.localPosition, fit),
                    child: CustomPaint(
                      size: size,
                      painter: ShieldPreviewPainter(
                        image: image,
                        rects: _rects,
                        overlays: _overlays,
                        lines: _analysis?.lines ?? const <ShieldBox>[],
                        showAfter: _showAfter,
                        zoom: _zoom,
                        lineColor: Colors.white.withAlpha(90),
                        draftColor: p.primary,
                        draft: _draft,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _notice(Palette p) {
    final analysis = _analysis!;
    final problems = <String>[
      if (analysis.textProblem != null) 'text',
      if (analysis.faceProblem != null) 'faces',
    ];
    if (problems.isNotEmpty) {
      final detail = analysis.technicalDetail;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InfoBanner(
            icon: Icons.warning_amber_rounded,
            color: p.warning,
            text: 'KeyMaster could not check ${problems.join(' and ')} in this '
                'photo. Look at it yourself and cover anything private.',
          ),
          if (detail != null) ...[
            const SizedBox(height: 6),
            Text(
              'Technical detail: $detail',
              style: AppText.caption.copyWith(color: p.muted),
            ),
          ],
        ],
      );
    }
    if (analysis.isEmpty && _manual.isEmpty) {
      return InfoBanner(
        icon: Icons.info_outline_rounded,
        text: 'Nothing was found by itself. That does not prove the photo is '
            'safe. Tap a line of text to cover it, or use Draw a box.',
      );
    }
    return Text(
      _drawing
          ? 'Drag on the photo to draw a box. It is covered with a solid bar.'
          : 'Tap a box to uncover it, or a line of text to cover it. '
              'Pinch to zoom. Check the After view before you share.',
      style: AppText.caption.copyWith(color: p.muted),
    );
  }

  Widget _controls(Palette p) {
    final covered = _active.length;
    final bottom = MediaQuery.of(context).padding.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 12 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              PillChip(
                label: 'Before',
                icon: Icons.visibility_outlined,
                selected: !_showAfter,
                onTap: () => setState(() => _showAfter = false),
              ),
              const SizedBox(width: 8),
              PillChip(
                label: 'After',
                icon: Icons.visibility_off_outlined,
                selected: _showAfter,
                onTap: () => setState(() => _showAfter = true),
              ),
              const Spacer(),
              SoftButton(
                label: _drawing ? 'Done drawing' : 'Draw a box',
                icon: _drawing ? Icons.check_rounded : Icons.crop_square_rounded,
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _drawing = !_drawing;
                          _draft = null;
                        }),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final kind in _categories)
                  if (_ofKind(kind).isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: PillChip(
                        label: kind.label,
                        selected: _ofKind(kind).every((box) => !_off.contains(box)),
                        count: _ofKind(kind).length,
                        onTap: () => _toggleKind(kind),
                      ),
                    ),
                if (_manual.isNotEmpty)
                  PillChip(
                    label: 'Clear my boxes',
                    icon: Icons.close_rounded,
                    selected: false,
                    count: _manual.length,
                    onTap: () => _changed(_manual.clear),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _notice(p),
          const SizedBox(height: 12),
          GradientButton(
            label: covered == 0
                ? 'Nothing is covered yet'
                : 'Share protected copy ($covered covered)',
            icon: Icons.shield_rounded,
            loading: _busy,
            onPressed: covered == 0 || _busy ? null : _shareCovered,
          ),
          const SizedBox(height: 8),
          SoftButton(
            label: 'Share without covering anything',
            onPressed: _busy ? null : _shareUncovered,
          ),
          const SizedBox(height: 8),
          Text(
            'Your vault photo is not changed. The app you pick keeps its own copy.',
            textAlign: TextAlign.center,
            style: AppText.caption.copyWith(color: p.muted),
          ),
        ],
      ),
    );
  }

  Widget _body(Palette p) {
    final error = _loadError;
    if (error != null) return _failed(p, error);
    if (_image == null || _analysis == null) return _checking(p);

    final limit = MediaQuery.of(context).size.height * 0.5;
    return Column(
      children: [
        Expanded(child: _preview(p)),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: limit),
          child: SingleChildScrollView(child: _controls(p)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          showToast(
            context,
            'Please wait until KeyMaster has made the copy.',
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
              Expanded(child: _body(p)),
            ],
          ),
        ),
      ),
    );
  }
}
