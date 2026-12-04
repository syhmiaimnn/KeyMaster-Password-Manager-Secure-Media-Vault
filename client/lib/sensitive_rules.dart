/// Rules that spot private documents in the text that was read from a photo.
///
/// There is no Flutter code in this file, so the rules are easy to test.
///
/// These are heuristics, not proof. A rule can miss a document (blurry text,
/// a strange angle) and can flag a photo that is harmless (a long number that
/// happens to look like a card). That is why the Photo Finder always shows the
/// photos it found and never moves or deletes one without the user's choice.
///
/// Privacy: [SensitiveRules.analyze] returns only the KIND of document that was
/// seen. It never returns, logs or stores the number or the words themselves.
library;

/// What a photo seems to show.
enum SensitiveKind {
  myKad('MyKad number', true),
  cardNumber('Bank card number', true),
  possibleCard('Possible card number', false),
  passport('Passport page', true),
  secretWords('Password or code words', false);

  const SensitiveKind(this.label, this.strong);

  /// A short name for the user. It is never the number itself.
  final String label;

  /// True when the match is specific enough to be ticked by default. A weak
  /// match (words only, or a card-like number that fails the check) is shown
  /// to the user but left unticked.
  final bool strong;
}

class SensitiveRules {
  SensitiveRules._();

  /// Looks at the text of one photo and says which kinds of private document
  /// it seems to show. An empty set means nothing was found.
  static Set<SensitiveKind> analyze(String text) {
    final found = <SensitiveKind>{};
    if (text.trim().isEmpty) return found;
    if (hasMyKad(text)) found.add(SensitiveKind.myKad);
    if (hasCardNumber(text)) {
      found.add(SensitiveKind.cardNumber);
    } else if (hasCardLookalike(text)) {
      found.add(SensitiveKind.possibleCard);
    }
    if (hasPassport(text)) found.add(SensitiveKind.passport);
    if (hasSecretWords(text)) found.add(SensitiveKind.secretWords);
    return found;
  }

  // ---------------------------------------------------------------
  // Shared helpers
  // ---------------------------------------------------------------

  static final RegExp _digitRun = RegExp(r'\d+');
  static final RegExp _gap = RegExp(r'^[\s-]{1,3}$');

  /// All the runs of digits in [text], left to right.
  static List<RegExpMatch> _runs(String text) {
    return _digitRun.allMatches(text).toList();
  }

  /// True when the text between two digit runs is only a space, a hyphen or a
  /// line break (for example the "-" in "900101-14-5678"). The text reader
  /// sometimes puts the groups of a number on separate lines.
  static bool _joined(String text, RegExpMatch left, RegExpMatch right) {
    return _gap.hasMatch(text.substring(left.end, right.start));
  }

  // ---------------------------------------------------------------
  // MyKad (Malaysian identity card number): YYMMDD-PB-###G
  // ---------------------------------------------------------------

  /// True when the text holds a 12-digit number in the MyKad layout: written as
  /// one block, as 6-2-4 (with hyphens or spaces) or as 6-6, whose first six
  /// digits are a real date (YYMMDD) and whose seventh and eighth digits are a
  /// birthplace code that exists.
  static bool hasMyKad(String text) {
    final runs = _runs(text);
    for (var i = 0; i < runs.length; i++) {
      final a = runs[i].group(0)!;

      // One block of 12 digits: 900101145678
      if (a.length == 12 && _myKadFits(a)) return true;

      if (a.length != 6 || i + 1 >= runs.length) continue;
      if (!_joined(text, runs[i], runs[i + 1])) continue;
      final b = runs[i + 1].group(0)!;

      // 900101 145678
      if (b.length == 6 && _myKadFits(a + b)) return true;

      // 900101-14-5678
      if (b.length != 2 || i + 2 >= runs.length) continue;
      if (!_joined(text, runs[i + 1], runs[i + 2])) continue;
      final c = runs[i + 2].group(0)!;
      if (c.length == 4 && _myKadFits(a + b + c)) return true;
    }
    return false;
  }

  /// True when [digits] (exactly 12 digits) has a real birth date and a real
  /// birthplace code.
  static bool _myKadFits(String digits) {
    if (digits.length != 12) return false;
    final yy = int.parse(digits.substring(0, 2));
    final mm = int.parse(digits.substring(2, 4));
    final dd = int.parse(digits.substring(4, 6));
    final pb = int.parse(digits.substring(6, 8));
    return isValidBirthDate(yy, mm, dd) && isValidBirthPlace(pb);
  }

  /// A MyKad number has only two digits for the year, so the date is accepted
  /// when it exists in 19YY or in 20YY.
  static bool isValidBirthDate(int yy, int mm, int dd) {
    if (mm < 1 || mm > 12 || dd < 1) return false;
    return dd <= _daysInMonth(1900 + yy, mm) || dd <= _daysInMonth(2000 + yy, mm);
  }

  static int _daysInMonth(int year, int month) {
    const days = <int>[31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
    final leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
    if (month == 2 && leap) return 29;
    return days[month - 1];
  }

  /// Birthplace codes in use: 01 to 16 (states and federal territories), 21 to
  /// 59 (the extra codes some states use) and 60 and above (born abroad). The
  /// codes 00 and 17 to 20 are not used.
  static bool isValidBirthPlace(int pb) {
    return (pb >= 1 && pb <= 16) || pb >= 21;
  }

  // ---------------------------------------------------------------
  // Bank card numbers
  // ---------------------------------------------------------------

  /// True when the text holds a 13 to 19 digit number that passes the Luhn
  /// check and starts like a real card (Visa, Mastercard, American Express,
  /// Discover, UnionPay, JCB or Diners). The number may be written in groups
  /// that are separated by a space or a hyphen.
  static bool hasCardNumber(String text) {
    final runs = _runs(text);
    for (var i = 0; i < runs.length; i++) {
      var digits = '';
      for (var j = i; j < runs.length; j++) {
        if (j > i && !_joined(text, runs[j - 1], runs[j])) break;
        digits += runs[j].group(0)!;
        if (digits.length > 19) break;
        if (digits.length >= 13 && isPlausibleCardNumber(digits)) return true;
      }
    }
    return false;
  }

  /// True when the text holds four groups of four digits, written like a card
  /// number, that start like a real card but FAIL the Luhn check. The text
  /// reader often misreads one digit on a shiny or embossed card, and that
  /// breaks the check, so this is only a weak hint (shown, not ticked).
  /// A number that is part of a longer run of digits is ignored.
  static bool hasCardLookalike(String text) {
    final runs = _runs(text);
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
      if (_knownCardStart(digits) && !luhnValid(digits)) return true;
    }
    return false;
  }

  /// True when [digits] (13 to 19 digits) starts like a real card of that
  /// length, WITHOUT the Luhn check. Used to cover a card number that was read
  /// with one wrong digit.
  static bool startsLikeCard(String digits) {
    if (digits.length < 13 || digits.length > 19) return false;
    if (!RegExp(r'^\d+$').hasMatch(digits)) return false;
    return _knownCardStart(digits);
  }

  static bool isPlausibleCardNumber(String digits) {
    if (digits.length < 13 || digits.length > 19) return false;
    return luhnValid(digits) && _knownCardStart(digits);
  }

  /// The Luhn check that every card number passes.
  static bool luhnValid(String digits) {
    if (digits.isEmpty) return false;
    var sum = 0;
    var doubleIt = false;
    for (var i = digits.length - 1; i >= 0; i--) {
      var d = digits.codeUnitAt(i) - 48;
      if (d < 0 || d > 9) return false;
      if (doubleIt) {
        d *= 2;
        if (d > 9) d -= 9;
      }
      sum += d;
      doubleIt = !doubleIt;
    }
    return sum % 10 == 0;
  }

  static bool _knownCardStart(String d) {
    final n = d.length;
    int head(int count) => int.parse(d.substring(0, count));

    // Visa
    if (d.startsWith('4')) return n == 13 || n == 16 || n == 19;
    // Mastercard
    if (n == 16) {
      final two = head(2);
      final four = head(4);
      if ((two >= 51 && two <= 55) || (four >= 2221 && four <= 2720)) return true;
    }
    // American Express
    if (n == 15) {
      final two = head(2);
      return two == 34 || two == 37;
    }
    // Discover, UnionPay, JCB
    if (n >= 16) {
      final two = head(2);
      final three = head(3);
      final four = head(4);
      if (four == 6011 || two == 65 || (three >= 644 && three <= 649)) return true;
      if (two == 62) return true;
      if (four >= 3528 && four <= 3589) return true;
    }
    // Diners Club
    if (n >= 14) {
      final two = head(2);
      final three = head(3);
      if ((three >= 300 && three <= 305) || two == 36 || two == 38 || two == 39) {
        return true;
      }
    }
    return false;
  }

  // ---------------------------------------------------------------
  // Passport: the two machine-readable lines at the bottom of the page
  // ---------------------------------------------------------------

  static final RegExp _passportFirstLine = RegExp(r'^P<[A-Z]{3}[A-Z<]{20,41}$');
  static final RegExp _passportSecondLine = RegExp(r'^[A-Z0-9<]{44}$');

  /// True when a line looks like the first line of a passport's machine
  /// readable zone (it starts with "P<" and a country code and has "<<" between
  /// the names) or like the second line (44 characters whose check digits
  /// add up, at least two of three).
  static bool hasPassport(String text) {
    for (final raw in text.split(RegExp(r'[\r\n]+'))) {
      final line = raw.replaceAll(RegExp(r'\s+'), '').toUpperCase();
      if (line.length < 40 || line.length > 46) continue;
      if (line.contains('<<') && _passportFirstLine.hasMatch(line)) return true;
      if (_looksLikeSecondLine(line)) return true;
    }
    return false;
  }

  static bool _looksLikeSecondLine(String line) {
    if (!_passportSecondLine.hasMatch(line)) return false;
    final sex = line[20];
    if (sex != 'M' && sex != 'F' && sex != '<') return false;

    var passed = 0;
    if (_checkDigitFits(line.substring(0, 9), line[9])) passed++;
    if (_checkDigitFits(line.substring(13, 19), line[19])) passed++;
    if (_checkDigitFits(line.substring(21, 27), line[27])) passed++;
    return passed >= 2;
  }

  static bool _checkDigitFits(String field, String check) {
    final c = check.codeUnitAt(0);
    if (c < 48 || c > 57) return false;
    return mrzCheckDigit(field) == c - 48;
  }

  /// The check digit of the passport standard (ICAO 9303): letters count as
  /// 10 to 35, "<" as 0, and the weights are 7, 3, 1 over and over.
  static int mrzCheckDigit(String field) {
    const weights = <int>[7, 3, 1];
    var sum = 0;
    for (var i = 0; i < field.length; i++) {
      sum += _mrzValue(field.codeUnitAt(i)) * weights[i % 3];
    }
    return sum % 10;
  }

  static int _mrzValue(int code) {
    if (code >= 48 && code <= 57) return code - 48; // 0-9
    if (code >= 65 && code <= 90) return code - 55; // A-Z
    return 0; // "<" and anything else
  }

  // ---------------------------------------------------------------
  // Words that show up on screens with passwords and codes
  // ---------------------------------------------------------------

  static final RegExp _secretWords = RegExp(
    r'\b(?:password|passcode|kata\s+laluan|kata\s+sandi|otp|tac|'
    r'one[-\s]time\s+(?:password|pin|code)|verification\s+code|'
    r'security\s+code|kod\s+pengesahan|kod\s+tac|recovery\s+phrase|'
    r'seed\s+phrase|secret\s+key|private\s+key|cvv|cvc|pin\s+code|'
    r'pin\s+number|your\s+pin)\b',
    caseSensitive: false,
  );

  /// True when the text has a word such as "password", "OTP", "TAC" or
  /// "recovery phrase". This is a weak sign, because many harmless screenshots
  /// use these words too.
  static bool hasSecretWords(String text) => _secretWords.hasMatch(text);
}
