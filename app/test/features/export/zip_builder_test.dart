import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/export/builders/export_common.dart';
import 'package:rxstash/features/export/builders/zip_builder.dart';

import '../../data/fixtures.dart';
import '../../test_temp.dart';
import 'export_test_data.dart';

final _labels = {for (final c in defaultCategories) c.id: c.label};

void main() {
  late Directory base;
  late Directory out;

  setUp(() {
    base = tempDir('rxstash_zip_src');
    out = tempDir('rxstash_zip_out');
  });

  tearDown(() {
    deleteTempDir(base);
    deleteTempDir(out);
  });

  String sourceFor(Receipt r, Attachment a) => p.join(base.path, r.id, a.file);

  Future<(Archive, ZipExportResult)> build(
    List<Receipt> receipts, {
    CancelCheck? isCancelled,
    List<(int, int)>? progress,
  }) async {
    final path = p.join(out.path, 'export.zip');
    final result = await buildZipExport(
      receipts: receipts,
      categoryLabels: _labels,
      sourcePathFor: sourceFor,
      outputPath: path,
      isCancelled: isCancelled,
      onProgress: progress == null ? null : (d, t) => progress.add((d, t)),
    );
    final archive = ZipDecoder().decodeBytes(File(path).readAsBytesSync());
    return (archive, result);
  }

  test('contains the CSV, the JSON and the attachments', () async {
    final a = receipt(
      '01JG000000000000000000AAAAAA',
      provider: 'Walgreens',
      serviceDate: DateTime.utc(2026, 3, 4),
    ).copyWith(attachments: const [jpg1, pdf1]);
    final b = receipt(
      '01JG000000000000000000BBBBBB',
      provider: 'Bright Smiles',
      serviceDate: DateTime.utc(2026, 1, 2),
      amountCents: 10000,
    ).copyWith(attachments: const [jpg1]);
    final jpegA = tinyJpeg();
    final jpegB = tinyJpeg(shade: 10);
    writeStored(base, a.id, 'img_1.jpg', jpegA);
    writeStored(base, a.id, 'doc_1.pdf', fakePdf);
    writeStored(base, b.id, 'img_1.jpg', jpegB);

    final progress = <(int, int)>[];
    final (archive, result) = await build([a, b], progress: progress);

    expect(
      [for (final f in archive.files) f.name],
      [
        'receipts.csv',
        'receipts.json',
        'images/2026-01-02_bright-smiles_bbbbbb_1.jpg',
        'images/2026-03-04_walgreens_aaaaaa_1.jpg',
        'images/2026-03-04_walgreens_aaaaaa_2.pdf',
      ],
    );
    expect(result.imageCount, 3);
    expect(result.missingFiles, isEmpty);
    expect(
      archive
          .findFile('images/2026-01-02_bright-smiles_bbbbbb_1.jpg')!
          .readBytes(),
      jpegB,
    );
    expect(
      archive.findFile('images/2026-03-04_walgreens_aaaaaa_1.jpg')!.readBytes(),
      jpegA,
    );
    expect(
      archive.findFile('images/2026-03-04_walgreens_aaaaaa_2.pdf')!.readBytes(),
      fakePdf,
    );

    final csvRaw = archive.findFile('receipts.csv')!.readBytes()!;
    expect(csvRaw.take(3), [0xEF, 0xBB, 0xBF]);
    // utf8.decode drops the BOM.
    final rows = Csv(autoDetect: false).decode(utf8.decode(csvRaw));
    expect(rows, hasLength(3));
    expect(rows[1][0], b.id);
    expect(rows[1][5], '100.00');
    expect(rows[1].last, 'images/2026-01-02_bright-smiles_bbbbbb_1.jpg');
    expect(
      rows[2].last,
      'images/2026-03-04_walgreens_aaaaaa_1.jpg;'
      'images/2026-03-04_walgreens_aaaaaa_2.pdf',
    );

    final json = jsonDecode(
      utf8.decode(archive.findFile('receipts.json')!.readBytes()!),
    ) as List<Object?>;
    final decoded = [
      for (final e in json) Receipt.fromJson(e! as Map<String, Object?>),
    ];
    expect(decoded, [b, a]);

    expect(progress.first, (0, 4));
    expect(progress.last, (4, 4));
  });

  test('sanitizes names for Windows and keeps them unique', () async {
    final r =
        receipt(
          'id-with/slash:XY',
          provider: 'CON',
          serviceDate: DateTime.utc(2026, 5, 6),
        ).copyWith(
          attachments: const [
            Attachment(file: 'weird name?.JPEG', mime: 'image/jpeg'),
          ],
        );
    final plan = planZipAttachments([r], sourcePathFor: (_, _) => 'x');
    final name = plan.single.entryName;
    expect(name, 'images/2026-05-06_con_lashxy_1.jpeg');
    expect(p.basename(name), isNot(matches(RegExp(r'[<>:"/\\|?*]'))));

    // Two receipts whose ids share their tail and date and provider.
    final x = receipt(
      'aaaa123456',
      serviceDate: DateTime.utc(2026),
    ).copyWith(attachments: const [jpg1]);
    final y = receipt(
      'bbbb123456',
      serviceDate: DateTime.utc(2026),
    ).copyWith(attachments: const [jpg1]);
    final names = [
      for (final e in planZipAttachments([x, y], sourcePathFor: (_, _) => ''))
        e.entryName,
    ];
    expect(names, [
      'images/2026-01-01_walgreens_123456_1.jpg',
      'images/2026-01-01_walgreens_123456_1-2.jpg',
    ]);
  });

  test('skips and reports missing files', () async {
    final r = receipt('r1').copyWith(attachments: const [jpg1, jpg2]);
    writeStored(base, r.id, 'img_2.jpg', tinyJpeg());

    final (archive, result) = await build([r]);

    expect(result.missingFiles, ['r1/img_1.jpg']);
    expect(result.imageCount, 1);
    expect(
      [for (final f in archive.files) f.name]
          .where((n) => n.startsWith('images/')),
      ['images/2026-11-03_walgreens_r1_2.jpg'],
    );
    final csvText = utf8.decode(archive.findFile('receipts.csv')!.readBytes()!);
    expect(csvText, isNot(contains('_1.jpg')));
  });

  test('an empty export still has the CSV and JSON', () async {
    final (archive, _) = await build(const []);
    expect(
      [for (final f in archive.files) f.name],
      ['receipts.csv', 'receipts.json'],
    );
  });

  test('cancelling deletes the partial file', () async {
    final r = receipt('r1').copyWith(attachments: const [jpg1]);
    writeStored(base, r.id, 'img_1.jpg', tinyJpeg());
    final path = p.join(out.path, 'export.zip');

    await expectLater(
      buildZipExport(
        receipts: [r],
        categoryLabels: _labels,
        sourcePathFor: sourceFor,
        outputPath: path,
        isCancelled: () => true,
      ),
      throwsA(isA<ExportCancelledException>()),
    );
    expect(File(path).existsSync(), isFalse);
  });
}
