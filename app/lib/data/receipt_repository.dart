import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:rxstash/data/local/converters.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/local/fts_query.dart';
import 'package:rxstash/data/local/receipt_mapping.dart';
import 'package:rxstash/data/receipt_filter.dart';
import 'package:rxstash/domain/receipt.dart';

/// Returns the current time; injectable so tests control `updatedAt`.
typedef Clock = DateTime Function();

DateTime _utcNow() => DateTime.now().toUtc();

/// Reads and writes receipts. The UI only talks to this (docs/PLAN.md §3).
abstract interface class ReceiptRepository {
  /// Live list of non-deleted receipts matching [filter].
  Stream<List<Receipt>> watchReceipts(ReceiptFilter filter);

  /// Live receipt with [id]; null if missing or soft-deleted.
  Stream<Receipt?> watchReceipt(String id);

  /// The receipt with [id]; null if missing or soft-deleted.
  Future<Receipt?> getReceipt(String id);

  /// Inserts or replaces [receipt], stamping `updatedAt` with the current
  /// time and marking it dirty for sync.
  Future<void> save(Receipt receipt);

  /// Marks the receipt deleted (a tombstone that syncs) and dirty.
  Future<void> softDelete(String id);

  /// Live, sorted list of every tag used by a non-deleted receipt.
  Stream<List<String>> watchAllTags();
}

/// [ReceiptRepository] backed by the local drift database.
class LocalReceiptRepository implements ReceiptRepository {
  new(this._db, {this._clock = _utcNow});

  final AppDatabase _db;
  final Clock _clock;

  /// Keeps `IN (...)` lists well under SQLite's variable limit.
  static const _chunkSize = 500;

  @override
  Stream<List<Receipt>> watchReceipts(ReceiptFilter filter) {
    final where = <String>['r.deleted = 0'];
    final variables = <Variable<Object>>[];

    void addIn<T extends Object>(String column, Iterable<T> values) {
      if (values.isEmpty) return;
      where.add('$column IN (${List.filled(values.length, '?').join(', ')})');
      variables.addAll(values.map(Variable<T>.new));
    }

    final match = buildFtsMatchQuery(filter.query);
    if (match != null) {
      where.add(
        'r.rowid IN (SELECT rowid FROM $receiptsFtsTable '
        'WHERE $receiptsFtsTable MATCH ?)',
      );
      variables.add(Variable<String>(match));
    }
    addIn(
      'substr(r.service_date, 1, 4)',
      filter.years.map((y) => y.toString().padLeft(4, '0')),
    );
    addIn('r.status', filter.statuses.map((s) => reimbursementStatusCodes[s]!));
    addIn('r.category', filter.categories.map((c) => receiptCategoryCodes[c]!));
    if (filter.tags.isNotEmpty) {
      final marks = List.filled(filter.tags.length, '?').join(', ');
      where.add(
        'EXISTS (SELECT 1 FROM receipt_tags t '
        'WHERE t.receipt_id = r.id AND t.tag IN ($marks))',
      );
      variables.addAll(filter.tags.map(Variable<String>.new));
    }

    final sql =
        'SELECT r.* FROM receipts r WHERE ${where.join(' AND ')} '
        'ORDER BY ${_orderBy(filter.sort)}';
    return _watchHydrated(sql, variables);
  }

  static String _orderBy(ReceiptSort sort) => switch (sort) {
    ReceiptSort.serviceDateDesc =>
      'r.service_date DESC, r.created_at DESC, r.id DESC',
    ReceiptSort.serviceDateAsc =>
      'r.service_date ASC, r.created_at ASC, r.id ASC',
    ReceiptSort.amountDesc =>
      'r.amount_cents DESC, r.service_date DESC, r.id DESC',
    ReceiptSort.amountAsc =>
      'r.amount_cents ASC, r.service_date DESC, r.id DESC',
    ReceiptSort.providerAsc =>
      'r.provider COLLATE NOCASE ASC, r.service_date DESC, r.id DESC',
    ReceiptSort.createdAtDesc => 'r.created_at DESC, r.id DESC',
  };

  @override
  Stream<Receipt?> watchReceipt(String id) => _watchHydrated(
    'SELECT r.* FROM receipts r WHERE r.id = ? AND r.deleted = 0',
    [Variable<String>(id)],
  ).map((list) => list.firstOrNull);

  @override
  Future<Receipt?> getReceipt(String id) async {
    final row = await (_db.select(
      _db.receipts,
    )..where((r) => r.id.equals(id) & r.deleted.not())).getSingleOrNull();
    if (row == null) return null;
    return (await _hydrate([row])).single;
  }

  @override
  Future<void> save(Receipt receipt) async {
    final stamped = receipt.copyWith(updatedAt: _clock().toUtc());
    await _db.transaction(() async {
      await _db
          .into(_db.receipts)
          .insertOnConflictUpdate(
            receiptToCompanion(stamped, dirty: const Value(true)),
          );
      await (_db.delete(
        _db.attachments,
      )..where((a) => a.receiptId.equals(receipt.id))).go();
      await (_db.delete(
        _db.receiptTags,
      )..where((t) => t.receiptId.equals(receipt.id))).go();
      await _db.batch((b) {
        b
          ..insertAll(_db.attachments, attachmentsToCompanions(stamped))
          ..insertAll(_db.receiptTags, tagsToCompanions(stamped));
      });
    });
  }

  @override
  Future<void> softDelete(String id) async {
    await (_db.update(_db.receipts)..where((r) => r.id.equals(id))).write(
      ReceiptsCompanion(
        deleted: const Value(true),
        dirty: const Value(true),
        updatedAt: Value(_clock().toUtc()),
      ),
    );
  }

  @override
  Stream<List<String>> watchAllTags() => _db
      .customSelect(
        'SELECT DISTINCT t.tag AS tag FROM receipt_tags t '
        'JOIN receipts r ON r.id = t.receipt_id '
        'WHERE r.deleted = 0 ORDER BY t.tag COLLATE NOCASE, t.tag',
        readsFrom: {_db.receipts, _db.receiptTags},
      )
      .watch()
      .map((rows) => [for (final row in rows) row.read<String>('tag')]);

  /// Watches a `SELECT r.* FROM receipts r ...` query and attaches each
  /// receipt's tags and attachments, re-emitting when any of them change.
  Stream<List<Receipt>> _watchHydrated(
    String sql,
    List<Variable<Object>> variables,
  ) => _db
      .customSelect(
        sql,
        variables: variables,
        readsFrom: {_db.receipts, _db.attachments, _db.receiptTags},
      )
      .watch()
      .asyncMap(
        (rows) =>
            _hydrate([for (final row in rows) _db.receipts.map(row.data)]),
      );

  Future<List<Receipt>> _hydrate(List<ReceiptRow> rows) async {
    if (rows.isEmpty) return const [];
    final ids = [for (final r in rows) r.id];
    final attachments = <AttachmentRow>[];
    final tags = <ReceiptTagRow>[];
    for (final chunk in ids.slices(_chunkSize)) {
      attachments.addAll(
        await (_db.select(
          _db.attachments,
        )..where((a) => a.receiptId.isIn(chunk))).get(),
      );
      tags.addAll(
        await (_db.select(
          _db.receiptTags,
        )..where((t) => t.receiptId.isIn(chunk))).get(),
      );
    }
    final attachmentsById = attachments.groupListsBy((a) => a.receiptId);
    final tagsById = tags.groupListsBy((t) => t.receiptId);
    return [
      for (final row in rows)
        receiptFromRows(
          row,
          attachments: attachmentsById[row.id] ?? const [],
          tags: tagsById[row.id] ?? const [],
        ),
    ];
  }
}
