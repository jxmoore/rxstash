import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/receipts/edit/suggestion_images.dart';

import '../../../test_temp.dart';

void main() {
  late Directory temp;
  late ImageStore store;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('rxstash_sugimg_');
    store = ImageStore(temp);
  });
  tearDown(() => deleteTempDir(temp));

  test('images as stored, PDF pages rendered, at most three pages', () async {
    final asked = <int>[];
    final source = StoreSuggestionImageSource(
      () async => store,
      rasterizer: (pdf, maxPages) async {
        asked.add(maxPages);
        return [
          for (var i = 0; i < 5; i++) Uint8List.fromList([i]),
        ];
      },
    );
    final dir = Directory(p.join(temp.path, 'R1'))..createSync();
    File(p.join(dir.path, 'doc_1.pdf')).writeAsBytesSync([1]);

    final images = await source.prepare('R1', const [
      Attachment(file: 'img_1.jpg', mime: 'image/jpeg'),
      Attachment(file: 'doc_1.pdf', mime: 'application/pdf'),
      Attachment(file: 'img_2.jpg', mime: 'image/jpeg'),
    ]);

    expect(asked, [2]);
    expect(images.paths, hasLength(maxSuggestionPages));
    expect(images.paths.first, p.join(dir.path, 'img_1.jpg'));
    final rendered = images.paths.skip(1).map(File.new).toList();
    expect(rendered.every((f) => f.existsSync()), isTrue);
    expect(rendered.first.readAsBytesSync(), [0]);

    await images.dispose();
    expect(rendered.any((f) => f.existsSync()), isFalse);
    expect(images.tempDir!.existsSync(), isFalse);
  });

  test('unreadable PDFs are skipped', () async {
    final source = StoreSuggestionImageSource(
      () async => store,
      rasterizer: (pdf, maxPages) async => throw StateError('no pdfium'),
    );
    final images = await source.prepare('R2', const [
      Attachment(file: 'doc_1.pdf', mime: 'application/pdf'),
      Attachment(file: 'img_1.jpg', mime: 'image/jpeg'),
    ]);
    expect(images.paths, [p.join(temp.path, 'R2', 'img_1.jpg')]);
    expect(images.tempDir, isNull);
  });
}
