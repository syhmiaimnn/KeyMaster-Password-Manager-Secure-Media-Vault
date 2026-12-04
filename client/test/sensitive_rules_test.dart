import 'package:client/sensitive_rules.dart';
import 'package:flutter_test/flutter_test.dart';

// These cases use made-up data only: the public test numbers of the card
// companies, the sample passport lines of the ICAO 9303 standard, and
// invented MyKad numbers. The same table is run against a Python copy of
// the rules (see the Phase 8 guide), so both copies agree.
void main() {
  group('what is found in the text of a photo', () {
    test('MyKad with hyphens', () {
      expect(
        SensitiveRules.analyze('NO. KP 000101-14-0001'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.myKad]),
      );
    });
    test('MyKad as one block of 12 digits', () {
      expect(
        SensitiveRules.analyze('010203101234'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.myKad]),
      );
    });
    test('MyKad with spaces', () {
      expect(
        SensitiveRules.analyze('010203 10 1234'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.myKad]),
      );
    });
    test('MyKad in two blocks', () {
      expect(
        SensitiveRules.analyze('010203 101234'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.myKad]),
      );
    });
    test('MyKad born abroad (code 71)', () {
      expect(
        SensitiveRules.analyze('010203-71-1234'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.myKad]),
      );
    });
    test('MyKad after other digits', () {
      expect(
        SensitiveRules.analyze('123456 010203-10-1234'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.myKad]),
      );
    });
    test('month 13 is not a date', () {
      expect(
        SensitiveRules.analyze('011303-10-1234'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('30 February is not a date', () {
      expect(
        SensitiveRules.analyze('000230-14-1234'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('29 February 2000 exists', () {
      expect(
        SensitiveRules.analyze('000229-14-1234'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.myKad]),
      );
    });
    test('29 February 2001 does not exist', () {
      expect(
        SensitiveRules.analyze('010229-14-1234'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('birthplace 17 is not used', () {
      expect(
        SensitiveRules.analyze('010203-17-1234'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('birthplace 00 is not used', () {
      expect(
        SensitiveRules.analyze('010203-00-1234'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('13 digits are not a MyKad', () {
      expect(
        SensitiveRules.analyze('0102031012345'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('MyKad on three lines', () {
      expect(
        SensitiveRules.analyze('000101\n14\n0001'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.myKad]),
      );
    });
    test('a phone number is not a MyKad', () {
      expect(
        SensitiveRules.analyze('Call 012-3456789 now'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('Visa test number', () {
      expect(
        SensitiveRules.analyze('4111 1111 1111 1111'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.cardNumber]),
      );
    });
    test('Mastercard test number with hyphens', () {
      expect(
        SensitiveRules.analyze('5555-5555-5555-4444'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.cardNumber]),
      );
    });
    test('Amex test number, no spaces', () {
      expect(
        SensitiveRules.analyze('378282246310005'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.cardNumber]),
      );
    });
    test('Discover test number', () {
      expect(
        SensitiveRules.analyze('6011 1111 1111 1117'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.cardNumber]),
      );
    });
    test('JCB test number', () {
      expect(
        SensitiveRules.analyze('3530 1113 3330 0000'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.cardNumber]),
      );
    });
    test('one digit misread is only a possible card', () {
      expect(
        SensitiveRules.analyze('4111 1111 1111 1112'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.possibleCard]),
      );
    });
    test('possible card on four lines', () {
      expect(
        SensitiveRules.analyze('5555\n5555\n5555\n4445'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.possibleCard]),
      );
    });
    test('possible card among other text', () {
      expect(
        SensitiveRules.analyze('MAYBANK\n4000 1234 5678 9011\nALI BIN ABU'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.possibleCard]),
      );
    });
    test('a real match wins over a possible one', () {
      expect(
        SensitiveRules.analyze('4111 1111 1111 1111 and 4111 1111 1111 1112'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.cardNumber]),
      );
    });
    test('card-like but part of a longer number', () {
      expect(
        SensitiveRules.analyze('4111 1111 1111 1112 3333'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('card-like but a longer number comes first', () {
      expect(
        SensitiveRules.analyze('9999 4111 1111 1111 1112'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('digits not in groups of four', () {
      expect(
        SensitiveRules.analyze('4111 1111 111 11112'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('four groups with words between them', () {
      expect(
        SensitiveRules.analyze('4111 abc 1111 abc 1111 abc 1112'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('four groups that do not start like a card', () {
      expect(
        SensitiveRules.analyze('9876 5432 1098 7654'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('card on four lines', () {
      expect(
        SensitiveRules.analyze('4111\n1111\n1111\n1111'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.cardNumber]),
      );
    });
    test('card with a blank line inside', () {
      expect(
        SensitiveRules.analyze('4111 1111\n\n1111 1111'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.cardNumber]),
      );
    });
    test('unknown card start', () {
      expect(
        SensitiveRules.analyze('1234 5678 9012 3456'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('passes Luhn but does not start like a card', () {
      expect(
        SensitiveRules.analyze('1234 5678 9012 3452'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('20 digits are not a card', () {
      expect(
        SensitiveRules.analyze('Order 1234567890123456789012'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('a time stamp is not a card', () {
      expect(
        SensitiveRules.analyze('2026 10 22 12 30 45 67 89'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('card with name and date', () {
      expect(
        SensitiveRules.analyze('MAYBANK\n4111 1111 1111 1111\nVALID THRU 12/29\nALI BIN ABU'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.cardNumber]),
      );
    });
    test('MyKad and card on one photo', () {
      expect(
        SensitiveRules.analyze('000101-14-0001 4111 1111 1111 1111'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.cardNumber, SensitiveKind.myKad]),
      );
    });
    test('passport line 1', () {
      expect(
        SensitiveRules.analyze('P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.passport]),
      );
    });
    test('passport line 2 alone', () {
      expect(
        SensitiveRules.analyze('L898902C36UTO7408122F1204159ZE184226B<<<<<10'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.passport]),
      );
    });
    test('both lines with a blank line', () {
      expect(
        SensitiveRules.analyze('P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\n\nL898902C36UTO7408122F1204159ZE184226B<<<<<10'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.passport]),
      );
    });
    test('lines with stray spaces', () {
      expect(
        SensitiveRules.analyze(' P<UTOERIKSSON<<ANNA< MARIA<<<<<<<<<<<<<<<<<<< '),
        unorderedEquals(<SensitiveKind>[SensitiveKind.passport]),
      );
    });
    test('44 random characters', () {
      expect(
        SensitiveRules.analyze('ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFGH'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('one wrong check digit is still accepted', () {
      expect(
        SensitiveRules.analyze('L898902C36UTO7408122F1204150ZE184226B<<<<<10'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.passport]),
      );
    });
    test('two wrong check digits are not accepted', () {
      expect(
        SensitiveRules.analyze('L898902C36UTO7408123F1204150ZE184226B<<<<<10'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('TAC code message', () {
      expect(
        SensitiveRules.analyze('Your TAC is 123456'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.secretWords]),
      );
    });
    test('password word', () {
      expect(
        SensitiveRules.analyze('Password: hunter2'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.secretWords]),
      );
    });
    test('OTP word', () {
      expect(
        SensitiveRules.analyze('OTP 481516'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.secretWords]),
      );
    });
    test('Malay for password', () {
      expect(
        SensitiveRules.analyze('Kata laluan anda'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.secretWords]),
      );
    });
    test('your PIN', () {
      expect(
        SensitiveRules.analyze('Please enter your PIN'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.secretWords]),
      );
    });
    test('one-time code', () {
      expect(
        SensitiveRules.analyze('One-time code sent'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.secretWords]),
      );
    });
    test('recovery phrase', () {
      expect(
        SensitiveRules.analyze('Write down your recovery\nphrase'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.secretWords]),
      );
    });
    test('tac inside another word', () {
      expect(
        SensitiveRules.analyze('tactics and pinterest and tactical'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('password with a card', () {
      expect(
        SensitiveRules.analyze('Password 4111 1111 1111 1111'),
        unorderedEquals(<SensitiveKind>[SensitiveKind.cardNumber, SensitiveKind.secretWords]),
      );
    });
    test('an empty photo', () {
      expect(
        SensitiveRules.analyze(''),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('only spaces', () {
      expect(
        SensitiveRules.analyze('  \n  '),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
    test('a greeting card', () {
      expect(
        SensitiveRules.analyze('SELAMAT HARI RAYA'),
        unorderedEquals(<SensitiveKind>[]),
      );
    });
  });

  group('the building blocks', () {
    test('Luhn check', () {
      expect(SensitiveRules.luhnValid('4111111111111111'), isTrue);
      expect(SensitiveRules.luhnValid('4111111111111112'), isFalse);
      expect(SensitiveRules.luhnValid(''), isFalse);
      expect(SensitiveRules.luhnValid('41111111111111a1'), isFalse);
    });

    test('passport check digits (ICAO 9303 sample)', () {
      expect(SensitiveRules.mrzCheckDigit('L898902C3'), 6);
      expect(SensitiveRules.mrzCheckDigit('740812'), 2);
      expect(SensitiveRules.mrzCheckDigit('120415'), 9);
      expect(SensitiveRules.mrzCheckDigit('<<<'), 0);
    });

    test('birth dates', () {
      expect(SensitiveRules.isValidBirthDate(1, 1, 31), isTrue);
      expect(SensitiveRules.isValidBirthDate(1, 4, 31), isFalse);
      expect(SensitiveRules.isValidBirthDate(1, 4, 0), isFalse);
    });

    test('birthplace codes', () {
      expect(SensitiveRules.isValidBirthPlace(14), isTrue);
      expect(SensitiveRules.isValidBirthPlace(20), isFalse);
      expect(SensitiveRules.isValidBirthPlace(99), isTrue);
    });

    test('card-like numbers that fail the check', () {
      expect(SensitiveRules.hasCardLookalike('4111 1111 1111 1112'), isTrue);
      expect(SensitiveRules.hasCardLookalike('4111 1111 1111 1111'), isFalse);
      expect(SensitiveRules.hasCardLookalike('1234 5678 9012 3456'), isFalse);
    });

    test('a 13 digit card number is accepted', () {
      expect(SensitiveRules.isPlausibleCardNumber('4222222222222'), isTrue);
    });
  });

  group('what the user sees', () {
    test('only the weak matches are left unticked', () {
      expect(SensitiveKind.myKad.strong, isTrue);
      expect(SensitiveKind.cardNumber.strong, isTrue);
      expect(SensitiveKind.possibleCard.strong, isFalse);
      expect(SensitiveKind.passport.strong, isTrue);
      expect(SensitiveKind.secretWords.strong, isFalse);
    });

    test('a label never contains digits', () {
      for (final kind in SensitiveKind.values) {
        expect(RegExp(r'\d').hasMatch(kind.label), isFalse, reason: kind.name);
      }
    });
  });
}
