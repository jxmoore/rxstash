import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/features/receipts/edit/money_input.dart';

void main() {
  group('parseDollarsToCents', () {
    const valid = {
      '23.47': 2347,
      '23': 2300,
      '23.': 2300,
      '23.5': 2350,
      '.99': 99,
      '0.29': 29,
      '0.07': 7,
      '19.99': 1999,
      '1.10': 110,
      '4.35': 435,
      r'$1,234.50': 123450,
      r'$ 12.00': 1200,
      '  9.99  ': 999,
      '1,000,000': 100000000,
      '007.10': 710,
      '0': 0,
      '999999999.99': 99999999999,
    };
    for (final MapEntry(key: input, value: cents) in valid.entries) {
      test('"$input" -> $cents', () {
        expect(parseDollarsToCents(input), cents);
      });
    }

    test('no float rounding for every cent value under 10 dollars', () {
      for (var cents = 0; cents < 1000; cents++) {
        final text =
            '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';
        expect(parseDollarsToCents(text), cents, reason: text);
      }
    });

    const invalid = [
      '',
      '   ',
      r'$',
      '.',
      'abc',
      '12a',
      '-5',
      '-5.00',
      '1.234',
      '23.475',
      '1,23',
      '12,34.00',
      ',123',
      '1..2',
      '1.2.3',
      '1 000',
      '1.005e3',
      '1000000000',
      r'$$5',
      r'5$',
    ];
    for (final input in invalid) {
      test('rejects "$input"', () {
        expect(parseDollarsToCents(input), isNull);
      });
    }
  });

  group('formatCentsForInput', () {
    const cases = {
      0: '0.00',
      7: '0.07',
      29: '0.29',
      1999: '19.99',
      2300: '23.00',
      123450: '1,234.50',
      100000000: '1,000,000.00',
      -2347: '-23.47',
    };
    for (final MapEntry(key: cents, value: text) in cases.entries) {
      test('$cents -> "$text"', () {
        expect(formatCentsForInput(cents), text);
      });
    }

    test('round-trips through parseDollarsToCents', () {
      for (final cents in [0, 1, 99, 100, 123456789, 99999999999]) {
        expect(parseDollarsToCents(formatCentsForInput(cents)), cents);
      }
    });
  });
}
