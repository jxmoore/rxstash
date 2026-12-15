import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:rxstash/data/duplicate_matcher.dart';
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

  /// Saves every receipt in [receipts] like [save], in one transaction
  /// (bulk actions, #34).
  Future<void> saveAll(List<Receipt> receipts);

  /// Marks the receipt deleted (a tombstone that syncs) and dirty.
  Future<void> softDelete(String id);

  /// Live, sorted list of every tag used by a non-deleted receipt.
  Stream<List<String>> watchAllTags();

  // Tags (#31). Each changed receipt is marked dirty with a new
  // `updatedAt`; soft-deleted receipts are left alone. Each returns the
  // number of receipts changed.

  /// Live list of every tag on a non-deleted receipt with its receipt
  /// count, sorted by tag (case-insensitive).
  Stream<List<TagUsage>> watchTagUsage();

  /// Renames tag [from] to [to] (trimmed) on every receipt. Receipts that
  /// already have [to] just lose [from], so this also merges. Throws an
  /// [ArgumentError] if [to] is blank.
  Future<int> renameTag(String from, String to);

  /// Replaces every tag in [from] with [into] on every receipt.
  Future<int> mergeTags(List<String> from, String into);

  /// Removes [tag] from every receipt.
  Future<int> deleteTag(String tag);

  // Attachments (#35). Only the receipt's attachment list changes; copying
  // or deleting the files (ImageStore) is up to the caller. Each throws an
  // [ArgumentError] for a missing or soft-deleted receipt.

  /// Appends [attachments] after the existing ones. Throws an
  /// [ArgumentError] if a file name is already used on the receipt.
  Future<void> addAttachments(String receiptId, List<Attachment> attachments);

  /// Removes the attachment named [file]; no-op if there is none.
  Future<void> removeAttachment(String receiptId, String file);

  /// Puts the attachments in the order of [files], which must list every
  /// attachment's file name exactly once.
  Future<void> reorderAttachments(String receiptId, List<String> files);

  /// Existing non-deleted receipts (other than [receipt] itself) that may
  /// duplicate [receipt] (#56), most convincing first. [receipt] need not
  /// be saved yet. See [duplicateReasons] for the rules.
  Future<List<DuplicateMatch>> findDuplicateCandidates(Receipt receipt);
}

/// A tag and how many non-deleted receipts use it.
typedef TagUsage = ({String tag, int count});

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
    addIn('r.category', filter.categories);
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
  Future<void> saveAll(List<Receipt> receipts) => _db.transaction(() async {
    for (final r in receipts) {
      await save(r);
    }
  });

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

  @override
  Stream<List<TagUsage>> watchTagUsage() => _db
      .customSelect(
        'SELECT t.tag AS tag, COUNT(*) AS n FROM receipt_tags t '
        'JOIN receipts r ON r.id = t.receipt_id '
        'WHERE r.deleted = 0 GROUP BY t.tag '
        'ORDER BY t.tag COLLATE NOCASE, t.tag',
        readsFrom: {_db.receipts, _db.receiptTags},
      )
      .watch()
      .map(
        (rows) => [
          for (final row in rows)
            (tag: row.read<String>('tag'), count: row.read<int>('n')),
        ],
      );

  @override
  Future<int> renameTag(String from, String to) => mergeTags([from], to);

  @override
  Future<int> mergeTags(List<String> from, String into) async {
    final target = into.trim();
    if (target.isEmpty) {
      throw ArgumentError.value(into, 'into', 'Tag must not be blank');
    }
    final sources = {...from}..remove(target);
    if (sources.isEmpty) return 0;
    return await _updateTagged(sources, (tags) {
      final seen = <String>{};
      final result = <String>[];
      for (final t in tags) {
        final renamed = sources.contains(t) ? target : t;
        if (seen.add(renamed)) result.add(renamed);
      }
      return result;
    });
  }

  @override
  Future<int> deleteTag(String tag) => _updateTagged(
    {tag},
    (tags) => [
      for (final t in tags)
        if (t != tag) t,
    ],
  );

  /// Applies [change] to the tags of every non-deleted receipt that has
  /// one of [tags], in one transaction.
  Future<int> _updateTagged(
    Set<String> tags,
    List<String> Function(List<String> tags) change,
  ) => _db.transaction(() async {
    final rows = await _db
        .customSelect(
          'SELECT DISTINCT t.receipt_id AS id FROM receipt_tags t '
          'JOIN receipts r ON r.id = t.receipt_id '
          'WHERE r.deleted = 0 AND t.tag IN '
          '(${List.filled(tags.length, '?').join(', ')})',
          variables: [for (final t in tags) Variable<String>(t)],
        )
        .get();
    for (final row in rows) {
      await _update(
        row.read<String>('id'),
        (r) => r.copyWith(tags: change(r.tags)),
      );
    }
    return rows.length;
  });

  @override
  Future<void> addAttachments(String receiptId, List<Attachment> attachments) =>
      _update(receiptId, (r) {
        final files = {for (final a in r.attachments) a.file};
        for (final a in attachments) {
          if (!files.add(a.file)) {
            throw ArgumentError.value(
              a.file,
              'attachments',
              'File name already used on receipt $receiptId',
            );
          }
        }
        return r.copyWith(attachments: [...r.attachments, ...attachments]);
      });

  @override
  Future<void> removeAttachment(String receiptId, String file) =>
      _update(receiptId, (r) {
        if (!r.attachments.any((a) => a.file == file)) return null;
        return r.copyWith(
          attachments: [
            for (final a in r.attachments)
              if (a.file != file) a,
          ],
        );
      });

  @override
  Future<void> reorderAttachments(String receiptId, List<String> files) =>
      _update(receiptId, (r) {
        final byFile = {for (final a in r.attachments) a.file: a};
        if (files.length != byFile.length ||
            files.toSet().length != files.length ||
            !files.every(byFile.containsKey)) {
          throw ArgumentError.value(
            files,
            'files',
            'Must list every attachment of $receiptId exactly once',
          );
        }
        return r.copyWith(attachments: [for (final f in files) byFile[f]!]);
      });

  @override
  Future<List<DuplicateMatch>> findDuplicateCandidates(Receipt receipt) async {
    const dates = DateOnlyColumnConverter();
    const window = Duration(days: duplicateDateWindowDays);
    final where = ['(r.amount_cents = ? AND r.service_date BETWEEN ? AND ?)'];
    final variables = <Variable<Object>>[
      Variable<int>(receipt.amountCents),
      Variable<String>(dates.toSql(receipt.serviceDate.subtract(window))),
      Variable<String>(dates.toSql(receipt.serviceDate.add(window))),
    ];
    if (receipt.attachments.any((a) => a.phash != null)) {
      where.add(
        'EXISTS (SELECT 1 FROM attachments a '
        'WHERE a.receipt_id = r.id AND a.phash IS NOT NULL)',
      );
    }
    final rows = await _db
        .customSelect(
          'SELECT r.* FROM receipts r WHERE r.deleted = 0 AND r.id != ? '
          'AND (${where.join(' OR ')})',
          variables: [Variable<String>(receipt.id), ...variables],
          readsFrom: {_db.receipts, _db.attachments},
        )
        .get();
    final candidates = await _hydrate([
      for (final row in rows) _db.receipts.map(row.data),
    ]);
    final matches = [
      for (final c in candidates)
        if (duplicateReasons(receipt, c) case final reasons
            when reasons.isNotEmpty)
          DuplicateMatch(c, reasons),
    ]..sort((a, b) => compareDuplicateMatches(receipt, a, b));
    return matches;
  }

  /// Loads receipt [id], applies [change] and saves the result (stamped
  /// and dirty) in one transaction. [change] returning null means "no
  /// change". Throws an [ArgumentError] if the receipt is missing or
  /// soft-deleted.
  Future<void> _update(String id, Receipt? Function(Receipt) change) =>
      _db.transaction(() async {
        final current = await getReceipt(id);
        if (current == null) {
          throw ArgumentError.value(id, 'id', 'No such receipt');
        }
        final changed = change(current);
        if (changed != null && changed != current) await save(changed);
      });
}
