import 'dart:convert';

import 'package:csv/csv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/features/export/builders/csv_builder.dart';

import '../../data/fixtures.dart';

final Map<String, String> _labels = {
  for (final c in defaultCategories) c.id: c.label,
};

List<List<dynamic>> _decode(String csv) =>
    Csv(autoDetect: false).decode(csv.substring(1));

void main() {
  test('starts with a UTF-8 BOM', () {
    final text = buildReceiptsCsv([], categoryLabels: _labels);
    expect(text.codeUnitAt(0), 0xFEFF);
    expect(csvBytes(text).take(3), [0xEF, 0xBB, 0xBF]);
  });

  test('header row, CRLF line endings and a final CRLF', () {
    final text = buildReceiptsCsv([receipt('a')], categoryLabels: _labels);
    final lines = text.substring(1).split('\r\n');
    expect(lines, hasLength(3));
    expect(lines.last, isEmpty);
    expect(lines.first, receiptCsvHeader.join(','));
    expect(text.replaceAll('\r\n', ''), isNot(contains('\n')));
  });

  test('writes every column', () {
    final text = buildReceiptsCsv([fullReceipt('r1')], categoryLabels: _labels);
    final row = _decode(text)[1];
    expect(row, [
      'r1',
      '2026-11-03',
      'Walgreens',
      'Amoxicillin 500mg',
      'Mental health',
      '23.47',
      'Reimbursed',
      '2026-12-01',
      '20.00',
      'HSA card',
      'prescription;2026;kids',
      'Picked up after the clinic visit.',
      'img_1.jpg;eob.pdf;note.png',
    ]);
  });

  test('money is dollars with two decimals', () {
    final text = buildReceiptsCsv([
      receipt('a', amountCents: 5),
      receipt('b', amountCents: 100000),
      receipt('c', amountCents: 1999),
    ], categoryLabels: _labels);
    final amounts = [for (final row in _decode(text).skip(1)) row[5]];
    expect(amounts, ['0.05', '1000.00', '19.99']);
  });

  test('RFC 4180 quoting of commas, quotes and newlines', () {
    final text = buildReceiptsCsv([
      receipt(
        'a',
        provider: 'Smith, Jones & Co',
        description: 'The "good" stuff',
        notes: 'line one\nline two',
      ),
    ], categoryLabels: _labels);
    expect(text, contains('"Smith, Jones & Co"'));
    expect(text, contains('"The ""good"" stuff"'));
    expect(text, contains('"line one\nline two"'));
    final row = _decode(text)[1];
    expect(row[2], 'Smith, Jones & Co');
    expect(row[3], 'The "good" stuff');
    expect(row[11], 'line one\nline two');
  });

  test('keeps non-ASCII text', () {
    final text = buildReceiptsCsv([
      receipt('a', provider: 'Pharmacie Élan – 東京'),
    ], categoryLabels: _labels);
    expect(utf8.decode(csvBytes(text)), contains('Pharmacie Élan – 東京'));
  });

  test('rows are ordered by service date, oldest first', () {
    final text = buildReceiptsCsv([
      receipt('late', serviceDate: DateTime.utc(2026, 12, 31)),
      receipt('early', serviceDate: DateTime.utc(2026)),
      receipt('mid', serviceDate: DateTime.utc(2026, 6, 15)),
    ], categoryLabels: _labels);
    expect(
      [for (final row in _decode(text).skip(1)) row[0]],
      ['early', 'mid', 'late'],
    );
  });

  test(
    'unknown categories fall back to the id; empty optionals stay blank',
    () {
      final text = buildReceiptsCsv([
        receipt('a', category: 'gone', status: ReimbursementStatus.submitted),
      ], categoryLabels: _labels);
      final row = _decode(text)[1];
      expect(row[4], 'gone');
      expect(row[6], 'Submitted');
      expect(row[7], '');
      expect(row[8], '');
    },
  );

  test('attachmentNames overrides the listed file names', () {
    final text = buildReceiptsCsv(
      [fullReceipt('r1')],
      categoryLabels: _labels,
      attachmentNames: {
        'r1': ['images/a.jpg', 'images/b.pdf'],
      },
    );
    expect(_decode(text)[1].last, 'images/a.jpg;images/b.pdf');
  });
}
