import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/domain/enums.dart';

const _id = '01JF3K0000000000000000000A';

Uint8List jpeg(int width, int height) {
  final image = img.Image(width: width, height: height);
  for (final pixel in image) {
    pixel.setRgb(pixel.x * 255 ~/ width, pixel.y * 255 ~/ height, 128);
  }
  return img.encodeJpg(image, quality: 90);
}

Uint8List pngBytes(int width, int height) =>
    img.encodePng(img.Image(width: width, height: height, numChannels: 4));

final Uint8List pdfBytes = Uint8List.fromList(
  utf8.encode('%PDF-1.4\n1 0 obj << >> endobj\ntrailer << >>\n%%EOF\n'),
);

void main() {
  late Directory temp;
  late ImageStore store;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('rxstash_image_store_');
    store = ImageStore(temp);
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  img.Image readStored(String name) =>
      img.decodeJpg(File(p.join(temp.path, _id, name)).readAsBytesSync())!;

  test('large image is shrunk to 2000 px on the long edge', () async {
    final a = await store.addAttachment(
      receiptId: _id,
      bytes: jpeg(2400, 3200),
      originalName: 'IMG_0001.JPG',
    );
    expect(a.file, 'img_1.jpg');
    expect(a.mime, 'image/jpeg');
    expect(a.kind, AttachmentKind.receipt);
    final stored = readStored(a.file);
    expect(stored.height, maxImageLongEdge);
    expect(stored.width, 1500);
  });

  test('small image is not upscaled and is re-encoded as JPEG', () async {
    final a = await store.addAttachment(
      receiptId: _id,
      bytes: pngBytes(300, 200),
      originalName: 'scan.png',
    );
    expect(a.file, 'img_1.jpg');
    final stored = readStored(a.file);
    expect(stored.width, 300);
    expect(stored.height, 200);
  });

  test('numbering increments and keepOriginal stores the original', () async {
    final first = await store.addAttachment(
      receiptId: _id,
      bytes: jpeg(100, 100),
      originalName: 'a.jpg',
    );
    final original = pngBytes(120, 80);
    final second = await store.addAttachment(
      receiptId: _id,
      bytes: original,
      originalName: 'b.PNG',
      keepOriginal: true,
    );
    expect(first.file, 'img_1.jpg');
    expect(second.file, 'img_2.jpg');

    final orig = File(p.join(temp.path, _id, 'orig_2.png'));
    expect(orig.existsSync(), isTrue);
    expect(orig.readAsBytesSync(), original);
    expect(File(p.join(temp.path, _id, 'orig_1.jpg')).existsSync(), isFalse);
  });

  test('concurrent adds get distinct numbers', () async {
    final results = await Future.wait([
      for (var i = 0; i < 3; i++)
        store.addAttachment(
          receiptId: _id,
          bytes: jpeg(50, 50),
          originalName: '$i.jpg',
        ),
    ]);
    expect(results.map((a) => a.file).toSet(), {
      'img_1.jpg',
      'img_2.jpg',
      'img_3.jpg',
    });
  });

  test('PDFs are stored as-is without thumbnail or phash', () async {
    final a = await store.addAttachment(
      receiptId: _id,
      bytes: pdfBytes,
      originalName: 'eob.pdf',
      kind: AttachmentKind.eob,
    );
    expect(a.file, 'doc_1.pdf');
    expect(a.mime, 'application/pdf');
    expect(a.kind, AttachmentKind.eob);
    expect(a.phash, isNull);
    expect(store.fileFor(_id, a).readAsBytesSync(), pdfBytes);
    expect(store.thumbnailFor(_id, a), isNull);
  });

  test('PDF detection uses magic bytes, not the name', () async {
    final a = await store.addAttachment(
      receiptId: _id,
      bytes: pdfBytes,
      originalName: 'download.bin',
    );
    expect(a.mime, 'application/pdf');
    expect(isPdf(pdfBytes), isTrue);
    expect(isPdf(jpeg(10, 10)), isFalse);
  });

  test('unsupported bytes throw', () async {
    await expectLater(
      store.addAttachment(
        receiptId: _id,
        bytes: Uint8List.fromList(utf8.encode('hello world')),
        originalName: 'photo.heic',
      ),
      throwsA(isA<UnsupportedAttachmentException>()),
    );
  });

  test('thumbnail exists and is about 400 px', () async {
    final a = await store.addAttachment(
      receiptId: _id,
      bytes: jpeg(1200, 900),
      originalName: 'a.jpg',
    );
    final thumb = store.thumbnailFor(_id, a);
    expect(thumb, isNotNull);
    expect(
      thumb!.path,
      p.join(temp.path, _id, thumbnailDirName, 'img_1.jpg.jpg'),
    );
    final decoded = img.decodeJpg(thumb.readAsBytesSync())!;
    expect(decoded.width, thumbnailLongEdge);
    expect(decoded.height, 300);
  });

  test('phash is set for images', () async {
    final a = await store.addAttachment(
      receiptId: _id,
      bytes: jpeg(400, 300),
      originalName: 'a.jpg',
    );
    expect(a.phash, matches(RegExp(r'^[0-9a-f]{16}$')));
  });

  test('EXIF orientation is applied', () async {
    final image = img.Image(width: 400, height: 200);
    image.exif.imageIfd.orientation = 6; // rotate 90° clockwise
    final a = await store.addAttachment(
      receiptId: _id,
      bytes: img.encodeJpg(image),
      originalName: 'rotated.jpg',
    );
    final stored = readStored(a.file);
    expect(stored.width, 200);
    expect(stored.height, 400);
  });

  test('deleteAttachment removes file, thumbnail and original', () async {
    final keep = await store.addAttachment(
      receiptId: _id,
      bytes: jpeg(100, 100),
      originalName: 'a.jpg',
    );
    final gone = await store.addAttachment(
      receiptId: _id,
      bytes: jpeg(100, 100),
      originalName: 'b.jpg',
      keepOriginal: true,
    );
    final thumb = store.thumbnailFor(_id, gone)!;

    await store.deleteAttachment(_id, gone);

    expect(store.fileFor(_id, gone).existsSync(), isFalse);
    expect(thumb.existsSync(), isFalse);
    expect(File(p.join(temp.path, _id, 'orig_2.jpg')).existsSync(), isFalse);
    expect(store.fileFor(_id, keep).existsSync(), isTrue);
    expect(store.thumbnailFor(_id, keep), isNotNull);

    // The freed number is reused.
    final next = await store.addAttachment(
      receiptId: _id,
      bytes: jpeg(100, 100),
      originalName: 'c.jpg',
    );
    expect(next.file, 'img_2.jpg');
  });

  test('deleteReceiptFiles removes the receipt folder', () async {
    await store.addAttachment(
      receiptId: _id,
      bytes: jpeg(100, 100),
      originalName: 'a.jpg',
    );
    expect(Directory(p.join(temp.path, _id)).existsSync(), isTrue);
    await store.deleteReceiptFiles(_id);
    expect(Directory(p.join(temp.path, _id)).existsSync(), isFalse);
    // Deleting again is a no-op.
    await store.deleteReceiptFiles(_id);
  });

  test('rejects ids that escape the base folder', () {
    expect(() => store.receiptDir('../x'), throwsArgumentError);
    expect(() => store.receiptDir('..'), throwsArgumentError);
  });

  test('imageStoreProvider can be overridden', () async {
    final container = ProviderContainer(
      overrides: [imageStoreProvider.overrideWith((ref) async => store)],
    );
    addTearDown(container.dispose);
    expect(await container.read(imageStoreProvider.future), same(store));
  });
}
