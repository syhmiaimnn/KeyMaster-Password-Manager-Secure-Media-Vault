import 'package:client/image_fit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('a wide photo in a square area', () {
    // 2000 x 1000 in 400 x 400: scale 0.2, drawn 400 x 200, margin 100 above
    // and below.
    final fit = ImageFit(
      imageWidth: 2000,
      imageHeight: 1000,
      areaWidth: 400,
      areaHeight: 400,
    );

    test('scale and position', () {
      expect(fit.scale, closeTo(0.2, 1e-9));
      expect(fit.drawnWidth, closeTo(400, 1e-9));
      expect(fit.drawnHeight, closeTo(200, 1e-9));
      expect(fit.offsetX, closeTo(0, 1e-9));
      expect(fit.offsetY, closeTo(100, 1e-9));
    });

    test('screen to photo', () {
      expect(fit.toImageX(200), closeTo(1000, 1e-9));
      expect(fit.toImageY(200), closeTo(500, 1e-9));
      expect(fit.toImageY(100), closeTo(0, 1e-9));
    });

    test('photo to screen', () {
      expect(fit.toScreenX(1000), closeTo(200, 1e-9));
      expect(fit.toScreenY(500), closeTo(200, 1e-9));
    });

    test('the margin is not the photo', () {
      expect(fit.covers(10, 50), isFalse);
      expect(fit.covers(10, 150), isTrue);
      expect(fit.covers(10, 320), isFalse);
    });
  });

  group('a tall photo in a square area', () {
    // 1000 x 2000 in 500 x 500: scale 0.25, drawn 250 x 500, margin 125 left
    // and right.
    final fit = ImageFit(
      imageWidth: 1000,
      imageHeight: 2000,
      areaWidth: 500,
      areaHeight: 500,
    );

    test('scale and position', () {
      expect(fit.scale, closeTo(0.25, 1e-9));
      expect(fit.offsetX, closeTo(125, 1e-9));
      expect(fit.offsetY, closeTo(0, 1e-9));
    });

    test('screen to photo', () {
      expect(fit.toImageX(125), closeTo(0, 1e-9));
      expect(fit.toImageX(375), closeTo(1000, 1e-9));
      expect(fit.toImageY(250), closeTo(1000, 1e-9));
    });

    test('going there and back gives the same place', () {
      expect(fit.toImageX(fit.toScreenX(321)), closeTo(321, 1e-9));
      expect(fit.toImageY(fit.toScreenY(654)), closeTo(654, 1e-9));
    });
  });

  test('an empty area does not divide by zero', () {
    final fit = ImageFit(
      imageWidth: 100,
      imageHeight: 100,
      areaWidth: 0,
      areaHeight: 0,
    );
    expect(fit.scale, 1.0);
    expect(fit.toImageX(5).isFinite, isTrue);
  });
}
