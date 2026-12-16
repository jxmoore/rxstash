import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/data/category_repository.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/category.dart';

import 'fixtures.dart';

final DateTime fixedNow = DateTime.utc(2026, 12, 15, 12, 30);

void main() {
  late AppDatabase db;
  late LocalCategoryRepository repo;
  late LocalReceiptRepository receipts;

  setUp(() {
    db = memoryDatabase();
    repo = LocalCategoryRepository(db, clock: () => fixedNow);
    receipts = LocalReceiptRepository(db, clock: () => fixedNow);
  });
  tearDown(() => db.close());

  Future<List<String>> ids() async => [
    for (final c in await repo.getCategories()) c.id,
  ];

  Future<CategoryRow> row(String id) =>
      (db.select(db.categories)..where((c) => c.id.equals(id))).getSingle();

  test('a new database is seeded with the defaults, in order', () async {
    expect(await repo.getCategories(), defaultCategories);
    expect(await ids(), [
      'medical',
      'dental',
      'vision',
      'pharmacy',
      'otc',
      'mental_health',
      'other',
    ]);
  });

  test('defaults keep the old labels', () {
    final lookup = CategoryLookup(defaultCategories);
    expect(lookup.labelOf(CategoryIds.otc), 'Over the counter');
    expect(lookup.labelOf(CategoryIds.mentalHealth), 'Mental health');
    expect(defaultCategories.every((c) => c.builtIn), isTrue);
  });

  group('add', () {
    test('appends a custom category with an id from the label', () async {
      final added = await repo.add('  Chiropractic Care ', iconName: 'spa');
      expect(added.id, 'chiropractic_care');
      expect(added.label, 'Chiropractic Care');
      expect(added.position, 7);
      expect(added.builtIn, isFalse);
      expect((await repo.getCategories()).last, added);
      final stored = await row(added.id);
      expect(stored.dirty, isTrue);
      expect(stored.updatedAt.toUtc(), fixedNow);
    });

    test('makes ids unique and handles labels with no ASCII', () async {
      await repo.add('Kids');
      await repo.rename('kids', 'Children');
      final second = await repo.add('kids!');
      expect(second.id, 'kids_2');
      expect((await repo.add('歯科')).id, 'custom');
      expect((await repo.add('眼科')).id, 'custom_2');
    });

    test('rejects blank and duplicate labels (ignoring case)', () async {
      await expectLater(() => repo.add('  '), throwsArgumentError);
      await expectLater(() => repo.add('dental'), throwsArgumentError);
      expect(await ids(), hasLength(7));
    });
  });

  test('rename changes the label only', () async {
    await repo.rename(CategoryIds.otc, 'OTC');
    final otc = (await repo.getCategories()).firstWhere((c) => c.id == 'otc');
    expect(otc.label, 'OTC');
    expect(otc.builtIn, isTrue);
    await expectLater(() => repo.rename('otc', 'Vision'), throwsArgumentError);
    await expectLater(() => repo.rename('nope', 'X'), throwsArgumentError);
    // Renaming to its own label in another case is fine.
    await repo.rename('otc', 'otc');
  });

  test('setIcon', () async {
    await repo.setIcon(CategoryIds.other, 'pets');
    expect((await row('other')).iconName, 'pets');
  });

  group('reorder', () {
    test('applies the given order', () async {
      final order = (await ids()).reversed.toList();
      await repo.reorder(order);
      expect(await ids(), order);
      expect(
        [for (final c in await repo.getCategories()) c.position],
        [for (var i = 0; i < 7; i++) i],
      );
    });

    test('requires every id exactly once', () async {
      final order = await ids();
      await expectLater(
        () => repo.reorder(order.sublist(1)),
        throwsArgumentError,
      );
      await expectLater(
        () => repo.reorder([...order.sublist(1), order[1]]),
        throwsArgumentError,
      );
      await expectLater(
        () => repo.reorder([...order.sublist(1), 'nope']),
        throwsArgumentError,
      );
    });
  });

  test('hide and unhide', () async {
    await repo.setHidden(CategoryIds.vision, hidden: true);
    var lookup = CategoryLookup(await repo.getCategories());
    expect(lookup.visible.map((c) => c.id), isNot(contains('vision')));
    expect(lookup.labelOf('vision'), 'Vision');
    await repo.setHidden(CategoryIds.vision, hidden: false);
    lookup = CategoryLookup(await repo.getCategories());
    expect(lookup.visible.map((c) => c.id), contains('vision'));
  });

  group('remove', () {
    test('deletes an unused custom category', () async {
      final c = await repo.add('Massage');
      expect(await repo.remove(c.id), CategoryRemoval.deleted);
      expect(await ids(), isNot(contains(c.id)));
    });

    test('hides a custom category still used by a receipt', () async {
      final c = await repo.add('Massage');
      await receipts.save(receipt('a', category: c.id));
      expect(await repo.remove(c.id), CategoryRemoval.hidden);
      expect((await row(c.id)).hidden, isTrue);
    });

    test('ignores soft-deleted receipts', () async {
      final c = await repo.add('Massage');
      await receipts.save(receipt('a', category: c.id));
      await receipts.softDelete('a');
      expect(await repo.remove(c.id), CategoryRemoval.deleted);
    });

    test('only hides built-in categories', () async {
      expect(await repo.remove(CategoryIds.dental), CategoryRemoval.hidden);
      expect(await ids(), contains('dental'));
    });
  });

  test('watchUsage counts non-deleted receipts per id', () async {
    await receipts.save(receipt('a', category: 'dental'));
    await receipts.save(receipt('b', category: 'dental'));
    await receipts.save(receipt('c', category: 'gone'));
    await receipts.save(receipt('d', category: 'vision'));
    await receipts.softDelete('d');
    expect(await repo.watchUsage().first, {'dental': 2, 'gone': 1});
  });

  test('watchCategories emits on change', () async {
    final stream = repo.watchCategories();
    expect(await stream.first, hasLength(7));
    await repo.add('Massage');
    expect(await stream.first, hasLength(8));
  });

  group('CategoryLookup', () {
    test('falls back to the id for unknown categories', () {
      final lookup = CategoryLookup(defaultCategories);
      final unknown = lookup.byId('acupuncture');
      expect(unknown.label, 'acupuncture');
      expect(unknown.iconName, isNull);
    });

    test('choicesFor keeps a hidden or unknown current category', () {
      final lookup = CategoryLookup([
        ...defaultCategories.where((c) => c.id != 'vision'),
        defaultCategories
            .firstWhere((c) => c.id == 'vision')
            .copyWith(hidden: true),
      ]);
      expect(lookup.choicesFor('dental').map((c) => c.id), hasLength(6));
      expect(lookup.choicesFor('vision').last.id, 'vision');
      expect(lookup.choicesFor('zzz').last.label, 'zzz');
    });

    test('sorts by position', () {
      final lookup = CategoryLookup(defaultCategories.reversed);
      expect(lookup.all, defaultCategories);
    });
  });

  test('CategoryDef JSON round-trips', () {
    for (final c in defaultCategories) {
      expect(CategoryDef.fromJson(c.toJson()), c);
    }
  });

  test('categoryIdFromLabel', () {
    expect(categoryIdFromLabel('Mental Health!'), 'mental_health');
    expect(categoryIdFromLabel('--a--b--'), 'a_b');
    expect(categoryIdFromLabel('😀'), 'custom');
  });

  test('providers resolve through the overridden database', () async {
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    container.listen(categoryLookupProvider, (_, _) {});
    expect(
      container.read(categoryRepositoryProvider),
      isA<LocalCategoryRepository>(),
    );
    // Defaults before the stream loads.
    expect(container.read(categoryLookupProvider).all, defaultCategories);
    await container.read(categoriesProvider.future);
    await repo.rename('dental', 'Teeth');
    await pumpEventQueue();
    expect(container.read(categoryLookupProvider).labelOf('dental'), 'Teeth');
  });
}
