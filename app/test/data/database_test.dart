import 'dart:convert';

import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/data/local/converters.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/local/fts_query.dart';
import 'package:rxstash/data/local/receipt_mapping.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';

import 'fixtures.dart';

void main() {
  group('enum codes', () {
    test('match the receipt.json values', () {
      for (final category in defaultCategories) {
        final json = receipt('a', category: category.id).toJson();
        expect(json['category'], category.id);
      }
      for (final status in ReimbursementStatus.values) {
        final json = receipt('a', status: status).toJson();
        expect(reimbursementStatusCodes[status], json['status']);
      }
      for (final method in PaymentMethod.values) {
        final json = receipt('a').copyWith(paymentMethod: method).toJson();
        expect(paymentMethodCodes[method], json['paymentMethod']);
      }
      final full =
          jsonDecode(jsonEncode(fullReceipt('a'))) as Map<String, Object?>;
      final kinds = [
        for (final a in full['attachments']! as List<Object?>)
          (a! as Map<String, Object?>)['kind'],
      ];
      expect(kinds, [
        for (final a in fullReceipt('a').attachments)
          attachmentKindCodes[a.kind],
      ]);
      expect(attachmentKindCodes.keys, AttachmentKind.values);
    });

    test('reject unknown codes', () {
      const converter = JsonEnumConverter<ReimbursementStatus>(
        reimbursementStatusCodes,
      );
      expect(() => converter.fromSql('nope'), throwsArgumentError);
    });
  });

  group('mapping', () {
    test('receipt -> rows -> receipt is lossless', () async {
      final db = memoryDatabase();
      addTearDown(db.close);
      final original = fullReceipt('01A');

      await db.into(db.receipts).insert(receiptToCompanion(original));
      await db.batch((b) {
        b
          ..insertAll(db.attachments, attachmentsToCompanions(original))
          ..insertAll(db.receiptTags, tagsToCompanions(original));
      });

      final row = await db.select(db.receipts).getSingle();
      final back = receiptFromRows(
        row,
        // Reverse to prove the mapping sorts by position.
        attachments: (await db.select(db.attachments).get()).reversed,
        tags: (await db.select(db.receiptTags).get()).reversed,
      );
      expect(back, original);
      expect(row.dirty, isTrue, reason: 'dirty defaults to true');
      expect(row.etag, isNull);
      expect(row.lastSyncedAt, isNull);
    });

    test('stores dates as text', () async {
      final db = memoryDatabase();
      addTearDown(db.close);
      await db.into(db.receipts).insert(receiptToCompanion(fullReceipt('01A')));

      final raw = await db
          .customSelect(
            'SELECT service_date, reimbursed_date, created_at, category '
            'FROM receipts',
          )
          .getSingle();
      expect(raw.data, {
        'service_date': '2026-11-03',
        'reimbursed_date': '2026-12-01',
        'created_at': '2026-11-03T18:22:10.000Z',
        'category': 'mental_health',
      });
    });

    test('tags are trimmed, de-duplicated and blank ones dropped', () {
      final rows = tagsToCompanions(
        receipt('a', tags: [' kids', 'rx', 'kids', '', '  ', 'rx ']),
      );
      expect([for (final r in rows) r.tag.value], ['kids', 'rx']);
      expect([for (final r in rows) r.position.value], [0, 1]);
    });
  });

  group('full-text index', () {
    Future<List<String>> search(AppDatabase db, String match) async {
      final rows = await db
          .customSelect(
            'SELECT r.id AS id FROM receipts r WHERE r.rowid IN '
            '(SELECT rowid FROM receipts_fts WHERE receipts_fts MATCH ?) '
            'ORDER BY r.id',
            variables: [Variable<String>(match)],
          )
          .get();
      return [for (final r in rows) r.read<String>('id')];
    }

    test('follows inserts, updates, tag changes and deletes', () async {
      final db = memoryDatabase();
      addTearDown(db.close);

      await db.into(db.receipts).insert(receiptToCompanion(receipt('a')));
      expect(await search(db, 'walgreens'), ['a']);

      await (db.update(db.receipts)..where((r) => r.id.equals('a'))).write(
        const ReceiptsCompanion(provider: Value('CVS')),
      );
      expect(await search(db, 'walgreens'), isEmpty);
      expect(await search(db, 'cvs'), ['a']);

      await db
          .into(db.receiptTags)
          .insert(
            ReceiptTagsCompanion.insert(
              receiptId: 'a',
              tag: 'orthodontics',
              position: 0,
            ),
          );
      expect(await search(db, 'tags: orthodontics'), ['a']);

      await db.delete(db.receiptTags).go();
      expect(await search(db, 'orthodontics'), isEmpty);

      await db.delete(db.receipts).go();
      expect(await search(db, 'cvs'), isEmpty);
      final count = await db
          .customSelect('SELECT count(*) AS n FROM receipts_fts')
          .getSingle();
      expect(count.read<int>('n'), 0);
    });

    test('deleting a receipt cascades to tags and attachments', () async {
      final db = memoryDatabase();
      addTearDown(db.close);
      final r = fullReceipt('a');
      await db.into(db.receipts).insert(receiptToCompanion(r));
      await db.batch((b) {
        b
          ..insertAll(db.attachments, attachmentsToCompanions(r))
          ..insertAll(db.receiptTags, tagsToCompanions(r));
      });

      await db.delete(db.receipts).go();
      expect(await db.select(db.attachments).get(), isEmpty);
      expect(await db.select(db.receiptTags).get(), isEmpty);
    });
  });

  test('schema version is 2', () {
    final db = memoryDatabase();
    addTearDown(db.close);
    expect(db.schemaVersion, 2);
  });

  group('buildFtsMatchQuery', () {
    test('makes every word a quoted prefix term', () {
      expect(buildFtsMatchQuery('amox walg'), '"amox"* "walg"*');
    });

    test('neutralises FTS syntax', () {
      expect(
        buildFtsMatchQuery('"x" OR y* NEAR(z) col:w'),
        '"x"* "OR"* "y"* "NEAR"* "z"* "col"* "w"*',
      );
    });

    test('keeps accented letters and digits', () {
      expect(buildFtsMatchQuery('Café 2026'), '"Café"* "2026"*');
    });

    test('returns null when there is nothing to search', () {
      expect(buildFtsMatchQuery(''), isNull);
      expect(buildFtsMatchQuery('  -- "" '), isNull);
    });
  });
}
