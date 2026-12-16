import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';

import 'fixtures.dart';

final DateTime saved = DateTime.utc(2026, 12, 2);
final DateTime later = DateTime.utc(2026, 12, 15, 12, 30);

const Attachment img1 = Attachment(file: 'img_1.jpg', mime: 'image/jpeg');
const Attachment img2 = Attachment(
  file: 'img_2.jpg',
  mime: 'image/jpeg',
  phash: 'c3a1e0f09b7d4421',
);
const Attachment eob = Attachment(
  file: 'eob.pdf',
  mime: 'application/pdf',
  kind: AttachmentKind.eob,
);

void main() {
  late AppDatabase db;
  late DateTime now;
  late LocalReceiptRepository repo;

  setUp(() async {
    db = memoryDatabase();
    now = saved;
    repo = LocalReceiptRepository(db, clock: () => now);
    await repo.save(receipt('a').copyWith(attachments: const [img1]));
    await db
        .update(db.receipts)
        .write(const ReceiptsCompanion(dirty: Value(false)));
    now = later;
  });
  tearDown(() => db.close());

  Future<List<String>> files() async => [
    for (final a in (await repo.getReceipt('a'))!.attachments) a.file,
  ];

  Future<ReceiptRow> row() =>
      (db.select(db.receipts)..where((r) => r.id.equals('a'))).getSingle();

  test('addAttachments appends in order and marks the receipt dirty', () async {
    await repo.addAttachments('a', const [img2, eob]);
    final loaded = (await repo.getReceipt('a'))!;
    expect(loaded.attachments, const [img1, img2, eob]);
    expect((await row()).dirty, isTrue);
    expect(loaded.updatedAt, later);
    final positions = [
      for (final a in await db.select(db.attachments).get()) a.position,
    ]..sort();
    expect(positions, [0, 1, 2]);
  });

  test('addAttachments rejects a file name already used', () async {
    await expectLater(
      repo.addAttachments('a', const [img1]),
      throwsArgumentError,
    );
    await expectLater(
      repo.addAttachments('a', const [img2, img2]),
      throwsArgumentError,
    );
    expect(await files(), ['img_1.jpg']);
  });

  test('removeAttachment removes by file name', () async {
    await repo.addAttachments('a', const [img2, eob]);
    await repo.removeAttachment('a', 'img_2.jpg');
    expect(await files(), ['img_1.jpg', 'eob.pdf']);
  });

  test('removing an unknown file changes nothing', () async {
    await repo.removeAttachment('a', 'nope.jpg');
    expect((await row()).dirty, isFalse);
  });

  test('reorderAttachments', () async {
    await repo.addAttachments('a', const [img2, eob]);
    await repo.reorderAttachments('a', ['eob.pdf', 'img_1.jpg', 'img_2.jpg']);
    expect(await files(), ['eob.pdf', 'img_1.jpg', 'img_2.jpg']);
    expect((await repo.getReceipt('a'))!.attachments[2].phash, img2.phash);

    for (final bad in [
      ['eob.pdf', 'img_1.jpg'],
      ['eob.pdf', 'img_1.jpg', 'img_1.jpg'],
      ['eob.pdf', 'img_1.jpg', 'x.jpg'],
    ]) {
      await expectLater(repo.reorderAttachments('a', bad), throwsArgumentError);
    }
  });

  test('missing or deleted receipts throw', () async {
    await expectLater(
      repo.addAttachments('nope', const [img2]),
      throwsArgumentError,
    );
    await repo.softDelete('a');
    await expectLater(
      repo.removeAttachment('a', 'img_1.jpg'),
      throwsArgumentError,
    );
  });
}
