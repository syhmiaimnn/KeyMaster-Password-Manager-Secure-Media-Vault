/// Works out exactly which rectangles to paint over a photo.
///
/// There is no Flutter code in this file, so it can be tested without a phone.
/// It gets the pixels of the photo (RGBA, four bytes per pixel) and the boxes
/// to cover, and answers with a list of coloured rectangles:
///   * a face becomes a heavy mosaic: big blocks, each one the average colour
///     of the pixels under it, so no detail is left to recover, and
///   * text (a number, a plate, an address) and boxes drawn by the user become
///     one solid dark bar.
///
/// The preview and the shared copy both paint this same list, so what the user
/// checks on the screen is what is shared.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'redaction_rules.dart';

/// One filled rectangle, in pixels. [right] and [bottom] are not included.
class PlannedRect {
  const PlannedRect(this.left, this.top, this.right, this.bottom, this.argb);

  final int left;
  final int top;
  final int right;
  final int bottom;

  /// The colour as 0xAARRGGBB.
  final int argb;
}

class ShieldPlanner {
  ShieldPlanner(this.rgba, this.width, this.height);

  /// The pixels of the photo, row by row, four bytes (R, G, B, A) each.
  final Uint8List rgba;
  final int width;
  final int height;

  /// The colour of the bars over text.
  static const int barColor = 0xFF111114;

  // Boxes are immutable and compared by identity, so this is safe.
  final Map<ShieldBox, List<PlannedRect>> _cache = <ShieldBox, List<PlannedRect>>{};

  /// The rectangles that cover [box].
  List<PlannedRect> rectsFor(ShieldBox box) {
    return _cache.putIfAbsent(box, () => _plan(box));
  }

  /// The rectangles that cover all of [boxes], in order.
  List<PlannedRect> rectsForAll(Iterable<ShieldBox> boxes) {
    return <PlannedRect>[for (final box in boxes) ...rectsFor(box)];
  }

  /// The box that is really covered: a face is covered a little wider than
  /// the detector drew it (hair and chin), text gets a small margin so no
  /// edge of a digit is left, and a box that the user drew is used as drawn.
  static ShieldBox grownFor(ShieldBox box, double imageWidth, double imageHeight) {
    switch (box.kind) {
      case ShieldKind.face:
        return box.expandedBy(0.15, 0.2, imageWidth, imageHeight);
      case ShieldKind.manual:
        return box;
      case ShieldKind.idNumber:
      case ShieldKind.plate:
      case ShieldKind.address:
        final margin = math.max(3.0, box.height * 0.12);
        return box.paddedBy(margin, imageWidth, imageHeight);
    }
  }

  /// The size of one mosaic block for a face of the given size in pixels: a
  /// fifth of the smaller side, and never less than 8 pixels.
  static int blockSizeFor(int boxWidth, int boxHeight) {
    return math.max(8, math.min(boxWidth, boxHeight) ~/ 5);
  }

  /// The mosaic for the area (left, top) to (right, bottom): blocks of
  /// [block] pixels, each painted with the average colour under it.
  List<PlannedRect> pixelate(int left, int top, int right, int bottom, int block) {
    final out = <PlannedRect>[];
    for (var y = top; y < bottom; y += block) {
      final y2 = math.min(y + block, bottom);
      for (var x = left; x < right; x += block) {
        final x2 = math.min(x + block, right);
        out.add(PlannedRect(x, y, x2, y2, _average(x, y, x2, y2)));
      }
    }
    return out;
  }

  List<PlannedRect> _plan(ShieldBox box) {
    final grown = grownFor(box, width.toDouble(), height.toDouble());
    final left = math.max(0, grown.left.floor());
    final top = math.max(0, grown.top.floor());
    final right = math.min(width, grown.right.ceil());
    final bottom = math.min(height, grown.bottom.ceil());
    if (right <= left || bottom <= top) return const <PlannedRect>[];

    if (box.kind == ShieldKind.face) {
      final block = blockSizeFor(right - left, bottom - top);
      return pixelate(left, top, right, bottom, block);
    }
    return <PlannedRect>[PlannedRect(left, top, right, bottom, barColor)];
  }

  int _average(int x1, int y1, int x2, int y2) {
    var red = 0;
    var green = 0;
    var blue = 0;
    var count = 0;
    for (var y = y1; y < y2; y++) {
      var i = (y * width + x1) * 4;
      for (var x = x1; x < x2; x++) {
        red += rgba[i];
        green += rgba[i + 1];
        blue += rgba[i + 2];
        i += 4;
        count++;
      }
    }
    if (count == 0) return barColor;
    return 0xFF000000 |
        ((red ~/ count) << 16) |
        ((green ~/ count) << 8) |
        (blue ~/ count);
  }
}
