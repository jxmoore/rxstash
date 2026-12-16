import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/export/builders/export_common.dart';

/// Loads the bytes of an attachment; null if its file is missing.
typedef AttachmentLoader = Future<Uint8List?> Function(
  Receipt receipt,
  Attachment attachment,
);

/// Column headers of the PDF summary table.
const List<String> pdfSummaryHeader = [
  'Date',
  'Provider',
  'Description',
  'Category',
  'Amount',
  'Status',
];

/// Builds the PDF bundle (#37): a summary (one row per receipt, then
/// totals), followed by one page per attachment with a header line giving
/// the receipt's date, provider and amount. Images are scaled to fit the
/// page; PDF attachments get a page that points to the original file.
///
/// Call `save()` on the result for the bytes. [font] (a TrueType font)
/// draws text beyond Latin-1; without it the built-in Helvetica is used.
/// Throws [ExportCancelledException] if [isCancelled] turns true.
Future<pw.Document> buildPdfBundle({
  required List<Receipt> receipts,
  required Map<String, String> categoryLabels,
  required AttachmentLoader loadAttachment,
  String title = 'RxStash receipts',
  String? subtitle,
  pw.Font? font,
  DateTime? generatedAt,
  ExportProgressCallback? onProgress,
  CancelCheck? isCancelled,
}) async {
  final sorted = sortReceiptsForExport(receipts);
  final theme = font == null
      ? pw.ThemeData.base()
      : pw.ThemeData.withFont(base: font, bold: font);
  final doc = pw.Document(title: title, creator: 'RxStash', theme: theme);

  final attachmentCount = sorted.fold<int>(
    0,
    (sum, r) => sum + r.attachments.length,
  );
  final total = attachmentCount + 1;
  onProgress?.call(0, total);

  doc.addPage(
    _summaryPage(
      sorted,
      categoryLabels: categoryLabels,
      title: title,
      subtitle: subtitle,
      generatedAt: generatedAt ?? DateTime.now(),
    ),
  );
  onProgress?.call(1, total);

  var done = 1;
  for (final r in sorted) {
    for (final (i, a) in r.attachments.indexed) {
      await exportCheckpoint(isCancelled);
      final header = _attachmentHeader(r, i + 1, r.attachments.length);
      if (!isImageAttachment(a)) {
        doc.addPage(
          _notePage(
            header,
            'PDF attachment "${a.file}" (${a.kind.label}): see the original '
            'file.',
          ),
        );
      } else {
        final bytes = await loadAttachment(r, a);
        pw.ImageProvider? image;
        if (bytes != null) {
          try {
            image = pw.MemoryImage(bytes);
          } on Object {
            image = null;
          }
        }
        doc.addPage(
          image == null
              ? _notePage(
                  header,
                  bytes == null
                      ? 'The file "${a.file}" is missing.'
                      : 'The image "${a.file}" could not be read.',
                )
              : _imagePage(header, image),
        );
      }
      onProgress?.call(++done, total);
    }
  }
  return doc;
}

String _money(int cents) => NumberFormat.simpleCurrency(
  locale: 'en_US',
  name: 'USD',
).format(cents / 100);

String _attachmentHeader(Receipt r, int n, int of) {
  final parts = [
    formatIsoDate(r.serviceDate),
    if (r.provider.trim().isNotEmpty) r.provider.trim(),
    _money(r.amountCents),
  ];
  final page = of > 1 ? '   ($n of $of)' : '';
  return '${parts.join('  -  ')}$page';
}

pw.Widget _headerLine(String text) => pw.Container(
  padding: const pw.EdgeInsets.only(bottom: 6),
  margin: const pw.EdgeInsets.only(bottom: 12),
  decoration: const pw.BoxDecoration(
    border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey600)),
  ),
  child: pw.Text(
    text,
    style: const pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
  ),
);

pw.Page _imagePage(String header, pw.ImageProvider image) => pw.Page(
  pageFormat: PdfPageFormat.letter,
  margin: const pw.EdgeInsets.all(36),
  build: (context) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      _headerLine(header),
      pw.Expanded(child: pw.Center(child: pw.Image(image))),
    ],
  ),
);

pw.Page _notePage(String header, String note) => pw.Page(
  pageFormat: PdfPageFormat.letter,
  margin: const pw.EdgeInsets.all(36),
  build: (context) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      _headerLine(header),
      pw.SizedBox(height: 24),
      pw.Text(note, style: const pw.TextStyle(fontSize: 12)),
    ],
  ),
);

pw.MultiPage _summaryPage(
  List<Receipt> receipts, {
  required Map<String, String> categoryLabels,
  required String title,
  required String? subtitle,
  required DateTime generatedAt,
}) {
  var totalCents = 0;
  var outstandingCents = 0;
  var reimbursedCents = 0;
  for (final r in receipts) {
    totalCents += r.amountCents;
    if (r.status.isOutstanding) outstandingCents += r.amountCents;
    if (r.status == ReimbursementStatus.reimbursed) {
      reimbursedCents += r.amountCents;
    }
  }

  const amountColumn = 4;
  const small = pw.TextStyle(fontSize: 9);
  return pw.MultiPage(
    pageFormat: PdfPageFormat.letter,
    margin: const pw.EdgeInsets.all(36),
    footer: (context) => pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Text(
        'Page ${context.pageNumber} of ${context.pagesCount}',
        style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
      ),
    ),
    build: (context) => [
      pw.Text(
        title,
        style: const pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
      ),
      pw.SizedBox(height: 4),
      pw.Text(
        [
          ?subtitle,
          '${receipts.length} receipt${receipts.length == 1 ? '' : 's'}',
          'generated ${formatIsoDate(generatedAt)}',
        ].join('  -  '),
        style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
      ),
      pw.SizedBox(height: 16),
      pw.TableHelper.fromTextArray(
        headers: pdfSummaryHeader,
        data: [
          for (final r in receipts)
            [
              formatIsoDate(r.serviceDate),
              r.provider,
              r.description,
              categoryLabels[r.category] ?? r.category,
              _money(r.amountCents),
              r.status.label,
            ],
        ],
        headerStyle: const pw.TextStyle(
          fontSize: 9,
          fontWeight: pw.FontWeight.bold,
        ),
        cellStyle: small,
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
        cellAlignments: {amountColumn: pw.Alignment.centerRight},
        columnWidths: {
          0: const pw.FixedColumnWidth(62),
          1: const pw.FlexColumnWidth(3),
          2: const pw.FlexColumnWidth(4),
          3: const pw.FlexColumnWidth(2),
          4: const pw.FixedColumnWidth(64),
          5: const pw.FixedColumnWidth(72),
        },
        border: const pw.TableBorder(
          horizontalInside: pw.BorderSide(color: PdfColors.grey400, width: 0.5),
          bottom: pw.BorderSide(color: PdfColors.grey600),
        ),
      ),
      pw.SizedBox(height: 12),
      pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Table(
          children: [
            _totalRow('Total', totalCents, bold: true),
            _totalRow('Outstanding', outstandingCents),
            _totalRow('Reimbursed', reimbursedCents),
          ],
        ),
      ),
    ],
  );
}

pw.TableRow _totalRow(String label, int cents, {bool bold = false}) {
  final style = pw.TextStyle(
    fontSize: 10,
    fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
  );
  return pw.TableRow(
    children: [
      pw.Padding(
        padding: const pw.EdgeInsets.only(right: 16, bottom: 2),
        child: pw.Text(label, style: style),
      ),
      pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 2),
        child: pw.Text(
          _money(cents),
          style: style,
          textAlign: pw.TextAlign.right,
        ),
      ),
    ],
  );
}
