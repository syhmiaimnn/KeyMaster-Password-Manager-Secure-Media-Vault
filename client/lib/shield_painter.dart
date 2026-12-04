import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'image_fit.dart';
import 'redaction_rules.dart';
import 'shield_planner.dart';

/// One box that is drawn on top of the photo in the Before view.
class ShieldOverlay {
  const ShieldOverlay({
    required this.box,
    required this.color,
    required this.active,
  });

  final ShieldBox box;
  final Color color;

  /// True when the area will be covered. A box that the user switched off is
  /// drawn as a thin outline only.
  final bool active;
}

/// Draws the photo, and on top of it either
///   * the Before view: outlines of what will be covered, or
///   * the After view: the covers themselves, exactly as they will be shared.
class ShieldPreviewPainter extends CustomPainter {
  ShieldPreviewPainter({
    required this.image,
    required this.rects,
    required this.overlays,
    required this.lines,
    required this.showAfter,
    required this.zoom,
    required this.lineColor,
    required this.draftColor,
    this.draft,
  });

  final ui.Image image;

  /// The rectangles of the covers (see [ShieldPlanner]).
  final List<PlannedRect> rects;
  final List<ShieldOverlay> overlays;

  /// Every line of text that was read, shown faintly so the user can tap one.
  final List<ShieldBox> lines;
  final bool showAfter;

  /// How far the user has zoomed in. Outlines are kept about as thick on the
  /// screen however far the photo is zoomed.
  final double zoom;
  final Color lineColor;
  final Color draftColor;

  /// The box that the user is drawing now, in photo pixels.
  final Rect? draft;

  @override
  void paint(Canvas canvas, Size size) {
    final fit = ImageFit(
      imageWidth: image.width.toDouble(),
      imageHeight: image.height.toDouble(),
      areaWidth: size.width,
      areaHeight: size.height,
    );

    canvas.save();
    canvas.translate(fit.offsetX, fit.offsetY);
    canvas.scale(fit.scale);
    canvas.drawImage(
      image,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.medium,
    );

    // One screen pixel, in photo pixels.
    final unit = 1 / (fit.scale * zoom);

    if (showAfter) {
      final fill = Paint()
        ..isAntiAlias = false
        ..style = PaintingStyle.fill;
      for (final rect in rects) {
        fill.color = Color(rect.argb);
        canvas.drawRect(
          Rect.fromLTRB(
            rect.left.toDouble(),
            rect.top.toDouble(),
            rect.right.toDouble(),
            rect.bottom.toDouble(),
          ),
          fill,
        );
      }
    } else {
      final faint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = unit
        ..color = lineColor;
      for (final line in lines) {
        canvas.drawRect(
          Rect.fromLTRB(line.left, line.top, line.right, line.bottom),
          faint,
        );
      }
      for (final overlay in overlays) {
        final box = overlay.box;
        final area = Rect.fromLTRB(box.left, box.top, box.right, box.bottom);
        if (overlay.active) {
          canvas.drawRect(
            area,
            Paint()
              ..style = PaintingStyle.fill
              ..color = overlay.color.withAlpha(70),
          );
          canvas.drawRect(
            area,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.5 * unit
              ..color = overlay.color,
          );
        } else {
          canvas.drawRect(
            area,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5 * unit
              ..color = overlay.color.withAlpha(120),
          );
        }
      }
    }

    final drawing = draft;
    if (drawing != null) {
      canvas.drawRect(
        drawing,
        Paint()
          ..style = PaintingStyle.fill
          ..color = draftColor.withAlpha(60),
      );
      canvas.drawRect(
        drawing,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2 * unit
          ..color = draftColor,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(ShieldPreviewPainter old) {
    return old.image != image ||
        !identical(old.rects, rects) ||
        !identical(old.overlays, overlays) ||
        !identical(old.lines, lines) ||
        old.showAfter != showAfter ||
        old.zoom != zoom ||
        old.draft != draft;
  }
}
