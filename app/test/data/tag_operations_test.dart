import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/receipt_filter.dart';
import 'package:rxstash/data/receipt_repository.dart';

import 'fixtures.dart';

final DateTime saved = DateTime.utc(2026, 12, 2);
final DateTime later = DateTime.utc(2026, 12, 15, 12, 30);

void main() {
  late AppDatabase db;
  late DateTime now;
  late LocalReceiptRepository repo;

  setUp(() async {
    db = memoryDatabase();
    now = saved;
    repo = LocalReceiptRepository(db, clock: () => now);
    await repo.save(receipt('a', tags: ['kids', 'rx']));
    await repo.save(receipt('b', tags: ['rx', 'Kids']));
    await repo.save(receipt('c', tags: ['dental']));
    await repo.save(receipt('d', tags: ['kids'], deleted: true));
    // Pretend everything was synced.
    await db
        .update(db.receipts)
        .write(const ReceiptsCompanion(dirty: Value(false)));
    now = later;
  });
  tearDown(() => db.close());

  Future<List<String>> tagsOf(String id) async =>
      (await db.select(db.receiptTags).get())
          .where((t) => t.receiptId == id)
          .toList()
          .map((t) => t.tag)
          .toList();

  Future<List<String>> search(String query) async => [
    for (final r in await repo.watchReceipts(ReceiptFilter(query: query)).first)
      r.id,
  ]..sort();

  Future<ReceiptRow> row(String id) =>
      (db.select(db.receipts)..where((r) => r.id.equals(id))).getSingle();

  Future<void> expectTouched(List<String> ids) async {
    for (final id in ['a', 'b', 'c']) {
      final r = await row(id);
      final touched = ids.contains(id);
      expect(r.dirty, touched, reason: '$id dirty');
      expect(r.updatedAt.toUtc(), touched ? later : saved, reason: id);
    }
  }

  test('watchTagUsage counts non-deleted receipts per tag', () async {
    expect(await repo.watchTagUsage().first, [
      (tag: 'dental', count: 1),
      (tag: 'Kids', count: 1),
      (tag: 'kids', count: 1),
      (tag: 'rx', count: 2),
    ]);
  });

  group('renameTag', () {
    test('renames on every receipt, keeping position', () async {
      expect(await repo.renameTag('rx', 'prescription'), 2);
      expect((await repo.getReceipt('a'))!.tags, ['kids', 'prescription']);
      expect((await repo.getReceipt('b'))!.tags, ['prescription', 'Kids']);
      await expectTouched(['a', 'b']);
      expect(await search('prescr'), ['a', 'b']);
      expect(await search('rx'), isEmpty);
    });

    test('merges into an existing tag without duplicates', () async {
      await repo.save(receipt('e', tags: ['Kids', 'x', 'kids']));
      expect(await repo.renameTag('Kids', 'kids'), 2);
      expect((await repo.getReceipt('b'))!.tags, ['rx', 'kids']);
      expect((await repo.getReceipt('e'))!.tags, ['kids', 'x']);
      expect(await repo.watchTagUsage().first, [
        (tag: 'dental', count: 1),
        (tag: 'kids', count: 3),
        (tag: 'rx', count: 2),
        (tag: 'x', count: 1),
      ]);
    });

    test('leaves soft-deleted receipts alone', () async {
      await repo.renameTag('kids', 'children');
      expect(await tagsOf('d'), ['kids']);
    });

    test('trims, and rejects a blank target', () async {
      await repo.renameTag('dental', '  teeth ');
      expect((await repo.getReceipt('c'))!.tags, ['teeth']);
      await expectLater(repo.renameTag('rx', '  '), throwsArgumentError);
    });

    test('renaming to itself or an unused tag changes nothing', () async {
      expect(await repo.renameTag('rx', 'rx'), 0);
      expect(await repo.renameTag('nope', 'x'), 0);
      await expectTouched([]);
    });
  });

  test('mergeTags merges several tags into one', () async {
    expect(await repo.mergeTags(['kids', 'Kids', 'dental'], 'family'), 3);
    expect((await repo.getReceipt('a'))!.tags, ['family', 'rx']);
    expect((await repo.getReceipt('b'))!.tags, ['rx', 'family']);
    expect((await repo.getReceipt('c'))!.tags, ['family']);
    await expectTouched(['a', 'b', 'c']);
    expect(await search('family'), ['a', 'b', 'c']);
    expect(await search('dental'), isEmpty);
  });

  test('mergeTags into a source tag keeps it', () async {
    expect(await repo.mergeTags(['kids', 'Kids'], 'kids'), 1);
    expect((await repo.getReceipt('b'))!.tags, ['rx', 'kids']);
  });

  test('deleteTag removes the tag everywhere', () async {
    expect(await repo.deleteTag('rx'), 2);
    expect((await repo.getReceipt('a'))!.tags, ['kids']);
    expect((await repo.getReceipt('b'))!.tags, ['Kids']);
    await expectTouched(['a', 'b']);
    expect(await search('rx'), isEmpty);
    expect(await search('kids'), ['a', 'b']);
    expect(await repo.watchAllTags().first, ['dental', 'Kids', 'kids']);
  });
}
