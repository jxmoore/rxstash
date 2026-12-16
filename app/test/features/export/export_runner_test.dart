import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/export/builders/export_common.dart';
import 'package:rxstash/features/export/export_job.dart';
import 'package:rxstash/features/export/export_runner.dart';
import 'package:rxstash/features/export/export_scope.dart';

import '../../data/fixtures.dart';
import '../../test_temp.dart';
import 'export_test_data.dart';

final Map<String, String> _labels = {
  for (final c in defaultCategories) c.id: c.label,
};

void main() {
  late Directory base;
  late Directory out;

  setUp(() {
    base = tempDir('rxstash_run_src');
    out = tempDir('rxstash_run_out');
  });

  tearDown(() {
    deleteTempDir(base);
    deleteTempDir(out);
  });

  List<Receipt> seed(int n) {
    final receipts = <Receipt>[];
    for (var i = 0; i < n; i++) {
      final r = receipt('r${i.toString().padLeft(4, '0')}')
          .copyWith(attachments: const [jpg1]);
      writeStored(base, r.id, 'img_1.jpg', tinyJpeg());
      receipts.add(r);
    }
    return receipts;
  }

  ExportJob job(ExportFormat format, List<Receipt> receipts) => ExportJob(
    format: format,
    receipts: receipts,
    categoryLabels: _labels,
    imageBaseDir: base.path,
    outputDir: out.path,
    fileStem: 'rxstash-2026',
  );

  test('the isolate runner builds a ZIP and reports progress', () async {
    final task = const IsolateExportRunner().start(
      job(ExportFormat.zip, seed(3)),
    );
    final progress = <ExportProgress>[];
    task.progress.listen(progress.add);
    final result = await task.result;

    expect(result.fileName, 'rxstash-2026.zip');
    expect(result.mime, 'application/zip');
    final bytes = File(result.path).readAsBytesSync();
    expect(result.sizeBytes, bytes.length);
    expect(ZipDecoder().decodeBytes(bytes).files, hasLength(5));
    expect(progress.last.done, progress.last.total);
  });

  test('the isolate runner can be cancelled', () async {
    final j = job(ExportFormat.zip, seed(200));
    final task = const IsolateExportRunner().start(j)..cancel();
    await expectLater(task.result, throwsA(isA<ExportCancelledException>()));
    expect(File(j.outputPath).existsSync(), isFalse);
  });

  test('the isolate runner reports failures', () async {
    final j = ExportJob(
      format: ExportFormat.csv,
      receipts: const [],
      categoryLabels: _labels,
      imageBaseDir: base.path,
      // A file where the output folder should be.
      outputDir: (File('${out.path}/blocker')..writeAsStringSync('x')).path,
      fileStem: 'x',
    );
    await expectLater(
      const IsolateExportRunner().start(j).result,
      throwsA(isA<ExportFailedException>()),
    );
  });

  test('CSV and PDF jobs', () async {
    final receipts = seed(2);
    final csv = await const InlineExportRunner()
        .start(job(ExportFormat.csv, receipts))
        .result;
    expect(csv.fileName, 'rxstash-2026.csv');
    expect(File(csv.path).readAsBytesSync().take(3), [0xEF, 0xBB, 0xBF]);

    final pdf = await const InlineExportRunner()
        .start(
          job(ExportFormat.pdf, [
            ...receipts,
            receipt('gone').copyWith(attachments: const [jpg1]),
          ]),
        )
        .result;
    expect(pdf.fileName, 'rxstash-2026.pdf');
    expect(pdf.missingFiles, ['gone/img_1.jpg']);
    expect(
      String.fromCharCodes(File(pdf.path).readAsBytesSync().take(5)),
      '%PDF-',
    );
  });

  test('the PDF can use a TrueType font', () async {
    final font = findSystemPdfFont();
    if (font == null) {
      markTestSkipped('No system font here');
      return;
    }
    final j = ExportJob(
      format: ExportFormat.pdf,
      receipts: [receipt('a', provider: 'Pharmacie Élan – Zoë’s')],
      categoryLabels: _labels,
      imageBaseDir: base.path,
      outputDir: out.path,
      fileStem: 'font',
      fontPath: font,
    );
    final result = await const InlineExportRunner().start(j).result;
    expect(result.sizeBytes, greaterThan(0));
  });
}
