import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_filter.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';

import 'fixtures.dart';

final DateTime fixedNow = DateTime.utc(2026, 12, 15, 12, 30);

void main() {
  late AppDatabase db;
  late LocalReceiptRepository repo;

  setUp(() {
    db = memoryDatabase();
    repo = LocalReceiptRepository(db, clock: () => fixedNow);
  });
  tearDown(() => db.close());

  Future<List<String>> ids(ReceiptFilter filter) async => [
    for (final r in await repo.watchReceipts(filter).first) r.id,
  ];

  Future<ReceiptRow> rawRow(String id) =>
      (db.select(db.receipts)..where((r) => r.id.equals(id))).getSingle();

  group('save and get', () {
    test('round-trips a full receipt', () async {
      final original = fullReceipt('01A');
      await repo.save(original);

      final loaded = await repo.getReceipt('01A');
      expect(loaded, original.copyWith(updatedAt: fixedNow));
    });

    test('round-trips a receipt with every nullable field null', () async {
      final original = receipt('01A');
      await repo.save(original);

      final loaded = await repo.getReceipt('01A');
      expect(loaded, original.copyWith(updatedAt: fixedNow));
      expect(loaded!.ai, isNull);
      expect(loaded.reimbursedDate, isNull);
      expect(loaded.reimbursedAmountCents, isNull);
      expect(loaded.attachments, isEmpty);
      expect(loaded.tags, isEmpty);
    });

    test('returns null for an unknown id', () async {
      expect(await repo.getReceipt('missing'), isNull);
    });

    test('saving again replaces fields, tags and attachments', () async {
      await repo.save(fullReceipt('01A'));
      final edited = fullReceipt('01A').copyWith(
        provider: 'CVS',
        tags: ['otc'],
        attachments: const [Attachment(file: 'b.jpg', mime: 'image/jpeg')],
        ai: null,
      );
      await repo.save(edited);

      expect(
        await repo.getReceipt('01A'),
        edited.copyWith(updatedAt: fixedNow),
      );
      expect(await db.select(db.attachments).get(), hasLength(1));
      expect(await db.select(db.receiptTags).get(), hasLength(1));
    });

    test('stamps updatedAt with the injected clock', () async {
      var now = DateTime.utc(2027, 1, 2, 3, 4, 5);
      final clocked = LocalReceiptRepository(db, clock: () => now);
      await clocked.save(receipt('01A'));
      expect((await clocked.getReceipt('01A'))!.updatedAt, now);

      now = DateTime.utc(2027, 2);
      await clocked.save(receipt('01A'));
      expect((await clocked.getReceipt('01A'))!.updatedAt, now);
    });

    test('converts a local clock time to UTC', () async {
      final local = DateTime(2027, 1, 2, 3, 4, 5);
      await LocalReceiptRepository(db, clock: () => local).save(receipt('a'));
      final updatedAt = (await repo.getReceipt('a'))!.updatedAt;
      expect(updatedAt.isUtc, isTrue);
      expect(updatedAt, local.toUtc());
    });

    test('marks the receipt dirty and keeps sync bookkeeping', () async {
      await repo.save(receipt('01A'));
      expect((await rawRow('01A')).dirty, isTrue);

      // Pretend a sync happened.
      final syncedAt = DateTime.utc(2026, 12);
      await (db.update(db.receipts)..where((r) => r.id.equals('01A'))).write(
        ReceiptsCompanion(
          dirty: const Value(false),
          etag: const Value('etag-1'),
          lastSyncedAt: Value(syncedAt),
        ),
      );
      expect((await rawRow('01A')).dirty, isFalse);

      await repo.save(receipt('01A', provider: 'CVS'));
      final row = await rawRow('01A');
      expect(row.dirty, isTrue);
      expect(row.etag, 'etag-1');
      expect(row.lastSyncedAt, syncedAt);
    });
  });

  group('soft delete', () {
    test('hides the receipt from queries, tags and get', () async {
      await repo.save(receipt('a', tags: ['gone']));
      await repo.save(receipt('b', tags: ['kept']));

      await repo.softDelete('a');

      expect(await ids(const ReceiptFilter()), ['b']);
      expect(await repo.getReceipt('a'), isNull);
      expect(await repo.watchReceipt('a').first, isNull);
      expect(await repo.watchAllTags().first, ['kept']);
      expect(await ids(const ReceiptFilter(query: 'walgreens')), [
        'b',
      ], reason: 'search also excludes deleted receipts');
    });

    test('keeps a dirty tombstone with a fresh updatedAt', () async {
      await LocalReceiptRepository(
        db,
        clock: () => DateTime.utc(2026),
      ).save(receipt('a'));
      await db
          .update(db.receipts)
          .write(const ReceiptsCompanion(dirty: Value(false)));

      await repo.softDelete('a');

      final row = await rawRow('a');
      expect(row.deleted, isTrue);
      expect(row.dirty, isTrue);
      expect(row.updatedAt, fixedNow);
    });
  });

  group('watching', () {
    test('watchReceipts emits on save, edit and delete', () async {
      final emissions = <List<String>>[];
      final sub = repo
          .watchReceipts(const ReceiptFilter())
          .listen((list) => emissions.add([for (final r in list) r.id]));
      addTearDown(sub.cancel);

      Future<void> settle() => pumpEventQueue();

      await settle();
      await repo.save(receipt('a', serviceDate: DateTime.utc(2026)));
      await settle();
      await repo.save(receipt('b', serviceDate: DateTime.utc(2025)));
      await settle();
      await repo.softDelete('a');
      await settle();

      expect(emissions, [
        <String>[],
        ['a'],
        ['a', 'b'],
        ['b'],
      ]);
    });

    test('watchReceipts emits when only tags change', () async {
      await repo.save(receipt('a'));
      final stream = repo.watchReceipts(const ReceiptFilter(tags: {'x'}));
      final expectation = expectLater(
        stream.map((l) => [for (final r in l) r.id]),
        emitsInOrder([
          <String>[],
          ['a'],
        ]),
      );
      await pumpEventQueue();
      await repo.save(receipt('a', tags: ['x']));
      await expectation;
    });

    test('watchReceipt follows one receipt', () async {
      final values = <String?>[];
      final sub = repo.watchReceipt('a').listen((r) => values.add(r?.provider));
      addTearDown(sub.cancel);

      await pumpEventQueue();
      await repo.save(receipt('a'));
      await pumpEventQueue();
      await repo.save(receipt('a', provider: 'CVS'));
      await pumpEventQueue();
      await repo.softDelete('a');
      await pumpEventQueue();

      expect(values, [null, 'Walgreens', 'CVS', null]);
    });

    test(
      'watchAllTags lists distinct tags sorted case-insensitively',
      () async {
        final values = <List<String>>[];
        final sub = repo.watchAllTags().listen(values.add);
        addTearDown(sub.cancel);

        await pumpEventQueue();
        await repo.save(receipt('a', tags: ['rx', 'Kids']));
        await pumpEventQueue();
        await repo.save(receipt('b', tags: ['kids', 'dental', 'rx']));
        await pumpEventQueue();

        expect(values, [
          <String>[],
          ['Kids', 'rx'],
          ['dental', 'Kids', 'kids', 'rx'],
        ]);
      },
    );
  });

  group('filters', () {
    setUp(() async {
      await repo.save(
        receipt(
          'a',
          serviceDate: DateTime.utc(2025, 3),
          category: CategoryIds.dental,
          tags: ['kids'],
        ),
      );
      await repo.save(
        receipt(
          'b',
          serviceDate: DateTime.utc(2026, 5),
          status: ReimbursementStatus.reimbursed,
          tags: ['rx'],
        ),
      );
      await repo.save(
        receipt(
          'c',
          serviceDate: DateTime.utc(2026, 7),
          category: CategoryIds.dental,
          status: ReimbursementStatus.submitted,
          tags: ['kids', 'rx'],
        ),
      );
      await repo.save(
        receipt(
          'd',
          serviceDate: DateTime.utc(2024),
          category: CategoryIds.vision,
        ),
      );
    });

    test('no filter returns everything, newest service date first', () async {
      expect(await ids(const ReceiptFilter()), ['c', 'b', 'a', 'd']);
    });

    test('years', () async {
      expect(await ids(const ReceiptFilter(years: {2026})), ['c', 'b']);
      expect(await ids(const ReceiptFilter(years: {2024, 2025})), ['a', 'd']);
      expect(await ids(const ReceiptFilter(years: {2020})), isEmpty);
    });

    test('statuses', () async {
      expect(
        await ids(
          const ReceiptFilter(statuses: {ReimbursementStatus.unreimbursed}),
        ),
        ['a', 'd'],
      );
      expect(
        await ids(
          const ReceiptFilter(
            statuses: {
              ReimbursementStatus.submitted,
              ReimbursementStatus.reimbursed,
            },
          ),
        ),
        ['c', 'b'],
      );
    });

    test('categories', () async {
      expect(await ids(const ReceiptFilter(categories: {CategoryIds.dental})), [
        'c',
        'a',
      ]);
      expect(
        await ids(
          const ReceiptFilter(
            categories: {CategoryIds.vision, CategoryIds.pharmacy},
          ),
        ),
        ['b', 'd'],
      );
    });

    test('tags match any of the given tags', () async {
      expect(await ids(const ReceiptFilter(tags: {'kids'})), ['c', 'a']);
      expect(await ids(const ReceiptFilter(tags: {'kids', 'rx'})), [
        'c',
        'b',
        'a',
      ]);
      expect(await ids(const ReceiptFilter(tags: {'none'})), isEmpty);
    });

    test('dimensions combine with AND', () async {
      expect(
        await ids(
          const ReceiptFilter(
            years: {2026},
            categories: {CategoryIds.dental},
            tags: {'rx'},
            statuses: {ReimbursementStatus.submitted},
          ),
        ),
        ['c'],
      );
      expect(
        await ids(
          const ReceiptFilter(
            years: {2025},
            statuses: {ReimbursementStatus.submitted},
          ),
        ),
        isEmpty,
      );
    });
  });

  group('search', () {
    setUp(() async {
      await repo.save(receipt('a', serviceDate: DateTime.utc(2026, 3)));
      await repo.save(
        receipt(
          'b',
          provider: 'Bright Smiles Dental',
          description: 'Cleaning',
          notes: 'Follow-up for orthodontics consult',
          serviceDate: DateTime.utc(2026, 2),
          category: CategoryIds.dental,
        ),
      );
      await repo.save(
        receipt(
          'c',
          provider: 'Café Optométrie',
          description: 'Eye exam',
          tags: ['glasses', 'kids'],
          serviceDate: DateTime.utc(2025),
          category: CategoryIds.vision,
        ),
      );
    });

    Future<List<String>> search(String q) => ids(ReceiptFilter(query: q));

    test('matches whole words in provider and description', () async {
      expect(await search('walgreens'), ['a']);
      expect(await search('cleaning'), ['b']);
    });

    test('matches word prefixes, case-insensitively', () async {
      expect(await search('AMOX'), ['a']);
      expect(await search('walg amox'), ['a']);
      expect(await search('br sm'), ['b']);
    });

    test('matches notes', () async {
      expect(await search('orthodon'), ['b']);
    });

    test('matches tags', () async {
      expect(await search('glass'), ['c']);
      expect(await search('kids'), ['c']);
    });

    test('ignores accents', () async {
      expect(await search('cafe optometrie'), ['c']);
    });

    test('requires every word to match', () async {
      expect(await search('walgreens cleaning'), isEmpty);
    });

    test('blank or symbol-only queries do not filter', () async {
      expect(await search('   '), ['a', 'b', 'c']);
      expect(await search('"*'), ['a', 'b', 'c']);
    });

    test('FTS operators in the query are treated as text', () async {
      expect(await search('walgreens OR cleaning'), isEmpty);
      expect(await search('provider:walg'), isEmpty);
    });

    test('combines with other filters', () async {
      await repo.save(
        receipt(
          'd',
          description: 'Bandages',
          serviceDate: DateTime.utc(2025, 6),
          category: CategoryIds.otc,
        ),
      );
      expect(await search('walgreens'), ['a', 'd']);
      expect(
        await ids(const ReceiptFilter(query: 'walgreens', years: {2025})),
        ['d'],
      );
    });

    test('reflects edits to searchable fields and tags', () async {
      await repo.save(receipt('a', provider: 'CVS', tags: ['allergy']));
      expect(await search('walgreens'), isEmpty);
      expect(await search('cvs'), ['a']);
      expect(await search('allerg'), ['a']);

      await repo.save(receipt('a', provider: 'CVS'));
      expect(await search('allergy'), isEmpty);
    });
  });

  group('sort', () {
    setUp(() async {
      await repo.save(
        receipt(
          'a',
          provider: 'walgreens',
          amountCents: 500,
          serviceDate: DateTime.utc(2026, 2),
          createdAt: DateTime.utc(2026, 12, 3),
        ),
      );
      await repo.save(
        receipt(
          'b',
          provider: 'Aetna Clinic',
          amountCents: 12000,
          serviceDate: DateTime.utc(2026, 5),
          createdAt: DateTime.utc(2026, 12),
        ),
      );
      await repo.save(
        receipt(
          'c',
          provider: 'CVS',
          amountCents: 2000,
          serviceDate: DateTime.utc(2025, 11),
          createdAt: DateTime.utc(2026, 12, 2),
        ),
      );
    });

    Future<List<String>> sorted(ReceiptSort sort) =>
        ids(ReceiptFilter(sort: sort));

    test('serviceDate descending is the default', () async {
      expect(const ReceiptFilter().sort, ReceiptSort.serviceDateDesc);
      expect(await sorted(ReceiptSort.serviceDateDesc), ['b', 'a', 'c']);
    });

    test('serviceDate ascending', () async {
      expect(await sorted(ReceiptSort.serviceDateAsc), ['c', 'a', 'b']);
    });

    test('amount descending and ascending', () async {
      expect(await sorted(ReceiptSort.amountDesc), ['b', 'c', 'a']);
      expect(await sorted(ReceiptSort.amountAsc), ['a', 'c', 'b']);
    });

    test('provider A-Z ignores case', () async {
      expect(await sorted(ReceiptSort.providerAsc), ['b', 'c', 'a']);
    });

    test('createdAt descending', () async {
      expect(await sorted(ReceiptSort.createdAtDesc), ['a', 'c', 'b']);
    });
  });

  group('ReceiptFilter', () {
    test('has value equality, so it works as a provider family key', () {
      expect(
        const ReceiptFilter(years: {2025, 2026}, tags: {'a'}),
        const ReceiptFilter(years: {2026, 2025}, tags: {'a'}),
      );
    });
  });

  group('providers', () {
    test('receiptRepositoryProvider uses the overridden database', () async {
      final testDb = AppDatabase(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(testDb)],
      );
      addTearDown(() async {
        container.dispose();
        await testDb.close();
      });

      final repository = container.read(receiptRepositoryProvider);
      expect(repository, isA<LocalReceiptRepository>());
      await repository.save(receipt('a'));
      expect(await testDb.select(testDb.receipts).get(), hasLength(1));
    });

    test('receiptRepositoryProvider can be overridden', () {
      final fake = _FakeRepository();
      final container = ProviderContainer(
        overrides: [receiptRepositoryProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);
      expect(container.read(receiptRepositoryProvider), same(fake));
    });
  });
}

class _FakeRepository implements ReceiptRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
