import 'dart:isolate';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Everything the packet PDF shows, as plain data so it can be sent to a
/// background isolate (#55).
class PacketInput {
  const new({
    required this.date,
    required this.lines,
    this.reference,
    this.currency = 'USD',
  });

  /// The date printed on the cover (usually today).
  final DateTime date;

  /// Optional claim reference from the HSA provider.
  final String? reference;
  final String currency;

  /// One line per receipt, in packet order.
  final List<PacketLine> lines;

  int get totalCents => lines.fold(0, (sum, l) => sum + l.amountCents);
}

/// One receipt in the packet: a row on the cover and its pages after.
class PacketLine {
  const new({
    required this.serviceDate,
    required this.provider,
    required this.description,
    required this.category,
    required this.amountCents,
    this.pages = const [],
  });

  final DateTime serviceDate;
  final String provider;
  final String description;

  /// Category label (not id).
  final String category;
  final int amountCents;

  /// The receipt's attachments, one page each.
  final List<PacketPage> pages;
}

/// One attachment page: an encoded image (JPEG or PNG), or a note when
/// the attachment couldn't be turned into an image.
class PacketPage {
  const new({this.image, this.note});

  final Uint8List? image;

  /// Shown instead of the image, e.g. "doc_1.pdf could not be included".
  final String? note;
}

/// Builds the packet PDF in a background isolate.
Future<Uint8List> buildPacketPdfInIsolate(PacketInput input) =>
    Isolate.run(() => buildPacketPdf(input));

/// Builds the packet PDF: a cover sheet, then one page per attachment.
Future<Uint8List> buildPacketPdf(PacketInput input) =>
    buildPacketDocument(input).save();

/// The packet as a [pw.Document], before saving (tests count its pages).
pw.Document buildPacketDocument(PacketInput input) {
  final money = NumberFormat.simpleCurrency(
    locale: 'en_US',
    name: input.currency,
  );
  String cents(int c) => money.format(c / 100);
  final date = DateFormat.yMMMd();

  final doc = pw.Document(
    title: 'HSA reimbursement request',
    creator: 'RxStash',
  );
  const format = PdfPageFormat.letter;
  final reference = input.reference;

  doc.addPage(
    pw.MultiPage(
      pageFormat: format,
      margin: const pw.EdgeInsets.all(48),
      build: (context) => [
        pw.Text(
          'HSA reimbursement request',
          style: const pw.TextStyle(
            fontSize: 22,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.SizedBox(height: 8),
        pw.Text('Date: ${date.format(input.date)}'),
        if (reference != null && reference.isNotEmpty)
          pw.Text('Reference: ${_latin1(reference)}'),
        pw.Text(
          '${input.lines.length} '
          '${input.lines.length == 1 ? 'receipt' : 'receipts'}',
        ),
        pw.SizedBox(height: 16),
        pw.TableHelper.fromTextArray(
          headers: ['Date', 'Provider', 'Description', 'Category', 'Amount'],
          data: [
            for (final l in input.lines)
              [
                date.format(l.serviceDate),
                _latin1(l.provider),
                _latin1(l.description),
                _latin1(l.category),
                cents(l.amountCents),
              ],
          ],
          headerStyle: const pw.TextStyle(fontWeight: pw.FontWeight.bold),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
          cellStyle: const pw.TextStyle(fontSize: 10),
          headerAlignment: pw.Alignment.centerLeft,
          cellAlignments: {4: pw.Alignment.centerRight},
          headerAlignments: {4: pw.Alignment.centerRight},
          columnWidths: {
            0: const pw.FixedColumnWidth(72),
            1: const pw.FlexColumnWidth(2),
            2: const pw.FlexColumnWidth(3),
            3: const pw.FlexColumnWidth(1.5),
            4: const pw.FixedColumnWidth(72),
          },
        ),
        pw.SizedBox(height: 12),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Total: ${cents(input.totalCents)}',
            style: const pw.TextStyle(
              fontSize: 14,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
        ),
      ],
    ),
  );

  for (var i = 0; i < input.lines.length; i++) {
    final line = input.lines[i];
    for (var j = 0; j < line.pages.length; j++) {
      final page = line.pages[j];
      final caption = [
        'Receipt ${i + 1} of ${input.lines.length}',
        date.format(line.serviceDate),
        _latin1(line.provider),
        cents(line.amountCents),
        if (line.pages.length > 1) 'page ${j + 1} of ${line.pages.length}',
      ].join('  |  ');
      doc.addPage(
        pw.Page(
          pageFormat: format,
          margin: const pw.EdgeInsets.all(36),
          build: (context) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Text(caption, style: const pw.TextStyle(fontSize: 10)),
              pw.SizedBox(height: 8),
              pw.Expanded(child: _pageBody(page)),
            ],
          ),
        ),
      );
    }
  }
  return doc;
}

pw.Widget _pageBody(PacketPage page) {
  final bytes = page.image;
  if (bytes != null) {
    try {
      return pw.Center(child: pw.Image(pw.MemoryImage(bytes)));
    } on Object {
      // Fall through to the note.
    }
  }
  return pw.Center(
    child: pw.Text(
      _latin1(page.note ?? 'This attachment could not be included.'),
    ),
  );
}

/// Replaces characters the built-in PDF fonts can't draw with `?`.
String _latin1(String s) =>
    String.fromCharCodes(s.runes.map((c) => c <= 0xFF ? c : 0x3F));
