/// Where a photo sits when it is drawn to fit an area of the screen.
///
/// There is no Flutter code in this file, so it can be tested without a
/// phone. The photo is scaled down (or up) as one piece, keeps its shape, and
/// is centred. The screen needs this in both directions: to draw a box that is
/// in photo pixels, and to turn a touch on the screen into a place in the photo.
library;

import 'dart:math' as math;

class ImageFit {
  ImageFit({
    required this.imageWidth,
    required this.imageHeight,
    required this.areaWidth,
    required this.areaHeight,
  }) {
    final usable = imageWidth > 0 && imageHeight > 0 && areaWidth > 0 && areaHeight > 0;
    scale = usable
        ? math.min(areaWidth / imageWidth, areaHeight / imageHeight)
        : 1.0;
    drawnWidth = imageWidth * scale;
    drawnHeight = imageHeight * scale;
    offsetX = (areaWidth - drawnWidth) / 2;
    offsetY = (areaHeight - drawnHeight) / 2;
  }

  final double imageWidth;
  final double imageHeight;
  final double areaWidth;
  final double areaHeight;

  /// Screen pixels for one pixel of the photo.
  late final double scale;

  /// The size of the photo on the screen.
  late final double drawnWidth;
  late final double drawnHeight;

  /// Where the top left corner of the photo is on the screen.
  late final double offsetX;
  late final double offsetY;

  /// A place on the screen, as a place in the photo.
  double toImageX(double screenX) => (screenX - offsetX) / scale;
  double toImageY(double screenY) => (screenY - offsetY) / scale;

  /// A place in the photo, as a place on the screen.
  double toScreenX(double imageX) => imageX * scale + offsetX;
  double toScreenY(double imageY) => imageY * scale + offsetY;

  /// True when the screen position is on the photo (not in the empty margin).
  bool covers(double screenX, double screenY) {
    return screenX >= offsetX &&
        screenX <= offsetX + drawnWidth &&
        screenY >= offsetY &&
        screenY <= offsetY + drawnHeight;
  }
}
