import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/export/builders/csv_builder.dart';
import 'package:rxstash/features/export/builders/export_common.dart';

/// Name of the CSV summary inside the export ZIP.
const String zipCsvName = 'receipts.csv';

/// Name of the full-data JSON inside the export ZIP.
const String zipJsonName = 'receipts.json';

/// Folder inside the export ZIP holding the attachments.
const String zipImagesDir = 'images';

/// One attachment to copy into the ZIP.
typedef ZipAttachmentEntry = ({
  Receipt receipt,
  Attachment attachment,
  String entryName,
  String sourcePath,
});

/// Where each attachment goes in the ZIP, receipts oldest first and
/// attachments in their order: `images/<date>_<provider>_<id>_<n>.<ext>`.
/// Names are unique (a `-2`, `-3`... suffix on the rare clash).
///
/// [sourcePathFor] gives the stored file of an attachment.
List<ZipAttachmentEntry> planZipAttachments(
  Iterable<Receipt> receipts, {
  required String Function(Receipt, Attachment) sourcePathFor,
}) {
  final used = <String>{};
  final plan = <ZipAttachmentEntry>[];
  for (final r in sortReceiptsForExport(receipts)) {
    for (final (i, a) in r.attachments.indexed) {
      var name = attachmentExportName(r, a, i + 1);
      if (!used.add(name.toLowerCase())) {
        final dot = name.lastIndexOf('.');
        final stem = name.substring(0, dot);
        final ext = name.substring(dot);
        var k = 2;
        while (!used.add('$stem-$k$ext'.toLowerCase())) {
          k++;
        }
        name = '$stem-$k$ext';
      }
      plan.add((
        receipt: r,
        attachment: a,
        entryName: '$zipImagesDir/$name',
        sourcePath: sourcePathFor(r, a),
      ));
    }
  }
  return plan;
}

/// What [buildZipExport] wrote.
class ZipExportResult {
  const new({required this.imageCount, required this.missingFiles});

  /// Attachments copied into the ZIP.
  final int imageCount;

  /// Attachments whose stored file was missing, as `<receipt id>/<file>`.
  final List<String> missingFiles;
}

/// Writes the export ZIP to [outputPath]: `receipts.csv`, `receipts.json`
/// (each receipt in the receipt.json shape, as a list) and every attachment
/// under `images/`.
///
/// Attachments are streamed from disk into the ZIP, stored without
/// recompression (JPEG and PDF are compressed already), so memory stays
/// flat however large the export is. Missing files are skipped and listed
/// in the result; the CSV only names files that are in the ZIP.
///
/// Throws [ExportCancelledException] (and deletes the partial file) if
/// [isCancelled] turns true.
Future<ZipExportResult> buildZipExport({
  required List<Receipt> receipts,
  required Map<String, String> categoryLabels,
  required String Function(Receipt, Attachment) sourcePathFor,
  required String outputPath,
  ExportProgressCallback? onProgress,
  CancelCheck? isCancelled,
}) async {
  final sorted = sortReceiptsForExport(receipts);
  final plan = planZipAttachments(sorted, sourcePathFor: sourcePathFor);
  final present = <ZipAttachmentEntry>[];
  final missing = <String>[];
  for (final entry in plan) {
    if (File(entry.sourcePath).existsSync()) {
      present.add(entry);
    } else {
      missing.add('${entry.receipt.id}/${entry.attachment.file}');
    }
  }

  final names = <String, List<String>>{
    for (final r in sorted) r.id: <String>[],
  };
  for (final entry in present) {
    names[entry.receipt.id]!.add(entry.entryName);
  }

  final total = present.length + 1;
  onProgress?.call(0, total);

  final encoder = ZipFileEncoder()..create(outputPath);
  var closed = false;
  try {
    encoder
      ..addArchiveFile(
        ArchiveFile.bytes(
          zipCsvName,
          csvBytes(
            buildReceiptsCsv(
              sorted,
              categoryLabels: categoryLabels,
              attachmentNames: names,
            ),
          ),
        ),
      )
      ..addArchiveFile(
        ArchiveFile.bytes(
          zipJsonName,
          utf8.encode(
            const JsonEncoder.withIndent('  ')
                .convert([for (final r in sorted) r.toJson()]),
          ),
        ),
      );
    onProgress?.call(1, total);

    for (final (i, entry) in present.indexed) {
      await exportCheckpoint(isCancelled);
      await encoder.addFile(
        File(entry.sourcePath),
        entry.entryName,
        ZipFileEncoder.store,
      );
      onProgress?.call(i + 2, total);
    }
    await encoder.close();
    closed = true;
  } on Object {
    if (!closed) {
      try {
        await encoder.close();
      } on Object {
        // Already failing; the partial file is deleted below.
      }
    }
    final out = File(outputPath);
    if (out.existsSync()) await out.delete();
    rethrow;
  }

  return ZipExportResult(imageCount: present.length, missingFiles: missing);
}
