import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/receipt_filter.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/category.dart';

import 'fixtures.dart';

/// The schema as version 1 shipped it (M1), captured from `sqlite_master`.
const List<String> _v1Schema = [
  '''
CREATE TABLE "receipts" ("id" TEXT NOT NULL,
  "schema_version" INTEGER NOT NULL DEFAULT 1,
  "service_date" TEXT NOT NULL, "provider" TEXT NOT NULL,
  "description" TEXT NOT NULL, "category" TEXT NOT NULL,
  "amount_cents" INTEGER NOT NULL, "currency" TEXT NOT NULL DEFAULT 'USD',
  "payment_method" TEXT NOT NULL, "status" TEXT NOT NULL,
  "reimbursed_date" TEXT NULL, "reimbursed_amount_cents" INTEGER NULL,
  "reimbursement_batch_id" TEXT NULL, "notes" TEXT NOT NULL DEFAULT '',
  "ai" TEXT NULL, "created_at" TEXT NOT NULL, "updated_at" TEXT NOT NULL,
  "updated_by_device" TEXT NULL,
  "deleted" INTEGER NOT NULL DEFAULT 0 CHECK ("deleted" IN (0, 1)),
  "etag" TEXT NULL,
  "dirty" INTEGER NOT NULL DEFAULT 1 CHECK ("dirty" IN (0, 1)),
  "last_synced_at" TEXT NULL, PRIMARY KEY ("id"))''',
  '''
CREATE TABLE "attachments" (
  "receipt_id" TEXT NOT NULL REFERENCES receipts (id) ON DELETE CASCADE,
  "position" INTEGER NOT NULL, "file" TEXT NOT NULL, "mime" TEXT NOT NULL,
  "kind" TEXT NOT NULL, "phash" TEXT NULL,
  PRIMARY KEY ("receipt_id", "position"))''',
  '''
CREATE TABLE "receipt_tags" (
  "receipt_id" TEXT NOT NULL REFERENCES receipts (id) ON DELETE CASCADE,
  "tag" TEXT NOT NULL, "position" INTEGER NOT NULL,
  PRIMARY KEY ("receipt_id", "tag"))''',
  'CREATE INDEX receipts_service_date ON receipts (service_date)',
  'CREATE INDEX receipt_tags_tag ON receipt_tags (tag)',
  ...searchIndexStatements,
];

/// A version 1 database holding one receipt with a tag and an attachment.
QueryExecutor _v1Database() => NativeDatabase.memory(
  setup: (raw) {
    _v1Schema.forEach(raw.execute);
    raw
      ..execute('''
INSERT INTO receipts (id, service_date, provider, description, category,
  amount_cents, payment_method, status, created_at, updated_at, dirty)
VALUES ('01A', '2026-11-03', 'Walgreens', 'Amoxicillin', 'mental_health',
  2347, 'personal_card', 'unreimbursed', '2026-11-03T18:22:10.000Z',
  '2026-11-05T09:01:44.000Z', 0)''')
      ..execute("INSERT INTO receipt_tags VALUES ('01A', 'prescription', 0)")
      ..execute('''
INSERT INTO attachments
VALUES ('01A', 0, 'img_1.jpg', 'image/jpeg', 'receipt', 'c3a1e0f09b7d4421')''')
      ..execute('PRAGMA user_version = 1');
  },
);

Future<Map<String, String>> _schema(AppDatabase db) async {
  final rows = await db
      .customSelect(
        "SELECT name, type FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'",
      )
      .get();
  return {for (final r in rows) r.read<String>('name'): r.read<String>('type')};
}

Future<Map<String, List<String>>> _columns(
  AppDatabase db,
  Iterable<String> tables,
) async => {
  for (final t in tables)
    t: [
      for (final r in await db.customSelect('PRAGMA table_info("$t")').get())
        [
          r.read<String>('name'),
          r.read<String>('type'),
          'notnull=${r.read<int>('notnull')}',
          'pk=${r.read<int>('pk')}',
          'default=${r.readNullable<String>('dflt_value')}',
        ].join(' '),
    ],
};

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  test('upgrading 1 → 2 keeps receipts and adds the M2 tables', () async {
    final db = AppDatabase(_v1Database());
    addTearDown(db.close);
    final repo = LocalReceiptRepository(db);

    final loaded = await repo.getReceipt('01A');
    expect(loaded, isNotNull);
    expect(loaded!.category, CategoryIds.mentalHealth);
    expect(loaded.tags, ['prescription']);
    expect(loaded.attachments.single.phash, 'c3a1e0f09b7d4421');
    final row = await db.select(db.receipts).getSingle();
    expect(row.dirty, isFalse, reason: 'migration must not touch receipts');

    // Categories are seeded.
    final categories = await (db.select(
      db.categories,
    )..orderBy([(c) => OrderingTerm.asc(c.position)])).get();
    expect(
      [for (final c in categories) c.id],
      [for (final c in defaultCategories) c.id],
    );

    // The other M2 tables exist and are empty.
    expect(await db.select(db.reimbursementBatches).get(), isEmpty);
    expect(await db.select(db.batchReceipts).get(), isEmpty);
    expect(await db.select(db.importedFiles).get(), isEmpty);

    // Full-text search still works on old rows.
    final found = await repo
        .watchReceipts(const ReceiptFilter(query: 'prescr'))
        .first;
    expect(found.map((r) => r.id), ['01A']);

    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 2);
  });

  test('the upgraded schema matches a fresh one', () async {
    final upgraded = AppDatabase(_v1Database());
    final fresh = memoryDatabase();
    addTearDown(() async {
      await upgraded.close();
      await fresh.close();
    });

    final upgradedSchema = await _schema(upgraded);
    final freshSchema = await _schema(fresh);
    expect(upgradedSchema, freshSchema);

    final tables = [
      for (final e in freshSchema.entries)
        if (e.value == 'table') e.key,
    ];
    expect(await _columns(upgraded, tables), await _columns(fresh, tables));
  });
}
