/// Rules that decide which parts of a photo to cover before it is shared.
///
/// There is no Flutter code in this file, so the rules are easy to test. The
/// text reader (ML Kit) gives words with their place in the picture; these
/// rules look at the words and say which ones are an ID number, a card number,
/// a passport line, a number plate or an address.
///
/// These are heuristics, not proof. A rule can miss something (a strange
/// layout, a misread digit) and can cover something harmless. That is why the
/// screen always shows the result and lets the user add or remove boxes.
///
/// Privacy: the findings hold only WHERE something is (row and word numbers
/// and a rectangle), never the text itself.
library;

import 'dart:math' as math;

import 'sensitive_rules.dart';

/// What a covered area was found as.
enum ShieldKind {
  face('Faces'),
  idNumber('ID and card numbers'),
  plate('Number plates'),
  address('Addresses'),
  manual('Added by you');

  const ShieldKind(this.label);

  /// A short name for the user.
  final String label;
}

/// One word (or number) from the text reader, with its place in the picture in
/// pixels.
class TextPiece {
  const TextPiece(this.text, this.left, this.top, this.right, this.bottom);

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
}

/// One line of text as the reader saw it: its words from left to right.
class TextRow {
  const TextRow(this.pieces);

  final List<TextPiece> pieces;

  /// The words of the line, with a space between them.
  String get text => pieces.map((piece) => piece.text).join(' ');
}

/// A rectangle in the picture (pixels) with what it was found as.
class ShieldBox {
  const ShieldBox({
    required this.kind,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    this.row = -1,
    this.firstPiece = -1,
    this.lastPiece = -1,
  });

  final ShieldKind kind;
  final double left;
  final double top;
  final double right;
  final double bottom;

  /// For text: the line and the first and last word that the box covers.
  /// -1 for faces and for boxes the user added.
  final int row;
  final int firstPiece;
  final int lastPiece;

  double get width => right - left;
  double get height => bottom - top;
  double get area => width * height;

  /// True when the point (x, y) is inside the box.
  bool contains(double x, double y) {
    return x >= left && x <= right && y >= top && y <= bottom;
  }

  /// The box grown by a share of its own size on each side (for example 0.2 is
  /// a fifth of the width left and right), kept inside the picture.
  ShieldBox expandedBy(
    double shareX,
    double shareY,
    double imageWidth,
    double imageHeight,
  ) {
    final dx = width * shareX;
    final dy = height * shareY;
    return _resized(
      left - dx,
      top - dy,
      right + dx,
      bottom + dy,
      imageWidth,
      imageHeight,
    );
  }

  /// The box grown by [pixels] on each side, kept inside the picture.
  ShieldBox paddedBy(double pixels, double imageWidth, double imageHeight) {
    return _resized(
      left - pixels,
      top - pixels,
      right + pixels,
      bottom + pixels,
      imageWidth,
      imageHeight,
    );
  }

  ShieldBox _resized(
    double newLeft,
    double newTop,
    double newRight,
    double newBottom,
    double imageWidth,
    double imageHeight,
  ) {
    return ShieldBox(
      kind: kind,
      left: math.max(0, newLeft),
      top: math.max(0, newTop),
      right: math.min(imageWidth, newRight),
      bottom: math.min(imageHeight, newBottom),
      row: row,
      firstPiece: firstPiece,
      lastPiece: lastPiece,
    );
  }
}

class RedactionRules {
  RedactionRules._();

  /// Looks at the text of a photo and returns the boxes to cover: ID and card
  /// numbers, passport lines, number plates and addresses. The boxes are in
  /// the order of the lines.
  static List<ShieldBox> findText(List<TextRow> rows) {
    final map = _TextMap(rows);

    // 1. Passport lines: the whole line is covered.
    final passportRows = <int>{};
    for (var r = 0; r < rows.length; r++) {
      if (rows[r].pieces.isNotEmpty && _isPassportRow(rows[r].text)) {
        passportRows.add(r);
      }
    }

    // 2. MyKad and card numbers: only the words of the number.
    final ranges = <_Range>[
      ..._myKadRanges(map.full),
      ..._cardRanges(map.full),
    ];
    final numberBoxes = _boxesForRanges(rows, map, ranges);

    final boxes = <ShieldBox>[...numberBoxes];
    final idRows = <int>{...passportRows, for (final box in numberBoxes) box.row};
    for (final r in passportRows) {
      boxes.add(_wholeRow(rows, r, ShieldKind.idNumber));
    }

    // 3. Plates and addresses: the whole line, unless it is already covered.
    for (var r = 0; r < rows.length; r++) {
      if (rows[r].pieces.isEmpty || idRows.contains(r)) continue;
      final text = rows[r].text;
      if (_isPlateRow(text, rows[r].pieces.length)) {
        boxes.add(_wholeRow(rows, r, ShieldKind.plate));
      } else if (_isAddressRow(text)) {
        boxes.add(_wholeRow(rows, r, ShieldKind.address));
      }
    }

    boxes.sort((a, b) {
      final byRow = a.row.compareTo(b.row);
      return byRow != 0 ? byRow : a.firstPiece.compareTo(b.firstPiece);
    });
    return boxes;
  }

  // ---------------------------------------------------------------
  // Digit runs
  // ---------------------------------------------------------------

  static final RegExp _digitRun = RegExp(r'\d+');

  // Between the groups of a number: a space, a hyphen or a line break.
  static final RegExp _gap = RegExp(r'^[\s-]{1,3}$');

  static List<RegExpMatch> _runs(String text) {
    return _digitRun.allMatches(text).toList();
  }

  static bool _joined(String text, RegExpMatch left, RegExpMatch right) {
    return _gap.hasMatch(text.substring(left.end, right.start));
  }

  // ---------------------------------------------------------------
  // MyKad
  // ---------------------------------------------------------------

  static List<_Range> _myKadRanges(String text) {
    final runs = _runs(text);
    final found = <_Range>[];
    for (var i = 0; i < runs.length; i++) {
      final a = runs[i].group(0)!;

      // One block of 12 digits.
      if (a.length == 12 && _myKadFits(a)) {
        found.add(_Range(runs[i].start, runs[i].end));
        continue;
      }
      if (a.length != 6 || i + 1 >= runs.length) continue;
      if (!_joined(text, runs[i], runs[i + 1])) continue;
      final b = runs[i + 1].group(0)!;

      // 900101 145678
      if (b.length == 6 && _myKadFits(a + b)) {
        found.add(_Range(runs[i].start, runs[i + 1].end));
        continue;
      }
      if (b.length != 2 || i + 2 >= runs.length) continue;
      if (!_joined(text, runs[i + 1], runs[i + 2])) continue;
      final c = runs[i + 2].group(0)!;
      if (c.length != 4) continue;

      // 900101-14-5678 with a real date, or written exactly like a MyKad with
      // hyphens (a misread digit would otherwise hide it).
      final hyphens = text.substring(runs[i].end, runs[i + 1].start) == '-' &&
          text.substring(runs[i + 1].end, runs[i + 2].start) == '-';
      if (hyphens || _myKadFits(a + b + c)) {
        found.add(_Range(runs[i].start, runs[i + 2].end));
      }
    }
    return found;
  }

  static bool _myKadFits(String digits) {
    if (digits.length != 12) return false;
    final yy = int.parse(digits.substring(0, 2));
    final mm = int.parse(digits.substring(2, 4));
    final dd = int.parse(digits.substring(4, 6));
    final pb = int.parse(digits.substring(6, 8));
    return SensitiveRules.isValidBirthDate(yy, mm, dd) &&
        SensitiveRules.isValidBirthPlace(pb);
  }

  // ---------------------------------------------------------------
  // Bank cards
  // ---------------------------------------------------------------

  /// A real card number (passes the Luhn check), or four groups of four digits
  /// that start like a card but fail the check (a misread digit).
  static List<_Range> _cardRanges(String text) {
    final runs = _runs(text);
    final found = <_Range>[];

    for (var i = 0; i < runs.length; i++) {
      var digits = '';
      for (var j = i; j < runs.length; j++) {
        if (j > i && !_joined(text, runs[j - 1], runs[j])) break;
        digits += runs[j].group(0)!;
        if (digits.length > 19) break;
        if (digits.length >= 13 && SensitiveRules.isPlausibleCardNumber(digits)) {
          found.add(_Range(runs[i].start, runs[j].end));
          break;
        }
      }
    }

    for (var i = 0; i + 3 < runs.length; i++) {
      var fits = true;
      for (var k = 0; k < 4; k++) {
        if (runs[i + k].group(0)!.length != 4) {
          fits = false;
          break;
        }
        if (k > 0 && !_joined(text, runs[i + k - 1], runs[i + k])) {
          fits = false;
          break;
        }
      }
      if (!fits) continue;
      if (i > 0 && _joined(text, runs[i - 1], runs[i])) continue;
      if (i + 4 < runs.length && _joined(text, runs[i + 3], runs[i + 4])) {
        continue;
      }
      final digits = [for (var k = 0; k < 4; k++) runs[i + k].group(0)!].join();
      if (SensitiveRules.startsLikeCard(digits)) {
        found.add(_Range(runs[i].start, runs[i + 3].end));
      }
    }
    return found;
  }

  // ---------------------------------------------------------------
  // Passport lines
  // ---------------------------------------------------------------

  static bool _isPassportRow(String text) {
    return SensitiveRules.hasPassport(text);
  }

  // ---------------------------------------------------------------
  // Number plates
  // ---------------------------------------------------------------

  static final RegExp _plate = RegExp(r'^([A-Z]{1,3}) ?(\d{1,4}) ?([A-Z]?)$');

  // Letters that start a line of a receipt or a form, not a plate.
  static const Set<String> _notPlateLetters = <String>{
    'RM', 'MYR', 'USD', 'SGD', 'TEL', 'NO', 'ID', 'FAX', 'LOT', 'ISO', 'GST',
  };

  static bool _isPlateRow(String text, int pieceCount) {
    if (pieceCount > 3) return false;
    final line = text.trim().replaceAll(RegExp(r'\s+'), ' ').toUpperCase();
    final match = _plate.firstMatch(line);
    if (match == null) return false;
    final letters = match.group(1)!;
    if (_notPlateLetters.contains(letters)) return false;
    final length = line.replaceAll(' ', '').length;
    return length >= 5 && length <= 8;
  }

  // ---------------------------------------------------------------
  // Addresses
  // ---------------------------------------------------------------

  static const String _states =
      'KUALA LUMPUR|SELANGOR|JOHOR|PULAU PINANG|PENANG|PERAK|KEDAH|KELANTAN|'
      'TERENGGANU|PAHANG|NEGERI SEMBILAN|MELAKA|MALACCA|PERLIS|SABAH|SARAWAK|'
      'PUTRAJAYA|LABUAN';
  static const String _cities =
      'PETALING JAYA|SHAH ALAM|SUBANG JAYA|JOHOR BAHRU|KOTA KINABALU|KUCHING|'
      'GEORGE TOWN|IPOH|SEREMBAN|KLANG|KAJANG|CYBERJAYA|SINGAPORE';

  static final RegExp _street = RegExp(
    r'\b(?:JALAN|JLN|LORONG|LRG|LEBUH|LEBUHRAYA|PERSIARAN|TAMAN|TMN|KAMPUNG|'
    r'SEKSYEN|PANGSAPURI|KONDOMINIUM)\b',
    caseSensitive: false,
  );
  static final RegExp _kampung = RegExp(
    r'(?:^|,\s*)KG\.?\s+[A-Za-z]{3,}',
    caseSensitive: false,
  );
  static final RegExp _englishStreet = RegExp(
    r"\b\d{1,5}[A-Za-z]?,?\s+[A-Za-z' ]{2,30}\s(?:STREET|ROAD|AVENUE|LANE|BOULEVARD)\b",
    caseSensitive: false,
  );
  static final RegExp _place = RegExp(
    '\\b(?:$_states|$_cities)\\b',
    caseSensitive: false,
  );
  static final RegExp _stateOnly = RegExp(
    '^\\s*(?:$_states)(?: DARUL \\w+)?[\\s.,]*\$',
    caseSensitive: false,
  );
  static final RegExp _postcode = RegExp(r'(?:^|\D)\d{5}(?:\D|$)');
  static final RegExp _postcodeThenCity = RegExp(
    r"^\s*\d{5}\s+[A-Z][A-Za-z .'-]{2,}$",
  );

  static bool _isAddressRow(String text) {
    final line = text.trim();
    if (line.isEmpty) return false;
    if (_street.hasMatch(line)) return true;
    if (_kampung.hasMatch(line)) return true;
    if (_englishStreet.hasMatch(line)) return true;
    final hasPlace = _place.hasMatch(line);
    if (_postcode.hasMatch(line) && (hasPlace || _postcodeThenCity.hasMatch(line))) {
      return true;
    }
    if (_stateOnly.hasMatch(line)) return true;
    return hasPlace && line.contains(',');
  }

  // ---------------------------------------------------------------
  // Boxes
  // ---------------------------------------------------------------

  static List<ShieldBox> _boxesForRanges(
    List<TextRow> rows,
    _TextMap map,
    List<_Range> ranges,
  ) {
    final hits = <_Located>[];
    for (final located in map.located) {
      for (final range in ranges) {
        if (located.start < range.end && located.end > range.start) {
          hits.add(located);
          break;
        }
      }
    }

    final boxes = <ShieldBox>[];
    var i = 0;
    while (i < hits.length) {
      final first = hits[i];
      var last = first;
      while (i + 1 < hits.length &&
          hits[i + 1].row == last.row &&
          hits[i + 1].piece == last.piece + 1) {
        last = hits[i + 1];
        i++;
      }
      boxes.add(
        _union(rows, first.row, first.piece, last.piece, ShieldKind.idNumber),
      );
      i++;
    }
    return boxes;
  }

  static ShieldBox _wholeRow(List<TextRow> rows, int row, ShieldKind kind) {
    return _union(rows, row, 0, rows[row].pieces.length - 1, kind);
  }

  static ShieldBox _union(
    List<TextRow> rows,
    int row,
    int firstPiece,
    int lastPiece,
    ShieldKind kind,
  ) {
    final pieces = rows[row].pieces;
    var left = pieces[firstPiece].left;
    var top = pieces[firstPiece].top;
    var right = pieces[firstPiece].right;
    var bottom = pieces[firstPiece].bottom;
    for (var p = firstPiece + 1; p <= lastPiece; p++) {
      left = math.min(left, pieces[p].left);
      top = math.min(top, pieces[p].top);
      right = math.max(right, pieces[p].right);
      bottom = math.max(bottom, pieces[p].bottom);
    }
    return ShieldBox(
      kind: kind,
      left: left,
      top: top,
      right: right,
      bottom: bottom,
      row: row,
      firstPiece: firstPiece,
      lastPiece: lastPiece,
    );
  }
}

/// A stretch of the joined text, as character positions.
class _Range {
  const _Range(this.start, this.end);

  final int start;
  final int end;
}

/// Where one word sits in the joined text.
class _Located {
  const _Located(this.row, this.piece, this.start, this.end);

  final int row;
  final int piece;
  final int start;
  final int end;
}

/// All the words joined into one text (a space between words, a line break
/// between lines), and where each word sits in it.
class _TextMap {
  _TextMap(List<TextRow> rows) {
    final buffer = StringBuffer();
    var length = 0;
    for (var r = 0; r < rows.length; r++) {
      if (r > 0) {
        buffer.write('\n');
        length += 1;
      }
      final pieces = rows[r].pieces;
      for (var p = 0; p < pieces.length; p++) {
        if (p > 0) {
          buffer.write(' ');
          length += 1;
        }
        final text = pieces[p].text;
        buffer.write(text);
        located.add(_Located(r, p, length, length + text.length));
        length += text.length;
      }
    }
    full = buffer.toString();
  }

  late final String full;
  final List<_Located> located = <_Located>[];
}
