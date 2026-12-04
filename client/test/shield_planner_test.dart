import 'dart:typed_data';

import 'package:client/redaction_rules.dart';
import 'package:client/shield_planner.dart';
import 'package:flutter_test/flutter_test.dart';

// Small made-up pictures. gradient: red = x * 10, green = y * 20, blue = 100.
// flat: one colour (200, 100, 50). dark: one colour (7, 7, 7).
Uint8List picture(String name, int width, int height) {
  final data = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final i = (y * width + x) * 4;
      if (name == 'gradient') {
        data[i] = x * 10;
        data[i + 1] = y * 20;
        data[i + 2] = 100;
      } else if (name == 'flat') {
        data[i] = 200;
        data[i + 1] = 100;
        data[i + 2] = 50;
      } else {
        data[i] = 7;
        data[i + 1] = 7;
        data[i + 2] = 7;
      }
      data[i + 3] = 255;
    }
  }
  return data;
}

List<String> describe(List<PlannedRect> rects) {
  return <String>[
    for (final r in rects)
      '${r.left},${r.top},${r.right},${r.bottom},${r.argb.toRadixString(16)}',
  ];
}

void expectRect(ShieldBox box, List<double> want) {
  expect(box.left, closeTo(want[0], 1e-9));
  expect(box.top, closeTo(want[1], 1e-9));
  expect(box.right, closeTo(want[2], 1e-9));
  expect(box.bottom, closeTo(want[3], 1e-9));
}

ShieldBox boxOf(String kind, double l, double t, double r, double b) {
  final shield = ShieldKind.values.firstWhere((k) => k.name == kind);
  return ShieldBox(kind: shield, left: l, top: t, right: r, bottom: b);
}

void main() {
  group('mosaic block size', () {
    test('face 100x100', () {
      expect(ShieldPlanner.blockSizeFor(100, 100), 20);
    });
    test('face 30x200', () {
      expect(ShieldPlanner.blockSizeFor(30, 200), 8);
    });
    test('face 200x100', () {
      expect(ShieldPlanner.blockSizeFor(200, 100), 20);
    });
    test('face 45x45', () {
      expect(ShieldPlanner.blockSizeFor(45, 45), 9);
    });
    test('face 8x8', () {
      expect(ShieldPlanner.blockSizeFor(8, 8), 8);
    });
  });

  group('the area that is really covered', () {
    test('face box, case 1', () {
      final grown = ShieldPlanner.grownFor(boxOf('face', 100.0, 100.0, 200.0, 200.0), 1000.0, 800.0);
      expectRect(grown, <double>[85.0, 80.0, 215.0, 220.0]);
    });
    test('idNumber box, case 2', () {
      final grown = ShieldPlanner.grownFor(boxOf('idNumber', 100.0, 100.0, 200.0, 130.0), 1000.0, 800.0);
      expectRect(grown, <double>[96.4, 96.4, 203.6, 133.6]);
    });
    test('plate box, case 3', () {
      final grown = ShieldPlanner.grownFor(boxOf('plate', 100.0, 100.0, 200.0, 160.0), 1000.0, 800.0);
      expectRect(grown, <double>[92.8, 92.8, 207.2, 167.2]);
    });
    test('manual box, case 4', () {
      final grown = ShieldPlanner.grownFor(boxOf('manual', 100.0, 100.0, 200.0, 130.0), 1000.0, 800.0);
      expectRect(grown, <double>[100.0, 100.0, 200.0, 130.0]);
    });
    test('address box, case 5', () {
      final grown = ShieldPlanner.grownFor(boxOf('address', 0.0, 0.0, 10.0, 10.0), 100.0, 100.0);
      expectRect(grown, <double>[0.0, 0.0, 13.0, 13.0]);
    });
  });

  group('mosaic blocks', () {
    test('gradient picture 6x4, case 1', () {
      final planner = ShieldPlanner(picture('gradient', 6, 4), 6, 4);
      expect(
        describe(planner.pixelate(0, 0, 6, 4, 4)),
        <String>['0,0,4,4,ff0f1e64', '4,0,6,4,ff2d1e64'],
      );
    });
    test('flat picture 20x20, case 2', () {
      final planner = ShieldPlanner(picture('flat', 20, 20), 20, 20);
      expect(
        describe(planner.pixelate(0, 0, 20, 20, 8)),
        <String>['0,0,8,8,ffc86432', '8,0,16,8,ffc86432', '16,0,20,8,ffc86432', '0,8,8,16,ffc86432', '8,8,16,16,ffc86432', '16,8,20,16,ffc86432', '0,16,8,20,ffc86432', '8,16,16,20,ffc86432', '16,16,20,20,ffc86432'],
      );
    });
    test('gradient picture 6x4, case 3', () {
      final planner = ShieldPlanner(picture('gradient', 6, 4), 6, 4);
      expect(
        describe(planner.pixelate(1, 1, 5, 3, 3)),
        <String>['1,1,4,3,ff141e64', '4,1,5,3,ff281e64'],
      );
    });
  });

  group('the rectangles that cover a box', () {
    test('face box on a flat picture, case 1', () {
      final planner = ShieldPlanner(picture('flat', 20, 20), 20, 20);
      expect(
        describe(planner.rectsFor(boxOf('face', 4.0, 4.0, 16.0, 16.0))),
        <String>['2,1,10,9,ffc86432', '10,1,18,9,ffc86432', '2,9,10,17,ffc86432', '10,9,18,17,ffc86432', '2,17,10,19,ffc86432', '10,17,18,19,ffc86432'],
      );
    });
    test('idNumber box on a dark picture, case 2', () {
      final planner = ShieldPlanner(picture('dark', 100, 100), 100, 100);
      expect(
        describe(planner.rectsFor(boxOf('idNumber', 10.0, 10.0, 60.0, 30.0))),
        <String>['7,7,63,33,ff111114'],
      );
    });
    test('plate box on a dark picture, case 3', () {
      final planner = ShieldPlanner(picture('dark', 100, 100), 100, 100);
      expect(
        describe(planner.rectsFor(boxOf('plate', 0.0, 0.0, 10.0, 10.0))),
        <String>['0,0,13,13,ff111114'],
      );
    });
    test('manual box on a dark picture, case 4', () {
      final planner = ShieldPlanner(picture('dark', 100, 100), 100, 100);
      expect(
        describe(planner.rectsFor(boxOf('manual', 20.0, 20.0, 50.0, 40.0))),
        <String>['20,20,50,40,ff111114'],
      );
    });
    test('manual box on a dark picture, case 5', () {
      final planner = ShieldPlanner(picture('dark', 100, 100), 100, 100);
      expect(
        describe(planner.rectsFor(boxOf('manual', 150.0, 150.0, 170.0, 170.0))),
        <String>[],
      );
    });

    test('several boxes give their rectangles in order', () {
      final planner = ShieldPlanner(picture('dark', 100, 100), 100, 100);
      final rects = planner.rectsForAll(<ShieldBox>[
        boxOf('manual', 20, 20, 50, 40),
        boxOf('manual', 60, 60, 90, 80),
      ]);
      expect(describe(rects), <String>['20,20,50,40,ff111114', '60,60,90,80,ff111114']);
    });

    test('the same box gives the same answer twice', () {
      final planner = ShieldPlanner(picture('flat', 20, 20), 20, 20);
      final box = boxOf('face', 4, 4, 16, 16);
      expect(identical(planner.rectsFor(box), planner.rectsFor(box)), isTrue);
    });
  });
}
