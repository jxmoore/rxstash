import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/export/builders/export_common.dart';
import 'package:rxstash/features/export/builders/pdf_builder.dart';

import '../../data/fixtures.dart';
import 'export_test_data.dart';

final Map<String, String> _labels = {
  for (final c in defaultCategories) c.id: c.label,
};

int _pageCount(pw.Document doc) => doc.document.pdfPageList.pages.length;

void main() {
  Future<Uint8List?> loadAll(Receipt r, Attachment a) async =>
      isImageAttachment(a) ? tinyJpeg(shade: r.amountCents % 255) : fakePdf;

  test('one summary page, then one page per attachment', () async {
    final receipts = [
      receipt('a', amountCents: 1000).copyWith(attachments: const [jpg1, jpg2]),
      receipt(
        'b',
        provider: 'Bright Smiles',
        status: ReimbursementStatus.reimbursed,
      ).copyWith(attachments: const [jpg1, pdf1]),
      receipt('c'),
    ];
    final progress = <(int, int)>[];
    final doc = await buildPdfBundle(
      receipts: receipts,
      categoryLabels: _labels,
      loadAttachment: loadAll,
      onProgress: (d, t) => progress.add((d, t)),
    );
    final bytes = await doc.save();

    expect(_pageCount(doc), 1 + 4);
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(progress.last, (5, 5));
  });

  test('the summary spans several pages for many receipts', () async {
    final receipts = [
      for (var i = 0; i < 120; i++)
        receipt('r$i', serviceDate: DateTime.utc(2026, 1 + i % 12, 1 + i % 28)),
    ];
    final doc = await buildPdfBundle(
      receipts: receipts,
      categoryLabels: _labels,
      loadAttachment: loadAll,
    );
    await doc.save();
    expect(_pageCount(doc), greaterThan(1));
  });

  test('missing and unreadable images get a note page', () async {
    final receipts = [
      receipt('a').copyWith(attachments: const [jpg1, jpg2]),
    ];
    final doc = await buildPdfBundle(
      receipts: receipts,
      categoryLabels: _labels,
      loadAttachment: (r, a) async =>
          a.file == 'img_1.jpg' ? null : Uint8List.fromList([1, 2, 3]),
    );
    await doc.save();
    expect(_pageCount(doc), 3);
  });

  test('builds with no receipts', () async {
    final doc = await buildPdfBundle(
      receipts: const [],
      categoryLabels: _labels,
      loadAttachment: loadAll,
    );
    await doc.save();
    expect(_pageCount(doc), 1);
  });

  test('stops when cancelled', () async {
    await expectLater(
      buildPdfBundle(
        receipts: [
          receipt('a').copyWith(attachments: const [jpg1]),
        ],
        categoryLabels: _labels,
        loadAttachment: loadAll,
        isCancelled: () => true,
      ),
      throwsA(isA<ExportCancelledException>()),
    );
  });
}
