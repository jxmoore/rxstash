import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:rxstash/data/batch_repository.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/reimburse/packet/packet_builder.dart';
import 'package:rxstash/features/reimburse/packet/packet_service.dart';

import '../../data/fixtures.dart';
import '../../test_temp.dart';

Uint8List _jpeg({int width = 4, int height = 6}) => img.encodeJpg(
  img.Image(width: width, height: height)..clear(img.ColorRgb8(200, 30, 30)),
);

Uint8List _png() => img.encodePng(img.Image(width: 3, height: 3));

int _pages(PacketInput input) =>
    buildPacketDocument(input).document.pdfPageList.pages.length;

PacketLine _line({List<PacketPage> pages = const []}) => PacketLine(
  serviceDate: DateTime.utc(2026, 11, 3),
  provider: 'Walgreens',
  description: 'Amoxicillin',
  category: 'Pharmacy',
  amountCents: 2347,
  pages: pages,
);

void main() {
  group('buildPacketPdf', () {
    test('a cover page, then one page per attachment', () async {
      final input = PacketInput(
        date: DateTime.utc(2026, 12, 15),
        reference: 'CLM-1',
        lines: [
          _line(pages: [PacketPage(image: _jpeg())]),
          _line(
            pages: [
              PacketPage(image: _jpeg(width: 10, height: 2)),
              PacketPage(image: _png()),
            ],
          ),
          _line(),
        ],
      );
      expect(input.totalCents, 3 * 2347);
      expect(_pages(input), 1 + 3);

      final bytes = await buildPacketPdf(input);
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });

    test('a note page stands in for an attachment with no image', () {
      final input = PacketInput(
        date: DateTime.utc(2026, 12, 15),
        lines: [
          _line(pages: const [PacketPage(note: 'doc_1.pdf is missing.')]),
        ],
      );
      expect(_pages(input), 2);
    });

    test('a long cover table spills onto more pages', () {
      final input = PacketInput(
        date: DateTime.utc(2026, 12, 15),
        lines: [for (var i = 0; i < 80; i++) _line()],
      );
      expect(_pages(input), greaterThan(1));
    });

    test('tolerates characters the built-in fonts lack', () async {
      final input = PacketInput(
        date: DateTime.utc(2026, 12, 15),
        reference: 'Ref ✓',
        lines: [
          PacketLine(
            serviceDate: DateTime.utc(2026),
            provider: 'Clínica 東京',
            description: 'Visit – follow-up',
            category: 'Doctor',
            amountCents: 100,
          ),
        ],
      );
      expect(await buildPacketPdf(input), isNotEmpty);
    });

    test('builds in an isolate', () async {
      final bytes = await buildPacketPdfInIsolate(
        PacketInput(
          date: DateTime.utc(2026, 12, 15),
          lines: [
            _line(pages: [PacketPage(image: _jpeg())]),
          ],
        ),
      );
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    });
  });

  group('LocalPacketService', () {
    late AppDatabase db;
    late LocalReceiptRepository receipts;
    late LocalBatchRepository batches;
    late Directory temp;
    late ImageStore store;
    late Directory packets;

    setUp(() {
      db = memoryDatabase();
      receipts = LocalReceiptRepository(db);
      batches = LocalBatchRepository(db);
      temp = tempDir('rxstash_packet_');
      store = ImageStore(Directory(p.join(temp.path, 'receipts')));
      packets = Directory(p.join(temp.path, 'packets'));
    });

    tearDown(() async {
      await db.close();
      deleteTempDir(temp);
    });

    Future<Receipt> saveWith(String id, List<Uint8List> files) async {
      final attachments = <Attachment>[];
      for (final (i, bytes) in files.indexed) {
        attachments.add(
          await store.addAttachment(
            receiptId: id,
            bytes: bytes,
            originalName: 'file_$i',
          ),
        );
      }
      final r = receipt(id).copyWith(attachments: attachments);
      await receipts.save(r);
      return r;
    }

    test('saves packets/<batchId>.pdf and records it', () async {
      final a = await saveWith('a', [_jpeg(), _jpeg()]);
      final b = await saveWith('b', [_jpeg()]);
      // A PDF attachment, rasterized into two pages by the fake.
      final c = await saveWith('c', [
        Uint8List.fromList('%PDF-1.4 fake'.codeUnits),
      ]);
      final batch = await batches.createDraft(['a', 'b', 'c']);

      final service = LocalPacketService(
        batches: batches,
        store: Future.syncValue(store),
        packetDir: Future.syncValue(packets),
        rasterize: (pdf) async => [_png(), _png()],
        build: buildPacketPdf,
      );

      final input = await service.input(batch, [
        a,
        b,
        c,
      ], CategoryLookup(defaultCategories));
      expect([for (final l in input.lines) l.pages.length], [2, 1, 2]);
      expect(input.lines.first.category, 'Pharmacy');
      expect(_pages(input), 1 + 5);

      final file = await service.generate(batch, [
        a,
        b,
        c,
      ], CategoryLookup(defaultCategories));
      expect(file.path, p.join(packets.path, '${batch.id}.pdf'));
      expect(String.fromCharCodes(file.readAsBytesSync().take(5)), '%PDF-');

      final saved = (await batches.getBatch(batch.id))!;
      expect(saved.packet, '${batch.id}.pdf');
      expect((await service.fileOf(saved))!.path, file.path);
      expect(await service.fileOf(batch), isNull);
    });

    test('notes attachments it cannot include', () async {
      final a = await saveWith('a', [
        Uint8List.fromList('%PDF-1.4 fake'.codeUnits),
      ]);
      final missing = receipt('m').copyWith(
        attachments: const [Attachment(file: 'img_9.jpg', mime: 'image/jpeg')],
      );
      final batch = await batches.createDraft(['a']);
      final service = LocalPacketService(
        batches: batches,
        store: Future.syncValue(store),
        packetDir: Future.syncValue(packets),
        rasterize: (pdf) async => throw StateError('no platform'),
      );

      final input = await service.input(batch, [
        a,
        missing,
      ], CategoryLookup(defaultCategories));
      expect(input.lines[0].pages.single.note, contains('could not be'));
      expect(input.lines[1].pages.single.note, 'img_9.jpg is missing.');
      expect(_pages(input), 3);
    });
  });
}
