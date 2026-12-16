import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/export/builders/export_common.dart';

import '../../data/fixtures.dart';

void main() {
  group('formatDollars', () {
    test('two decimals from integer cents', () {
      expect(formatDollars(0), '0.00');
      expect(formatDollars(5), '0.05');
      expect(formatDollars(2347), '23.47');
      expect(formatDollars(100), '1.00');
      expect(formatDollars(123456789), '1234567.89');
    });

    test('negative amounts', () {
      expect(formatDollars(-50), '-0.50');
      expect(formatDollars(-12345), '-123.45');
    });

    test('no float drift on values floats get wrong', () {
      // 0.1 + 0.2 style trouble: 1.005 * 100 is 100.49999 as a double.
      expect(formatDollars(1005), '10.05');
      expect(formatDollars(29), '0.29');
    });
  });

  group('sanitizeFileName', () {
    test('replaces characters Windows forbids', () {
      expect(
        sanitizeFileName(r'a<b>c:d"e/f\g|h?i*j.txt'),
        'a_b_c_d_e_f_g_h_i_j.txt',
      );
      expect(sanitizeFileName('tab\there'), 'tab_here');
    });

    test('drops trailing dots and spaces', () {
      expect(sanitizeFileName('report. . '), 'report');
      expect(sanitizeFileName('  name.zip  '), 'name.zip');
    });

    test('prefixes reserved device names', () {
      expect(sanitizeFileName('CON'), '_CON');
      expect(sanitizeFileName('nul.txt'), '_nul.txt');
      expect(sanitizeFileName('com1.jpg'), '_com1.jpg');
      expect(sanitizeFileName('console.txt'), 'console.txt');
    });

    test('falls back when nothing is left', () {
      expect(sanitizeFileName('...'), 'file');
      expect(sanitizeFileName('', fallback: 'x'), 'x');
    });

    test('caps the length and keeps the extension', () {
      final long = sanitizeFileName('${'a' * 300}.jpg', maxLength: 50);
      expect(long.length, 50);
      expect(long, endsWith('.jpg'));
    });
  });

  test('slugify', () {
    expect(slugify('Walgreens #1234'), 'walgreens-1234');
    expect(slugify('  Dr. Smith & Co.  '), 'dr-smith-co');
    expect(slugify('***'), 'receipt');
    expect(slugify('a' * 60).length, 40);
  });

  test('shortId takes the random tail of a ULID', () {
    expect(shortId('01JG7Q0000000000000000ABCD'), '00abcd');
    expect(shortId('ab'), 'ab');
    expect(shortId('../'), 'x');
  });

  test('attachmentExportName', () {
    final r = receipt(
      '01JG7Q00000000000000XYZ123',
      provider: 'CVS/pharmacy: Main St',
      serviceDate: DateTime.utc(2026, 2, 7),
    );
    expect(
      attachmentExportName(
        r,
        const Attachment(file: 'img_1.jpg', mime: 'image/jpeg'),
        1,
      ),
      '2026-02-07_cvs-pharmacy-main-st_xyz123_1.jpg',
    );
    expect(
      attachmentExportName(
        r,
        const Attachment(file: 'scan', mime: 'application/pdf'),
        2,
      ),
      '2026-02-07_cvs-pharmacy-main-st_xyz123_2.pdf',
    );
  });

  test('sortReceiptsForExport orders by date, then creation, then id', () {
    final sorted = sortReceiptsForExport([
      receipt('c', serviceDate: DateTime.utc(2026, 3)),
      receipt('b', serviceDate: DateTime.utc(2026)),
      receipt(
        'a',
        serviceDate: DateTime.utc(2026, 3),
        createdAt: DateTime.utc(2026, 3, 2),
      ),
      receipt(
        'd',
        serviceDate: DateTime.utc(2026, 3),
        createdAt: DateTime.utc(2026, 3, 2),
      ),
    ]);
    // createdAt of 'c' (fixture default, Nov 2026) is later than 'a'/'d'.
    expect([for (final r in sorted) r.id], ['b', 'a', 'd', 'c']);
  });
}
