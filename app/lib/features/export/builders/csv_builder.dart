import 'dart:convert';
import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/export/builders/export_common.dart';

/// Header row of the receipts CSV (#36).
const List<String> receiptCsvHeader = [
  'ID',
  'Service date',
  'Provider',
  'Description',
  'Category',
  'Amount',
  'Status',
  'Reimbursed date',
  'Reimbursed amount',
  'Payment method',
  'Tags',
  'Notes',
  'Attachments',
];

/// The receipts CSV as text: a UTF-8 byte order mark (so Excel reads it as
/// UTF-8), a header row, then one row per receipt, oldest first. Quoting
/// and line endings (CRLF) follow RFC 4180.
///
/// [categoryLabels] maps category ids to labels; unknown ids are written
/// as-is. [attachmentNames] gives the file names to list per receipt id
/// (e.g. the names inside a ZIP); receipts not in it list their stored
/// file names.
String buildReceiptsCsv(
  Iterable<Receipt> receipts, {
  required Map<String, String> categoryLabels,
  Map<String, List<String>> attachmentNames = const {},
}) {
  final rows = <List<String>>[
    receiptCsvHeader,
    for (final r in sortReceiptsForExport(receipts))
      [
        r.id,
        formatIsoDate(r.serviceDate),
        r.provider,
        r.description,
        categoryLabels[r.category] ?? r.category,
        formatDollars(r.amountCents),
        r.status.label,
        if (r.reimbursedDate case final d?) formatIsoDate(d) else '',
        if (r.reimbursedAmountCents case final c?) formatDollars(c) else '',
        r.paymentMethod.label,
        r.tags.join(';'),
        r.notes,
        (attachmentNames[r.id] ?? [for (final a in r.attachments) a.file]).join(
          ';',
        ),
      ],
  ];
  // RFC 4180 ends every record, the last included, with CRLF.
  return '${Csv(addBom: true).encode(rows)}\r\n';
}

/// [csv] as UTF-8 bytes (the BOM included).
Uint8List csvBytes(String csv) => utf8.encode(csv);
