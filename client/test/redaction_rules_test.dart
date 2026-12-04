import 'package:client/redaction_rules.dart';
import 'package:flutter_test/flutter_test.dart';

// Made-up data only: the public test numbers of the card companies, the
// sample passport lines of the ICAO 9303 standard, and invented MyKad
// numbers, plates and addresses. The same table is run against a Python
// copy of the rules, so both copies agree.

// Every word is 90 wide and 30 high. Word p of line r starts at
// x = p * 100 and y = r * 40.
List<TextRow> rowsFrom(List<String> lines) {
  final rows = <TextRow>[];
  for (var r = 0; r < lines.length; r++) {
    final words = lines[r].split(' ');
    final pieces = <TextPiece>[];
    for (var p = 0; p < words.length; p++) {
      pieces.add(
        TextPiece(words[p], p * 100.0, r * 40.0, p * 100.0 + 90, r * 40.0 + 30),
      );
    }
    rows.add(TextRow(pieces));
  }
  return rows;
}

List<String> describe(List<ShieldBox> boxes) {
  return <String>[
    for (final box in boxes)
      '${box.kind.name}:${box.row}:${box.firstPiece}:${box.lastPiece}',
  ];
}

void expectRect(ShieldBox box, double left, double top, double right, double bottom) {
  expect(box.left, closeTo(left, 1e-9));
  expect(box.top, closeTo(top, 1e-9));
  expect(box.right, closeTo(right, 1e-9));
  expect(box.bottom, closeTo(bottom, 1e-9));
}

void main() {
  group('what is covered in the text of a photo', () {
    test('MyKad with hyphens after words', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['NO. KP 900101-14-5678']))),
        <String>['idNumber:0:2:2'],
      );
    });
    test('MyKad written as three words', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['900101 14 5678']))),
        <String>['idNumber:0:0:2'],
      );
    });
    test('MyKad as one block of 12 digits', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['900101145678']))),
        <String>['idNumber:0:0:0'],
      );
    });
    test('hyphen layout with a wrong month is still covered', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['901301-14-5678']))),
        <String>['idNumber:0:0:0'],
      );
    });
    test('spaces with a wrong month are not covered', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['901301 14 5678']))),
        <String>[],
      );
    });
    test('MyKad split over two lines', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['900101', '14-5678']))),
        <String>['idNumber:0:0:0', 'idNumber:1:0:0'],
      );
    });
    test('a phone number is not a MyKad', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['Call 012-3456789 now']))),
        <String>[],
      );
    });
    test('card in four words', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['4111 1111 1111 1111']))),
        <String>['idNumber:0:0:3'],
      );
    });
    test('card after a bank name', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['VISA', '4111 1111 1111 1111']))),
        <String>['idNumber:1:0:3'],
      );
    });
    test('card as one word', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['4111111111111111']))),
        <String>['idNumber:0:0:0'],
      );
    });
    test('card with hyphens', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['5555-5555-5555-4444']))),
        <String>['idNumber:0:0:0'],
      );
    });
    test('Amex number', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['378282246310005']))),
        <String>['idNumber:0:0:0'],
      );
    });
    test('card on four lines', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['4111', '1111', '1111', '1111']))),
        <String>['idNumber:0:0:0', 'idNumber:1:0:0', 'idNumber:2:0:0', 'idNumber:3:0:0'],
      );
    });
    test('one digit misread is still covered', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['4111 1111 1111 1112']))),
        <String>['idNumber:0:0:3'],
      );
    });
    test('four groups that do not start like a card', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['9876 5432 1098 7654']))),
        <String>[],
      );
    });
    test('22 digits are not a card', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['Order 1234567890123456789012']))),
        <String>[],
      );
    });
    test('card-like but part of a longer number', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['4111 1111 1111 1112 3333']))),
        <String>[],
      );
    });
    test('card inside other words', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['Ref 4111111111111111 end']))),
        <String>['idNumber:0:1:1'],
      );
    });
    test('card and MyKad next to each other', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['4111 1111 1111 1111 900101-14-5678']))),
        <String>['idNumber:0:0:4'],
      );
    });
    test('passport line 1', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<']))),
        <String>['idNumber:0:0:0'],
      );
    });
    test('both passport lines', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<', 'L898902C36UTO7408122F1204159ZE184226B<<<<<10']))),
        <String>['idNumber:0:0:0', 'idNumber:1:0:0'],
      );
    });
    test('passport line after a heading', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['PASSPORT NO', 'P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<']))),
        <String>['idNumber:1:0:0'],
      );
    });
    test('passport line read as two words', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['P<UTOERIKSSON<<ANNA<MARIA <<<<<<<<<<<<<<<<<<<']))),
        <String>['idNumber:0:0:1'],
      );
    });
    test('44 plain characters are not a passport line', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFGH']))),
        <String>[],
      );
    });
    test('plate in two words', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['WXY 1234']))),
        <String>['plate:0:0:1'],
      );
    });
    test('plate with a letter at the end', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['W 1234 A']))),
        <String>['plate:0:0:2'],
      );
    });
    test('plate as one word', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['ABC1234']))),
        <String>['plate:0:0:0'],
      );
    });
    test('plate with a long letter group at the end of a line', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['Total', 'WXY 1234']))),
        <String>['plate:1:0:1'],
      );
    });
    test('plate with three words', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['SBA 1234 Z']))),
        <String>['plate:0:0:2'],
      );
    });
    test('a price is not a plate', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['RM 100']))),
        <String>[],
      );
    });
    test('a price without a space is not a plate', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['RM1234']))),
        <String>[],
      );
    });
    test('too short for a plate', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['A 1']))),
        <String>[],
      );
    });
    test('five digits are not a plate', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['ABC 12345']))),
        <String>[],
      );
    });
    test('a plate followed by a word is not only a plate', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['WXY 1234 now']))),
        <String>[],
      );
    });
    test('a plate inside a sentence', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['Parked at WXY 1234 near the gate']))),
        <String>[],
      );
    });
    test('a phone label is not a plate', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['TEL 1234']))),
        <String>[],
      );
    });
    test('street line', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['No. 12, Jalan Bunga Raya']))),
        <String>['address:0:0:4'],
      );
    });
    test('housing area', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['Taman Melati']))),
        <String>['address:0:0:1'],
      );
    });
    test('postcode and city', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['47000 Sungai Buloh']))),
        <String>['address:0:0:2'],
      );
    });
    test('state alone', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['Selangor']))),
        <String>['address:0:0:0'],
      );
    });
    test('state with its long name', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['Selangor Darul Ehsan']))),
        <String>['address:0:0:2'],
      );
    });
    test('village at the start of a line', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['Kg. Baru']))),
        <String>['address:0:0:1'],
      );
    });
    test('kilograms are not a village', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['5 KG BERAS']))),
        <String>[],
      );
    });
    test('section, city and state', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['Seksyen 7, Shah Alam, Selangor']))),
        <String>['address:0:0:4'],
      );
    });
    test('city and state with a comma', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['Shah Alam, Selangor']))),
        <String>['address:0:0:2'],
      );
    });
    test('English street', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['123 Main Street']))),
        <String>['address:0:0:2'],
      );
    });
    test('five digits and a lower case word', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['12345 apples']))),
        <String>[],
      );
    });
    test('ordinary words', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['Hello world']))),
        <String>[],
      );
    });
    test('the word road without a number', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['Meeting at the road']))),
        <String>[],
      );
    });
    test('an ID number wins over an address in the same line', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['No. 12 Jalan Bunga 900101-14-5678']))),
        <String>['idNumber:0:4:4'],
      );
    });
    test('a small form', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['Name Ali', 'NO KP 900101-14-5678', 'No. 12, Jalan Bunga', '47000 Sungai Buloh', 'WXY 1234']))),
        <String>['idNumber:1:2:2', 'address:2:0:3', 'address:3:0:2', 'plate:4:0:1'],
      );
    });
    test('no text at all', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>[]))),
        <String>[],
      );
    });
    test('a line with nothing in it', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['']))),
        <String>[],
      );
    });
    test('twelve digits that are not a date', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['123456789012']))),
        <String>[],
      );
    });
    test('MyKad as two blocks of six digits', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['900101 145678']))),
        <String>['idNumber:0:0:1'],
      );
    });
    test('six, two and five digits are not a MyKad', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['900101 14 56789']))),
        <String>[],
      );
    });
    test('a longer number is not a card', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['9999 4111 1111 1111 1112']))),
        <String>[],
      );
    });
    test('a long gap between groups is not a number', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['4111 - - 1111 1111 1111']))),
        <String>[],
      );
    });
    test('a hyphen layout with five digits at the end', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['900101-14-56789']))),
        <String>[],
      );
    });
    test('four groups that are not four digits each', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['4111 1111 111 11112']))),
        <String>[],
      );
    });
    test('two numbers on neighbouring lines stay separate', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['4111111111111111', 'Ref 900101145678']))),
        <String>['idNumber:0:0:0', 'idNumber:1:1:1'],
      );
    });
    test('passport line without filler characters', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['L898902C36UTO7408122F1204159ZE184226B1234508']))),
        <String>['idNumber:0:0:0'],
      );
    });
    test('boxes come in the order of the lines', () {
      expect(
        describe(RedactionRules.findText(rowsFrom(<String>['WXY 1234', 'NO KP 900101-14-5678']))),
        <String>['plate:0:0:1', 'idNumber:1:2:2'],
      );
    });
  });

  group('where the boxes are', () {
    test('rectangle case 1', () {
      final boxes = RedactionRules.findText(rowsFrom(<String>['4111 1111 1111 1111']));
      expect(boxes.length, 1);
      expectRect(boxes[0], 0.0, 0.0, 390.0, 30.0);
    });
    test('rectangle case 2', () {
      final boxes = RedactionRules.findText(rowsFrom(<String>['Ref 4111111111111111 end']));
      expect(boxes.length, 1);
      expectRect(boxes[0], 100.0, 0.0, 190.0, 30.0);
    });
    test('rectangle case 3', () {
      final boxes = RedactionRules.findText(rowsFrom(<String>['Total', 'WXY 1234']));
      expect(boxes.length, 1);
      expectRect(boxes[0], 0.0, 40.0, 190.0, 70.0);
    });
    test('rectangle case 4', () {
      final boxes = RedactionRules.findText(rowsFrom(<String>['P<UTOERIKSSON<<ANNA<MARIA <<<<<<<<<<<<<<<<<<<']));
      expect(boxes.length, 1);
      expectRect(boxes[0], 0.0, 0.0, 190.0, 30.0);
    });
  });

  group('box maths', () {
    test('grow by a share of the size, case 1', () {
      const box = ShieldBox(kind: ShieldKind.face, left: 100.0, top: 100.0, right: 200.0, bottom: 160.0);
      final grown = box.expandedBy(0.1, 0.2, 1000.0, 800.0);
      expectRect(grown, 90.0, 88.0, 210.0, 172.0);
      expect(grown.kind, ShieldKind.face);
    });
    test('grow by a share of the size, case 2', () {
      const box = ShieldBox(kind: ShieldKind.face, left: 5.0, top: 5.0, right: 50.0, bottom: 50.0);
      final grown = box.expandedBy(0.5, 0.5, 60.0, 60.0);
      expectRect(grown, 0.0, 0.0, 60.0, 60.0);
      expect(grown.kind, ShieldKind.face);
    });
    test('grow by pixels, case 1', () {
      const box = ShieldBox(kind: ShieldKind.idNumber, left: 5.0, top: 5.0, right: 50.0, bottom: 50.0);
      final grown = box.paddedBy(10.0, 100.0, 100.0);
      expectRect(grown, 0.0, 0.0, 60.0, 60.0);
    });
    test('grow by pixels, case 2', () {
      const box = ShieldBox(kind: ShieldKind.idNumber, left: 40.0, top: 40.0, right: 60.0, bottom: 60.0);
      final grown = box.paddedBy(5.0, 100.0, 100.0);
      expectRect(grown, 35.0, 35.0, 65.0, 65.0);
    });
    test('a point inside or outside, case 1', () {
      const box = ShieldBox(kind: ShieldKind.manual, left: 10.0, top: 10.0, right: 20.0, bottom: 20.0);
      expect(box.contains(15.0, 15.0), isTrue);
    });
    test('a point inside or outside, case 2', () {
      const box = ShieldBox(kind: ShieldKind.manual, left: 10.0, top: 10.0, right: 20.0, bottom: 20.0);
      expect(box.contains(25.0, 15.0), isFalse);
    });
    test('a point inside or outside, case 3', () {
      const box = ShieldBox(kind: ShieldKind.manual, left: 10.0, top: 10.0, right: 20.0, bottom: 20.0);
      expect(box.contains(10.0, 10.0), isTrue);
    });
    test('a point inside or outside, case 4', () {
      const box = ShieldBox(kind: ShieldKind.manual, left: 10.0, top: 10.0, right: 20.0, bottom: 20.0);
      expect(box.contains(20.0, 20.0), isTrue);
    });
    test('a point inside or outside, case 5', () {
      const box = ShieldBox(kind: ShieldKind.manual, left: 10.0, top: 10.0, right: 20.0, bottom: 20.0);
      expect(box.contains(9.9, 15.0), isFalse);
    });
    test('width, height and area', () {
      const box = ShieldBox(kind: ShieldKind.plate, left: 10, top: 20, right: 40, bottom: 30);
      expect(box.width, 30);
      expect(box.height, 10);
      expect(box.area, 300);
    });

    test('kinds have names for the user', () {
      expect(ShieldKind.face.label, 'Faces');
      expect(ShieldKind.idNumber.label, 'ID and card numbers');
      expect(ShieldKind.plate.label, 'Number plates');
      expect(ShieldKind.address.label, 'Addresses');
    });
  });
}
