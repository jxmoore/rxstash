import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/data/batch_repository.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';

import 'fixtures.dart';

final DateTime saved = DateTime.utc(2026, 12, 2);
final DateTime later = DateTime.utc(2026, 12, 15, 12, 30);

void main() {
  late AppDatabase db;
  late DateTime now;
  late LocalReceiptRepository receipts;
  late LocalBatchRepository batches;

  setUp(() async {
    db = memoryDatabase();
    now = saved;
    receipts = LocalReceiptRepository(db, clock: () => now);
    batches = LocalBatchRepository(db, clock: () => now);
    await receipts.save(receipt('a', amountCents: 1000));
    await receipts.save(receipt('b', amountCents: 2000));
    await receipts.save(receipt('c', amountCents: 4000));
    await receipts.save(
      receipt('paid', status: ReimbursementStatus.paidWithHsa),
    );
    await db
        .update(db.receipts)
        .write(const ReceiptsCompanion(dirty: Value(false)));
    now = later;
  });
  tearDown(() => db.close());

  Future<Receipt> get(String id) async => (await receipts.getReceipt(id))!;

  Future<ReceiptRow> row(String id) =>
      (db.select(db.receipts)..where((r) => r.id.equals(id))).getSingle();

  Future<BatchRow> batchRow(String id) => (db.select(
    db.reimbursementBatches,
  )..where((b) => b.id.equals(id))).getSingle();

  final throwsBatch = throwsA(isA<BatchException>());

  group('createDraft', () {
    test('holds the receipts, totals them and tags them', () async {
      final batch = await batches.createDraft(['b', 'a']);
      expect(batch.status, BatchStatus.draft);
      expect(batch.receiptIds, ['b', 'a']);
      expect(batch.totalCents, 3000);
      expect(batch.createdAt, later);
      expect((await get('a')).reimbursementBatchId, batch.id);
      expect((await get('a')).status, ReimbursementStatus.unreimbursed);
      expect((await row('a')).dirty, isTrue);
      expect((await row('c')).dirty, isFalse);
      expect((await batchRow(batch.id)).dirty, isTrue);
    });

    test('rejects ineligible receipts and rolls back', () async {
      await expectLater(batches.createDraft(['a', 'paid']), throwsBatch);
      await expectLater(batches.createDraft(['a', 'nope']), throwsBatch);
      expect(await batches.watchBatches().first, isEmpty);
      expect((await get('a')).reimbursementBatchId, isNull);
      expect((await row('a')).dirty, isFalse);

      await receipts.softDelete('c');
      await expectLater(batches.createDraft(['c']), throwsBatch);
    });

    test('a receipt can only be in one batch', () async {
      await batches.createDraft(['a']);
      await expectLater(batches.createDraft(['a']), throwsBatch);
    });

    test('can start empty', () async {
      final batch = await batches.createDraft([]);
      expect(batch.receiptIds, isEmpty);
      expect(batch.totalCents, 0);
    });
  });

  group('draft editing', () {
    test('add skips members, remove releases receipts', () async {
      final batch = await batches.createDraft(['a']);
      await batches.addReceipts(batch.id, ['a', 'c', 'b']);
      expect((await batches.getBatch(batch.id))!.receiptIds, ['a', 'c', 'b']);

      await batches.removeReceipts(batch.id, ['c', 'zzz']);
      final after = (await batches.getBatch(batch.id))!;
      expect(after.receiptIds, ['a', 'b']);
      expect(after.totalCents, 3000);
      expect((await get('c')).reimbursementBatchId, isNull);
    });

    test('the draft total follows receipt edits', () async {
      final batch = await batches.createDraft(['a', 'b']);
      await receipts.save((await get('a')).copyWith(amountCents: 1500));
      expect((await batches.getBatch(batch.id))!.totalCents, 3500);
    });

    test('deleteDraft tombstones the batch and releases receipts', () async {
      final batch = await batches.createDraft(['a', 'b']);
      await batches.deleteDraft(batch.id);
      expect(await batches.getBatch(batch.id), isNull);
      expect(await batches.watchBatches().first, isEmpty);
      final tomb = await batchRow(batch.id);
      expect(tomb.deleted, isTrue);
      expect(tomb.dirty, isTrue);
      expect((await get('a')).reimbursementBatchId, isNull);
      // Released receipts can join a new batch.
      await batches.createDraft(['a']);
    });
  });

  group('lifecycle', () {
    late String id;
    setUp(() async => id = (await batches.createDraft(['a', 'b'])).id);

    test('submit cascades to receipts and locks the batch', () async {
      await batches.submit(
        id,
        submittedDate: DateTime(2026, 12, 20, 15),
        reference: '  A-12345 ',
      );
      final batch = (await batches.getBatch(id))!;
      expect(batch.status, BatchStatus.submitted);
      expect(batch.submittedDate, DateTime.utc(2026, 12, 20));
      expect(batch.reference, 'A-12345');
      expect(batch.totalCents, 3000);
      for (final rid in ['a', 'b']) {
        final r = await get(rid);
        expect(r.status, ReimbursementStatus.submitted);
        expect(r.reimbursementBatchId, id);
        expect(r.updatedAt, later);
      }

      await expectLater(batches.addReceipts(id, ['c']), throwsBatch);
      await expectLater(batches.removeReceipts(id, ['a']), throwsBatch);
      await expectLater(batches.deleteDraft(id), throwsBatch);
      await expectLater(batches.submit(id, submittedDate: later), throwsBatch);
      // The frozen total ignores later edits.
      await receipts.save((await get('a')).copyWith(amountCents: 9999));
      expect((await batches.getBatch(id))!.totalCents, 3000);
    });

    test('an empty draft cannot be submitted', () async {
      final empty = await batches.createDraft([]);
      await expectLater(
        batches.submit(empty.id, submittedDate: later),
        throwsBatch,
      );
    });

    test('markReimbursed only from submitted', () async {
      await expectLater(
        batches.markReimbursed(id, reimbursedDate: later, totalCents: 1),
        throwsBatch,
      );
    });

    test('markReimbursed cascades amounts and dates', () async {
      await batches.submit(id, submittedDate: DateTime.utc(2026, 12, 3));
      await batches.markReimbursed(
        id,
        reimbursedDate: DateTime.utc(2026, 12, 10),
        totalCents: 2800,
        receiptAmounts: {'b': 1800},
      );
      final batch = (await batches.getBatch(id))!;
      expect(batch.status, BatchStatus.reimbursed);
      expect(batch.reimbursedDate, DateTime.utc(2026, 12, 10));
      expect(batch.reimbursedCents, 2800);
      final a = await get('a');
      expect(a.status, ReimbursementStatus.reimbursed);
      expect(a.reimbursedDate, DateTime.utc(2026, 12, 10));
      expect(a.reimbursedAmountCents, 1000);
      expect((await get('b')).reimbursedAmountCents, 1800);

      await expectLater(batches.revertToDraft(id), throwsBatch);
      await expectLater(batches.deleteDraft(id), throwsBatch);
    });

    test('revertToDraft unlocks and resets receipts', () async {
      await batches.submit(id, submittedDate: later, reference: 'X');
      await batches.revertToDraft(id);
      final batch = (await batches.getBatch(id))!;
      expect(batch.status, BatchStatus.draft);
      expect(batch.submittedDate, isNull);
      expect(batch.receiptIds, ['a', 'b']);
      final a = await get('a');
      expect(a.status, ReimbursementStatus.unreimbursed);
      expect(a.reimbursementBatchId, id);
      await batches.removeReceipts(id, ['a']);
      await expectLater(batches.revertToDraft(id), throwsBatch);
    });

    test('setPacket works in any status', () async {
      await batches.setPacket(id, 'rxstash-batch-2026-12-20.pdf');
      await batches.submit(id, submittedDate: later);
      await batches.setPacket(id, 'v2.pdf');
      expect((await batches.getBatch(id))!.packet, 'v2.pdf');
    });

    test('unknown batches throw', () async {
      await expectLater(batches.addReceipts('nope', ['c']), throwsBatch);
      await expectLater(batches.setPacket('nope', 'x'), throwsBatch);
    });
  });

  test('watchBatches lists newest first and reacts to changes', () async {
    final first = await batches.createDraft(['a']);
    now = later.add(const Duration(minutes: 1));
    final second = await batches.createDraft(['b']);
    expect(
      [for (final b in await batches.watchBatches().first) b.id],
      [second.id, first.id],
    );

    final stream = batches.watchBatch(first.id);
    expect((await stream.first)!.totalCents, 1000);
    await batches.addReceipts(first.id, ['c']);
    expect((await stream.first)!.totalCents, 5000);
    expect(
      [for (final r in await batches.watchBatchReceipts(first.id).first) r.id],
      ['a', 'c'],
    );
  });

  test('JSON matches batches/<id>.json', () async {
    final batch = await batches.createDraft(['a', 'b']);
    await batches.submit(
      batch.id,
      submittedDate: DateTime.utc(2026, 12, 20),
      reference: 'HSA claim #A-12345',
    );
    await batches.setPacket(batch.id, 'rxstash-batch-2026-12-20.pdf');
    final json = (await batches.getBatch(batch.id))!.toJson();
    expect(json, containsPair('submittedDate', '2026-12-20'));
    expect(json, containsPair('status', 'submitted'));
    expect(json, containsPair('receiptIds', ['a', 'b']));
    expect(json, containsPair('totalCents', 3000));
    expect(json, containsPair('packet', 'rxstash-batch-2026-12-20.pdf'));
    expect(json, containsPair('createdAt', '2026-12-15T12:30:00.000Z'));
    expect(ReimbursementBatch.fromJson(json), await batches.getBatch(batch.id));
  });

  test('batchRepositoryProvider uses the overridden database', () {
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    expect(
      container.read(batchRepositoryProvider),
      isA<LocalBatchRepository>(),
    );
  });
}
