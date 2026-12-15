import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/receipt_validation.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';

DateTime _utcNow() => DateTime.now().toUtc();

/// A batch operation that isn't allowed in the batch's current state, or
/// a receipt that can't join a batch.
class BatchException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => 'BatchException: $message';
}

/// Reads and changes reimbursement batches (#54).
///
/// Every change runs in one transaction, stamps `updatedAt` and marks the
/// batch and each changed receipt dirty. A receipt belongs to at most one
/// batch: joining a batch sets its `reimbursementBatchId`.
///
/// Status flow: draft → submitted → reimbursed, and submitted → draft.
/// Only drafts take or lose receipts or can be deleted. Operations that
/// the current status doesn't allow, unknown batch ids, and ineligible
/// receipts throw a [BatchException].
abstract interface class BatchRepository {
  /// Live list of non-deleted batches, newest first.
  Stream<List<ReimbursementBatch>> watchBatches();

  /// Live batch [id]; null if missing or deleted.
  Stream<ReimbursementBatch?> watchBatch(String id);

  /// Batch [id]; null if missing or deleted.
  Future<ReimbursementBatch?> getBatch(String id);

  /// Live non-deleted receipts of batch [id], in batch order.
  Stream<List<Receipt>> watchBatchReceipts(String id);

  /// Creates a draft batch holding [receiptIds] (may be empty).
  ///
  /// Each receipt must exist, not be deleted, be `unreimbursed` and not be
  /// in another batch.
  Future<ReimbursementBatch> createDraft(List<String> receiptIds);

  /// Adds [receiptIds] to draft [batchId]; ones already in it are skipped.
  Future<void> addReceipts(String batchId, List<String> receiptIds);

  /// Removes [receiptIds] from draft [batchId], clearing their
  /// `reimbursementBatchId`. Ids not in the batch are ignored.
  Future<void> removeReceipts(String batchId, List<String> receiptIds);

  /// Draft → submitted. Freezes the total; every receipt becomes
  /// `submitted`. Throws if the batch has no receipts.
  Future<void> submit(
    String batchId, {
    required DateTime submittedDate,
    String? reference,
  });

  /// Submitted → reimbursed. The batch records [reimbursedDate] and
  /// [totalCents] (what the HSA paid); every receipt becomes `reimbursed`
  /// on [reimbursedDate] with `reimbursedAmountCents` from
  /// [receiptAmounts], defaulting to the receipt's own amount.
  Future<void> markReimbursed(
    String batchId, {
    required DateTime reimbursedDate,
    required int totalCents,
    Map<String, int> receiptAmounts = const {},
  });

  /// Submitted → draft. Clears the submitted date; the receipts go back
  /// to `unreimbursed` but stay in the batch.
  Future<void> revertToDraft(String batchId);

  /// Deletes draft [batchId] (a tombstone that syncs) and releases its
  /// receipts.
  Future<void> deleteDraft(String batchId);

  /// Records the generated packet's file name (any status).
  Future<void> setPacket(String batchId, String? packet);
}

/// [BatchRepository] backed by the local drift database.
class LocalBatchRepository implements BatchRepository {
  new(this._db, {Clock clock = _utcNow})
    : _clock = clock,
      _receipts = LocalReceiptRepository(_db, clock: clock);

  final AppDatabase _db;
  final Clock _clock;
  final LocalReceiptRepository _receipts;

  DateTime _now() => _clock().toUtc();

  @override
  Stream<List<ReimbursementBatch>> watchBatches() {
    final query = _db.select(_db.reimbursementBatches)
      ..where((b) => b.deleted.not())
      ..orderBy([
        (b) => OrderingTerm.desc(b.createdAt),
        (b) => OrderingTerm.desc(b.id),
      ]);
    return _db
        .customSelect(
          'SELECT 1',
          readsFrom: {
            _db.reimbursementBatches,
            _db.batchReceipts,
            _db.receipts,
          },
        )
        .watch()
        .asyncMap((_) async => await _hydrate(await query.get()));
  }

  @override
  Stream<ReimbursementBatch?> watchBatch(String id) => _db
      .customSelect(
        'SELECT 1',
        readsFrom: {_db.reimbursementBatches, _db.batchReceipts, _db.receipts},
      )
      .watch()
      .asyncMap((_) => getBatch(id));

  @override
  Future<ReimbursementBatch?> getBatch(String id) async {
    final row = await _row(id);
    if (row == null) return null;
    return (await _hydrate([row])).single;
  }

  @override
  Stream<List<Receipt>> watchBatchReceipts(String id) => _db
      .customSelect(
        'SELECT 1',
        readsFrom: {
          _db.batchReceipts,
          _db.receipts,
          _db.attachments,
          _db.receiptTags,
        },
      )
      .watch()
      .asyncMap((_) async {
        final ids = await _memberIds(id);
        final receipts = <Receipt>[];
        for (final rid in ids) {
          final r = await _receipts.getReceipt(rid);
          if (r != null) receipts.add(r);
        }
        return receipts;
      });

  @override
  Future<ReimbursementBatch> createDraft(List<String> receiptIds) =>
      _db.transaction(() async {
        final now = _now();
        final id = newId();
        await _db
            .into(_db.reimbursementBatches)
            .insert(
              ReimbursementBatchesCompanion.insert(
                id: id,
                status: BatchStatus.draft,
                createdAt: now,
                updatedAt: now,
              ),
            );
        await _add(id, receiptIds);
        return (await getBatch(id))!;
      });

  @override
  Future<void> addReceipts(String batchId, List<String> receiptIds) =>
      _db.transaction(() async {
        await _requireStatus(batchId, BatchStatus.draft, 'add receipts to');
        await _add(batchId, receiptIds);
      });

  @override
  Future<void> removeReceipts(
    String batchId,
    List<String> receiptIds,
  ) => _db.transaction(() async {
    await _requireStatus(batchId, BatchStatus.draft, 'remove receipts from');
    final members = (await _memberIds(batchId)).toSet();
    for (final rid in receiptIds.toSet().where(members.contains)) {
      await (_db.delete(_db.batchReceipts)
            ..where((m) => m.batchId.equals(batchId) & m.receiptId.equals(rid)))
          .go();
      await _updateReceipt(rid, (r) => r.copyWith(reimbursementBatchId: null));
    }
    await _touch(batchId, totalCents: Value(await _liveTotal(batchId)));
  });

  @override
  Future<void> submit(
    String batchId, {
    required DateTime submittedDate,
    String? reference,
  }) => _db.transaction(() async {
    await _requireStatus(batchId, BatchStatus.draft, 'submit');
    final ids = await _memberIds(batchId);
    if (ids.isEmpty) throw const BatchException('The batch has no receipts.');
    for (final rid in ids) {
      await _updateReceipt(
        rid,
        (r) => r.copyWith(
          status: ReimbursementStatus.submitted,
          reimbursementBatchId: batchId,
        ),
      );
    }
    await _touch(
      batchId,
      status: BatchStatus.submitted,
      totalCents: Value(await _liveTotal(batchId)),
      submittedDate: Value(_dateOnly(submittedDate)),
      reference: Value(_blankToNull(reference)),
    );
  });

  @override
  Future<void> markReimbursed(
    String batchId, {
    required DateTime reimbursedDate,
    required int totalCents,
    Map<String, int> receiptAmounts = const {},
  }) => _db.transaction(() async {
    await _requireStatus(batchId, BatchStatus.submitted, 'mark reimbursed');
    final date = _dateOnly(reimbursedDate);
    for (final rid in await _memberIds(batchId)) {
      await _updateReceipt(
        rid,
        (r) => r.copyWith(
          status: ReimbursementStatus.reimbursed,
          reimbursedDate: date,
          reimbursedAmountCents: receiptAmounts[rid] ?? r.amountCents,
        ),
      );
    }
    await _touch(
      batchId,
      status: BatchStatus.reimbursed,
      reimbursedDate: Value(date),
      reimbursedCents: Value(totalCents),
    );
  });

  @override
  Future<void> revertToDraft(String batchId) => _db.transaction(() async {
    await _requireStatus(batchId, BatchStatus.submitted, 'revert');
    for (final rid in await _memberIds(batchId)) {
      await _updateReceipt(
        rid,
        (r) => r.copyWith(status: ReimbursementStatus.unreimbursed),
      );
    }
    await _touch(
      batchId,
      status: BatchStatus.draft,
      submittedDate: const Value(null),
      totalCents: Value(await _liveTotal(batchId)),
    );
  });

  @override
  Future<void> deleteDraft(String batchId) => _db.transaction(() async {
    await _requireStatus(batchId, BatchStatus.draft, 'delete');
    for (final rid in await _memberIds(batchId)) {
      await _updateReceipt(rid, (r) => r.copyWith(reimbursementBatchId: null));
    }
    await (_db.delete(
      _db.batchReceipts,
    )..where((m) => m.batchId.equals(batchId))).go();
    await _touch(batchId, deleted: true, totalCents: const Value(0));
  });

  @override
  Future<void> setPacket(String batchId, String? packet) =>
      _db.transaction(() async {
        await _require(batchId);
        await _touch(batchId, packet: Value(packet));
      });

  // Helpers.

  Future<BatchRow?> _row(String id) => (_db.select(
    _db.reimbursementBatches,
  )..where((b) => b.id.equals(id) & b.deleted.not())).getSingleOrNull();

  Future<BatchRow> _require(String id) async {
    final row = await _row(id);
    if (row == null) throw BatchException('No batch $id.');
    return row;
  }

  Future<void> _requireStatus(
    String id,
    BatchStatus status,
    String action,
  ) async {
    final row = await _require(id);
    if (row.status != status) {
      throw BatchException(
        "Can't $action a ${row.status.label.toLowerCase()} batch.",
      );
    }
  }

  /// Receipt ids of batch [id] in batch order (deleted receipts included).
  Future<List<String>> _memberIds(String id) async {
    final rows =
        await (_db.select(_db.batchReceipts)
              ..where((m) => m.batchId.equals(id))
              ..orderBy([(m) => OrderingTerm.asc(m.position)]))
            .get();
    return [for (final r in rows) r.receiptId];
  }

  /// Sum of the amounts of the non-deleted receipts in batch [id].
  Future<int> _liveTotal(String id) async {
    final row = await _db
        .customSelect(
          'SELECT coalesce(sum(r.amount_cents), 0) AS total '
          'FROM batch_receipts m JOIN receipts r ON r.id = m.receipt_id '
          'WHERE m.batch_id = ? AND r.deleted = 0',
          variables: [Variable<String>(id)],
        )
        .getSingle();
    return row.read<int>('total');
  }

  Future<void> _add(String batchId, List<String> receiptIds) async {
    final members = await _memberIds(batchId);
    var position =
        (await _db
                .customSelect(
                  'SELECT coalesce(max(position), -1) + 1 AS next '
                  'FROM batch_receipts WHERE batch_id = ?',
                  variables: [Variable<String>(batchId)],
                )
                .getSingle())
            .read<int>('next');
    final seen = members.toSet();
    for (final rid in receiptIds) {
      if (!seen.add(rid)) continue;
      final r = await _receipts.getReceipt(rid);
      if (r == null) throw BatchException('No receipt $rid.');
      if (r.reimbursementBatchId != null) {
        throw BatchException('Receipt $rid is already in another batch.');
      }
      if (r.status != ReimbursementStatus.unreimbursed) {
        throw BatchException(
          'Receipt $rid is ${r.status.label.toLowerCase()}, '
          'not unreimbursed.',
        );
      }
      await _db
          .into(_db.batchReceipts)
          .insert(
            BatchReceiptsCompanion.insert(
              batchId: batchId,
              receiptId: rid,
              position: position++,
            ),
          );
      await _receipts.save(r.copyWith(reimbursementBatchId: batchId));
    }
    await _touch(batchId, totalCents: Value(await _liveTotal(batchId)));
  }

  /// Applies [change] to receipt [id] and saves it; skips receipts that
  /// were deleted since joining the batch.
  Future<void> _updateReceipt(
    String id,
    Receipt Function(Receipt) change,
  ) async {
    final r = await _receipts.getReceipt(id);
    if (r == null) return;
    final changed = change(r);
    if (changed != r) await _receipts.save(changed);
  }

  Future<void> _touch(
    String id, {
    BatchStatus? status,
    bool? deleted,
    Value<int> totalCents = const Value.absent(),
    Value<DateTime?> submittedDate = const Value.absent(),
    Value<String?> reference = const Value.absent(),
    Value<DateTime?> reimbursedDate = const Value.absent(),
    Value<int?> reimbursedCents = const Value.absent(),
    Value<String?> packet = const Value.absent(),
  }) => (_db.update(_db.reimbursementBatches)..where((b) => b.id.equals(id)))
      .write(
        ReimbursementBatchesCompanion(
          status: Value.absentIfNull(status),
          deleted: Value.absentIfNull(deleted),
          totalCents: totalCents,
          submittedDate: submittedDate,
          reference: reference,
          reimbursedDate: reimbursedDate,
          reimbursedCents: reimbursedCents,
          packet: packet,
          updatedAt: Value(_now()),
          dirty: const Value(true),
        ),
      );

  Future<List<ReimbursementBatch>> _hydrate(List<BatchRow> rows) async {
    if (rows.isEmpty) return const [];
    final members = await (_db.select(
      _db.batchReceipts,
    )..where((m) => m.batchId.isIn([for (final r in rows) r.id]))).get();
    final byBatch = members.groupListsBy((m) => m.batchId);
    final result = <ReimbursementBatch>[];
    for (final row in rows) {
      final list = (byBatch[row.id] ?? const <BatchReceiptRow>[]).toList()
        ..sort((a, b) => a.position.compareTo(b.position));
      result.add(
        ReimbursementBatch(
          id: row.id,
          createdAt: row.createdAt.toUtc(),
          updatedAt: row.updatedAt.toUtc(),
          status: row.status,
          receiptIds: [for (final m in list) m.receiptId],
          totalCents: row.status == BatchStatus.draft
              ? await _liveTotal(row.id)
              : row.totalCents,
          submittedDate: row.submittedDate,
          reference: row.reference,
          reimbursedDate: row.reimbursedDate,
          reimbursedCents: row.reimbursedCents,
          packet: row.packet,
          deleted: row.deleted,
        ),
      );
    }
    return result;
  }

  static DateTime _dateOnly(DateTime d) => DateTime.utc(d.year, d.month, d.day);

  static String? _blankToNull(String? s) {
    final t = s?.trim();
    return t == null || t.isEmpty ? null : t;
  }
}
