import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:pdf/widgets.dart' as pw;
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/export/builders/csv_builder.dart';
import 'package:rxstash/features/export/builders/export_common.dart';
import 'package:rxstash/features/export/builders/pdf_builder.dart';
import 'package:rxstash/features/export/builders/zip_builder.dart';
import 'package:rxstash/features/export/export_scope.dart';

/// Everything an export needs, as plain data so it can be sent to a
/// background isolate.
class ExportJob {
  const new({
    required this.format,
    required this.receipts,
    required this.categoryLabels,
    required this.imageBaseDir,
    required this.outputDir,
    required this.fileStem,
    this.title = 'RxStash receipts',
    this.subtitle,
    this.fontPath,
  });

  final ExportFormat format;

  /// The receipts to export (any order; builders sort them).
  final List<Receipt> receipts;

  /// Category id to label.
  final Map<String, String> categoryLabels;

  /// The [ImageStore] base folder.
  final String imageBaseDir;

  /// Folder to write the export file to.
  final String outputDir;

  /// File name without extension, e.g. `rxstash-2026`.
  final String fileStem;

  /// PDF title and subtitle.
  final String title;
  final String? subtitle;

  /// A TrueType font for the PDF, if one is available.
  final String? fontPath;

  String get fileName =>
      sanitizeFileName('$fileStem.${format.extension}', fallback: 'export');

  String get outputPath => p.join(outputDir, fileName);
}

/// Progress of a running export: [done] of [total] steps.
class ExportProgress {
  const new(this.done, this.total);

  final int done;
  final int total;

  double get fraction => total <= 0 ? 0 : (done / total).clamp(0, 1);
}

/// A finished export file.
class ExportResult {
  const new({
    required this.path,
    required this.fileName,
    required this.mime,
    required this.sizeBytes,
    this.missingFiles = const [],
  });

  final String path;
  final String fileName;
  final String mime;
  final int sizeBytes;

  /// Attachments whose stored file was missing (`<receipt id>/<file>`).
  final List<String> missingFiles;
}

/// Thrown when an export fails for a reason other than cancelling.
class ExportFailedException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => 'Export failed: $message';
}

/// Runs [job] in the current isolate. The isolate export runner calls this
/// on a background isolate.
Future<ExportResult> runExportJob(
  ExportJob job, {
  ExportProgressCallback? onProgress,
  CancelCheck? isCancelled,
}) async {
  final store = ImageStore(Directory(job.imageBaseDir));
  String pathFor(Receipt r, Attachment a) => store.fileFor(r.id, a).path;
  final output = File(job.outputPath);
  await output.parent.create(recursive: true);

  var missing = const <String>[];
  switch (job.format) {
    case ExportFormat.csv:
      onProgress?.call(0, 1);
      await exportCheckpoint(isCancelled);
      await output.writeAsBytes(
        csvBytes(
          buildReceiptsCsv(job.receipts, categoryLabels: job.categoryLabels),
        ),
        flush: true,
      );
      onProgress?.call(1, 1);
    case ExportFormat.zip:
      final result = await buildZipExport(
        receipts: job.receipts,
        categoryLabels: job.categoryLabels,
        sourcePathFor: pathFor,
        outputPath: output.path,
        onProgress: onProgress,
        isCancelled: isCancelled,
      );
      missing = result.missingFiles;
    case ExportFormat.pdf:
      final missingPdf = <String>[];
      final doc = await buildPdfBundle(
        receipts: job.receipts,
        categoryLabels: job.categoryLabels,
        title: job.title,
        subtitle: job.subtitle,
        font: _loadFont(job.fontPath),
        onProgress: onProgress,
        isCancelled: isCancelled,
        loadAttachment: (r, a) async {
          final file = File(pathFor(r, a));
          if (file.existsSync()) return await file.readAsBytes();
          missingPdf.add('${r.id}/${a.file}');
          return null;
        },
      );
      await exportCheckpoint(isCancelled);
      await output.writeAsBytes(await doc.save(), flush: true);
      missing = missingPdf;
  }

  return ExportResult(
    path: output.path,
    fileName: job.fileName,
    mime: job.format.mime,
    sizeBytes: await output.length(),
    missingFiles: missing,
  );
}

pw.Font? _loadFont(String? path) {
  if (path == null) return null;
  try {
    final bytes = File(path).readAsBytesSync();
    return pw.Font.ttf(ByteData.sublistView(bytes));
  } on Object {
    return null;
  }
}

/// A system TrueType font the PDF can use for non-Latin-1 text, or null.
///
/// Only Windows' Arial for now: Android's system fonts are variable fonts,
/// which the pdf package does not embed reliably, so Android uses the
/// built-in Helvetica (Latin-1 only).
String? findSystemPdfFont() {
  final windir = Platform.environment['WINDIR'] ?? r'C:\Windows';
  final candidates = [p.join(windir, 'Fonts', 'arial.ttf')];
  for (final path in candidates) {
    try {
      if (File(path).existsSync()) return path;
    } on Object {
      // Not readable here; try the next.
    }
  }
  return null;
}
