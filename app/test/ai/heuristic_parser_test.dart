import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/ai/heuristic_parser.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestions.dart';

import 'ocr_helpers.dart';

final DateTime now = DateTime(2026, 12, 15);

DateTime? dateOf(List<String> lines) =>
    suggestServiceDate(ocrOf(lines), now: now)?.value;

int? amountOf(List<String> lines) => suggestAmount(ocrOf(lines))?.value;

String? providerOf(List<String> lines) => suggestProvider(ocrOf(lines))?.value;

String? categoryOf(List<String> lines) {
  final ocr = ocrOf(lines);
  return suggestCategory(ocr, provider: suggestProvider(ocr)?.value)?.value;
}

void main() {
  group('findDates formats', () {
    final nov3 = DateTime(2026, 11, 3);
    for (final (text, want) in [
      ('11/03/2026', nov3),
      ('11-03-26', nov3),
      ('11.03.2026', nov3),
      ('2026-11-03', nov3),
      ('2026/11/03', nov3),
      ('Nov 3, 2026', nov3),
      ('November 3rd, 2026', nov3),
      ('NOV 03 26', nov3),
      ('03 NOV 2026', nov3),
      ('3-Nov-2026', nov3),
      ('03NOV 2026', nov3),
      ('Sept 9, 2026', DateTime(2026, 9, 9)),
      ('25/12/2025', DateTime(2025, 12, 25)), // day first when it must be
      ('1/2/26', DateTime(2026, 1, 2)), // US month first otherwise
    ]) {
      test(text, () {
        final found = findDates('Date: $text  ');
        expect(found, hasLength(1), reason: text);
        expect(found.single.date, want);
      });
    }

    test('rejects impossible dates and non-dates', () {
      expect(findDates('02/30/2026'), isEmpty);
      expect(findDates('13/13/2026'), isEmpty);
      expect(findDates('(217) 555-0100'), isEmpty);
      expect(findDates('Claim 2026-555-0001'), isEmpty);
      expect(findDates('Total 12.50'), isEmpty);
      expect(findDates('MARKET 12 2026'), isEmpty);
    });

    test('finds several dates with positions', () {
      final found = findDates('DOB 01/02/1980 Date 11/03/2026');
      expect(found.map((d) => d.date), [
        DateTime(1980, 1, 2),
        DateTime(2026, 11, 3),
      ]);
      expect(found.first.start, 4);
    });
  });

  group('suggestServiceDate', () {
    test('prefers a labelled service date over others', () {
      expect(
        dateOf(['Statement Date: 11/20/2026', 'Date of Service: 10/14/2026']),
        DateTime(2026, 10, 14),
      );
    });

    test('prefers FILLED over unlabelled dates', () {
      final s = suggestServiceDate(
        ocrOf(['10/01/2026', 'Date Filled: 11/03/2026']),
        now: now,
      )!;
      expect(s.value, DateTime(2026, 11, 3));
      expect(s.confidence, greaterThanOrEqualTo(0.8));
      expect(s.source, SuggestionSource.heuristic);
      expect(s.evidence!.text, contains('Filled'));
    });

    test('label in the box to the left on the same row', () {
      final ocr = ocrRows([
        [('VISIT DATE', 40), ('11/03/2026', 500)],
        [('Printed 12/01/2026', 40)],
      ]);
      expect(suggestServiceDate(ocr, now: now)!.value, DateTime(2026, 11, 3));
    });

    test('label on the line above', () {
      expect(
        dateOf(['Date of Service', '11/03/2026', 'Printed: 12/01/2026']),
        DateTime(2026, 11, 3),
      );
    });

    test('ignores birth dates and future dates', () {
      expect(
        dateOf(['DOB: 01/02/2026', 'Discard after: 11/03/2027', 'NOV 3 26']),
        DateTime(2026, 11, 3),
      );
      expect(dateOf(['Next appointment: 01/15/2027']), isNull);
    });

    test('rejects implausible years', () {
      expect(dateOf(['Date: 11/03/1999']), isNull);
      expect(dateOf(['Date: 11/03/2099']), isNull);
    });

    test('a lone unlabelled date gets modest confidence', () {
      final s = suggestServiceDate(ocrOf(['11/29/2026 3:45 PM']), now: now)!;
      expect(s.value, DateTime(2026, 11, 29));
      expect(s.confidence, lessThanOrEqualTo(0.5));
    });

    test('several unlabelled dates lowers confidence further', () {
      final s = suggestServiceDate(
        ocrOf(['11/29/2026', '11/30/2026']),
        now: now,
      )!;
      expect(s.confidence, lessThan(0.5));
    });

    test('none', () => expect(dateOf(['no dates here']), isNull));
  });

  group('money parsing (exact cents)', () {
    for (final (text, cents) in [
      (r'$1,234.56', 123456),
      ('1234.56', 123456),
      (r'$0.99', 99),
      ('S23.47', 2347),
      ('23,47', 2347),
      ('23 .47', 2347),
      (r'$ 23.47', 2347),
      (r'$12,345,678.90', 1234567890),
      ('0.10', 10),
      (r'$25', 2500),
      ('-5.00', -500),
      ('(182.00)', -18200),
      ('5.00-', -500),
    ]) {
      test(text, () => expect(parseMoneyCents('Total $text'), cents));
    }

    test('ignores non-money numbers', () {
      expect(parseMoneyCents('8.25%'), isNull);
      expect(parseMoneyCents('11.03.2026'), isNull);
      expect(parseMoneyCents('1,234'), isNull);
      expect(parseMoneyCents('RX# 6012345'), isNull);
      expect(parseMoneyCents('3:45 PM'), isNull);
    });

    test('19.99 is exactly 1999 cents (no float rounding)', () {
      expect(parseMoneyCents('19.99'), 1999);
      expect(parseMoneyCents('4.35'), 435);
      expect(parseMoneyCents('1.15'), 115);
    });
  });

  group('suggestAmount', () {
    test('label priority: patient responsibility beats everything', () {
      expect(
        amountOf([
          'Total 350.00',
          'Amount Due 120.00',
          'Balance Due 80.00',
          'Patient Responsibility 45.00',
        ]),
        4500,
      );
    });

    test('amount due beats balance due beats total', () {
      expect(
        amountOf(['TOTAL 50.00', 'BALANCE DUE 30.00', 'AMOUNT DUE 20.00']),
        2000,
      );
      expect(amountOf(['TOTAL 50.00', 'BALANCE DUE 30.00']), 3000);
      expect(amountOf(['TOTAL 50.00', 'YOU PAID 40.00']), 4000);
      expect(amountOf(['AMOUNT PAID 50.00', 'TOTAL 45.00']), 4500);
    });

    test('never subtotal, tax or savings', () {
      expect(
        amountOf([
          'SUBTOTAL 25.00',
          'SUB TOTAL 25.00',
          'TAX 2.00',
          'TOTAL SAVINGS 99.00',
          'YOU SAVED 99.00',
          'TOTAL 27.00',
        ]),
        2700,
      );
    });

    test('ignores zero amount due after payment', () {
      expect(amountOf(['TOTAL 18.47', 'VISA 18.47', 'AMOUNT DUE 0.00']), 1847);
    });

    test('value in a separate box to the right', () {
      final ocr = ocrRows([
        [('SUBTOTAL', 40), ('9.99', 800)],
        [('TOTAL', 40), (r'$1,234.56', 760)],
      ]);
      final s = suggestAmount(ocr)!;
      expect(s.value, 123456);
      expect(s.confidence, greaterThanOrEqualTo(0.8));
      expect(s.evidence!.text, 'TOTAL');
    });

    test('value on the line below the label', () {
      expect(amountOf(['Amount Due', r'$75.10', 'Thank you']), 7510);
    });

    test('OCR noise in labels and values', () {
      expect(amountOf(['T0TAL S23.47']), 2347);
      expect(amountOf(['TOTAL 23,47']), 2347);
      expect(amountOf(['TOTAL     23 .47']), 2347);
      expect(amountOf(['Amt Due: S125.00']), 12500);
    });

    test('EOB total row takes the last column', () {
      expect(
        amountOf([
          'Amount Billed  Plan Paid  Your Responsibility',
          r'Total   $340.00   $175.00   $45.00',
        ]),
        4500,
      );
    });

    test('falls back to the largest amount with low confidence', () {
      final s = suggestAmount(
        ocrOf(['Widget 4.00', 'Gadget 12.00', 'TAX 99.00']),
      )!;
      expect(s.value, 1200);
      expect(s.confidence, lessThanOrEqualTo(0.3));
    });

    test('agreeing totals raise confidence', () {
      final one = suggestAmount(ocrOf(['TOTAL 5.00']))!;
      final two = suggestAmount(ocrOf(['TOTAL 5.00', 'AMOUNT PAID 5.00']))!;
      expect(two.confidence, greaterThan(one.confidence));
    });

    test('none', () => expect(amountOf(['hello', 'world']), isNull));
  });

  group('suggestProvider', () {
    for (final (line, want) in [
      ('Walgreens #05123', 'Walgreens'),
      ('CVS/pharmacy', 'CVS Pharmacy'),
      ('RITE AID', 'Rite Aid'),
      ('Costco Wholesale', 'Costco'),
      ('KROGER', 'Kroger'),
      ('TARGET', 'Target'),
      ('Amazon Pharmacy', 'Amazon Pharmacy'),
      ('LabCorp', 'LabCorp'),
      ('Quest Diagnostics Incorporated', 'Quest Diagnostics'),
      ('LENSCRAFTERS', 'LensCrafters'),
      ('Warby Parker', 'Warby Parker'),
      ('1-800 CONTACTS', '1-800 Contacts'),
    ]) {
      test(line, () {
        final s = suggestProvider(ocrOf([line, '123 Main St']))!;
        expect(s.value, want);
        expect(s.confidence, greaterThanOrEqualTo(0.75));
      });
    }

    test('Walmart with pharmacy text', () {
      expect(providerOf(['WALMART', 'RX# 123 PHARMACY']), 'Walmart Pharmacy');
      expect(providerOf(['Wal-Mart Supercenter', 'BANANAS 1.00']), 'Walmart');
    });

    test('"target" deep in the text is not the store', () {
      expect(
        providerOf(['Sunrise Clinic', 'a', 'b', 'c', 'd', 'e', 'Target 5']),
        'Sunrise Clinic',
      );
    });

    for (final (line, want) in [
      ('BRIGHT SMILE DENTAL', 'Bright Smile Dental'),
      ('Clear View Eye Care', 'Clear View Eye Care'),
      ('Riverside Medical Group', 'Riverside Medical Group'),
      ('Main Street Clinic', 'Main Street Clinic'),
      ('St. Mary Hospital', 'St. Mary Hospital'),
      ('Corner Pharmacy', 'Corner Pharmacy'),
      ('Dr. Maria Lopez, DDS', 'Dr. Maria Lopez, DDS'),
      ('~ QUICKCARE URGENT CARE ~', 'Quickcare Urgent Care'),
    ]) {
      test('pattern: $line', () {
        final s = suggestProvider(
          ocrOf(['INVOICE', line, '450 Oak Avenue', 'Date: 10/21/2026']),
        )!;
        expect(s.value, want);
        expect(s.confidence, inInclusiveRange(0.6, 0.75));
      });
    }

    test('Provider: label beats the insurer heading', () {
      expect(
        providerOf([
          'Blue Shield of Example',
          'EXPLANATION OF BENEFITS',
          'Provider: Riverside Family Practice',
        ]),
        'Riverside Family Practice',
      );
    });

    test('fallback: first prominent plain line, skipping junk', () {
      const ocr = OcrResult(
        lines: [
          OcrLine(text: 'RECEIPT', left: 0, top: 0, width: 100, height: 30),
          OcrLine(
            text: '123 Elm Street',
            left: 0,
            top: 40,
            width: 100,
            height: 30,
          ),
          OcrLine(
            text: 'www.example.com',
            left: 0,
            top: 80,
            width: 100,
            height: 30,
          ),
          OcrLine(
            text: '(555) 123-4567',
            left: 0,
            top: 120,
            width: 100,
            height: 30,
          ),
          OcrLine(
            text: 'Sunny Wellness',
            left: 0,
            top: 160,
            width: 100,
            height: 30,
          ),
          OcrLine(
            text: 'Big Banner',
            left: 0,
            top: 200,
            width: 100,
            height: 60,
          ),
        ],
      );
      final s = suggestProvider(ocr)!;
      expect(s.value, 'Big Banner');
      expect(s.confidence, lessThanOrEqualTo(0.45));
    });

    test('none', () {
      expect(providerOf(['12.00', '(555) 123-4567']), isNull);
    });
  });

  group('suggestCategory', () {
    for (final (lines, want) in [
      (['RX# 123456', 'Take 1 tablet by mouth'], 'pharmacy'),
      (['Prescription pickup', 'Pharmacist: J'], 'pharmacy'),
      (['Smile Dental', 'Adult cleaning'], 'dental'),
      (['Jane Roe, DDS', 'Bitewing x-rays'], 'dental'),
      (['Eye exam', 'Optical: frames and lenses'], 'vision'),
      (['Vision Center', 'Contact lens fitting'], 'vision'),
      (['Therapy session 50 min', 'Jane Roe, LCSW'], 'mental_health'),
      (['Counseling services', 'Psychotherapy 90837'], 'mental_health'),
      (['IBUPROFEN 200MG', 'BAND-AID 30CT', 'SUNSCREEN SPF 50'], 'otc'),
      (['Digital thermometer 12.99'], 'otc'),
      (['Main Street Clinic', 'Office visit', 'Copay 25.00'], 'medical'),
      (['Lab work', 'Blood panel'], 'medical'),
      (['Physical therapy session', 'Physical therapy eval'], 'medical'),
    ]) {
      test('$lines → $want', () => expect(categoryOf(lines), want));
    }

    test('pharmacy chain with OTC items is otc', () {
      expect(
        categoryOf(['Walgreens', 'IBUPROFEN 9.99', 'BANDAGES 5.49']),
        'otc',
      );
    });

    test('pharmacy chain alone is pharmacy', () {
      expect(categoryOf(['CVS pharmacy', 'TOTAL 5.00']), 'pharmacy');
    });

    test('nothing recognisable gives null', () {
      expect(categoryOf(['Hello', 'TOTAL 5.00']), isNull);
    });

    test('confidence stays conservative', () {
      final s = suggestCategory(ocrOf(['dental']))!;
      expect(s.confidence, lessThan(0.7));
      final strong = suggestCategory(
        ocrOf(['Smile Dental', 'Jane Roe DDS', 'Cleaning', 'Fluoride']),
      )!;
      expect(strong.confidence, greaterThan(s.confidence));
      expect(strong.confidence, lessThanOrEqualTo(0.9));
    });
  });

  group('suggestDescription', () {
    test('drug name on an Rx label', () {
      final s = suggestDescription(
        ocrOf(['CVS', 'RX# 123', 'ATORVASTATIN 20MG TAB   QTY: 30']),
        categoryId: 'pharmacy',
      )!;
      expect(s.value, 'Atorvastatin 20mg Tab');
      expect(s.confidence, 0.7);
    });

    test('drug name in mixed case', () {
      expect(
        suggestDescription(
          ocrOf(['Amoxicillin 500 mg capsule']),
          categoryId: 'pharmacy',
        )!.value,
        'Amoxicillin 500mg capsule',
      );
    });

    test('labelled description', () {
      expect(
        suggestDescription(ocrOf(['Description: Comprehensive eye exam']))!
            .value,
        'Comprehensive eye exam',
      );
      expect(
        suggestDescription(ocrOf(['Service:', 'Initial consultation']))!.value,
        'Initial consultation',
      );
    });

    test('store items for otc', () {
      final ocr = ocrRows([
        [('Walgreens', 40)],
        [('IBUPROFEN 200MG 100CT', 40), ('9.99 F', 760)],
        [('BAND-AID FLEX 30CT', 40), ('5.49 F', 760)],
        [('SUNSCREEN SPF 50', 40), ('11.99', 760)],
        [('TOTAL', 40), ('27.47', 760)],
      ]);
      expect(
        suggestDescription(ocr, categoryId: 'otc')!.value,
        'Ibuprofen 200mg 100ct, Band-aid Flex 30ct',
      );
    });

    test('trailing letters and strengths stay; tax flags go', () {
      final ocr = ocrRows([
        [('CVS', 40)],
        [('VITAMIN D', 40), ('9.99', 760)],
        [('VITAMIN B12', 40), ('5.49', 760)],
        [('TOTAL', 40), ('15.48', 760)],
      ]);
      expect(
        suggestDescription(ocr, categoryId: 'otc')!.value,
        'Vitamin D, Vitamin B12',
      );
      for (final (line, expected) in [
        (r'Product: Vitamin C 500mg  $8.99 T', 'Vitamin C 500mg'),
        ('Product: Vitamin D3', 'Vitamin D3'),
        ('Product: Vitamin D', 'Vitamin D'),
        (r'Product: Vitamin D  $4.99', 'Vitamin D'),
      ]) {
        expect(
          suggestDescription(ocrOf([line]))?.value,
          expected,
          reason: line,
        );
      }
    });

    test('service lines, codes and prices stripped', () {
      expect(
        suggestDescription(
          ocrOf([
            'Date of Service  Code  Description  Fee',
            r'10/14/2026  D0120  Periodic oral evaluation  $65.00',
            r'10/14/2026  D1110  Prophylaxis - adult  $110.00',
          ]),
          categoryId: 'dental',
        )!.value,
        'Periodic oral evaluation, Prophylaxis - adult',
      );
    });

    test('OCR zero-for-O repaired', () {
      expect(
        suggestDescription(ocrOf(['0ffice visit  S150 .00']))!.value,
        'Office visit',
      );
    });

    test('at most 60 characters, cut at a word', () {
      final s = suggestDescription(
        ocrOf([
          'Description: Comprehensive evaluation and management of a '
                  'very complicated condition with many words'
              .trim(),
        ]),
      )!;
      expect(s.value.length, lessThanOrEqualTo(maxDescriptionLength));
      expect(s.value, startsWith('Comprehensive evaluation'));
      expect(s.value.endsWith(' '), isFalse);
    });

    test('none', () => expect(suggestDescription(ocrOf(['12.00'])), isNull));
  });

  group('parseReceipt / HeuristicSuggester', () {
    test('empty OCR gives empty suggestions', () {
      expect(parseReceipt(OcrResult.empty).isEmpty, isTrue);
    });

    test('suggester uses its clock and marks heuristic source', () async {
      final ocr = ocrOf([
        'Main Street Clinic',
        'Date: 12/20/2026',
        'Total 5.00',
      ]);
      final early = await HeuristicSuggester(
        clock: () => DateTime(2026, 12, 15),
      ).suggest(ocr);
      expect(early.serviceDate, isNull);
      final late = await HeuristicSuggester(clock: () => DateTime(2027, 1, 5))
          .suggest(ocr);
      expect(late.serviceDate!.value, DateTime(2026, 12, 20));
      expect(late.amountCents!.source, SuggestionSource.heuristic);
      expect(late.categoryId!.value, 'medical');
    });

    test('every confidence is within 0..1', () {
      final s = parseReceipt(
        ocrOf([
          'CVS pharmacy',
          'RX# 1 Date Filled: 11/03/2026',
          'ATORVASTATIN 20MG TAB',
          r'Your Copay $12.50',
        ]),
        now: now,
      );
      for (final c in [
        s.serviceDate!.confidence,
        s.provider!.confidence,
        s.description!.confidence,
        s.amountCents!.confidence,
        s.categoryId!.confidence,
      ]) {
        expect(c, inInclusiveRange(0, 1));
      }
    });
  });
}
