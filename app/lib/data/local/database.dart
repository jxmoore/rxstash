import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rxstash/data/local/converters.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/imported_file.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';

part 'database.g.dart';

/// One row per receipt: every scalar field of `Receipt`, plus sync
/// bookkeeping (`etag`, `dirty`, `lastSyncedAt`).
///
/// Dates are text: `serviceDate` / `reimbursedDate` as `yyyy-MM-dd`, and
/// timestamps as ISO-8601 UTC (see `store_date_time_values_as_text` in
/// build.yaml). Money is integer cents.
@DataClassName('ReceiptRow')
@TableIndex(name: 'receipts_service_date', columns: {#serviceDate})
class Receipts extends Table {
  TextColumn get id => text()();
  IntColumn get schemaVersion =>
      integer().withDefault(const Constant(receiptSchemaVersion))();
  TextColumn get serviceDate => text().map(const DateOnlyColumnConverter())();
  TextColumn get provider => text()();
  TextColumn get description => text()();

  /// A category id; see `CategoryIds` and the [Categories] table.
  TextColumn get category => text()();
  IntColumn get amountCents => integer()();
  TextColumn get currency => text().withDefault(const Constant('USD'))();
  TextColumn get paymentMethod =>
      text().map(const JsonEnumConverter<PaymentMethod>(paymentMethodCodes))();
  TextColumn get status => text().map(
    const JsonEnumConverter<ReimbursementStatus>(reimbursementStatusCodes),
  )();
  TextColumn get reimbursedDate =>
      text().nullable().map(const DateOnlyColumnConverter())();
  IntColumn get reimbursedAmountCents => integer().nullable()();
  TextColumn get reimbursementBatchId => text().nullable()();
  TextColumn get notes => text().withDefault(const Constant(''))();

  /// `AiInfo` as JSON, or null.
  TextColumn get ai => text().nullable().map(const AiInfoConverter())();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  TextColumn get updatedByDevice => text().nullable()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  // Sync bookkeeping (M4).

  /// OneDrive etag of the last synced receipt.json.
  TextColumn get etag => text().nullable()();

  /// Changed locally since the last successful push.
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();
  DateTimeColumn get lastSyncedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Files attached to a receipt, in display order ([position]).
@DataClassName('AttachmentRow')
class Attachments extends Table {
  TextColumn get receiptId =>
      text().references(Receipts, #id, onDelete: KeyAction.cascade)();
  IntColumn get position => integer()();
  TextColumn get file => text()();
  TextColumn get mime => text()();
  TextColumn get kind => text().map(
    const JsonEnumConverter<AttachmentKind>(attachmentKindCodes),
  )();
  TextColumn get phash => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {receiptId, position};
}

/// Tags of a receipt, in the order they were entered ([position]).
@DataClassName('ReceiptTagRow')
@TableIndex(name: 'receipt_tags_tag', columns: {#tag})
class ReceiptTags extends Table {
  TextColumn get receiptId =>
      text().references(Receipts, #id, onDelete: KeyAction.cascade)();
  TextColumn get tag => text()();
  IntColumn get position => integer()();

  @override
  Set<Column<Object>> get primaryKey => {receiptId, tag};
}

/// The editable category list (#32), seeded with `defaultCategories`.
@DataClassName('CategoryRow')
class Categories extends Table {
  TextColumn get id => text()();
  TextColumn get label => text()();
  TextColumn get iconName => text().nullable()();
  BoolColumn get builtIn => boolean().withDefault(const Constant(false))();
  BoolColumn get hidden => boolean().withDefault(const Constant(false))();
  IntColumn get position => integer()();
  DateTimeColumn get updatedAt => dateTime()();

  /// Changed locally since the last push of `settings/categories.json`.
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Reimbursement batches (#54), mirroring `batches/<id>.json`.
@DataClassName('BatchRow')
class ReimbursementBatches extends Table {
  @override
  String get tableName => 'batches';

  TextColumn get id => text()();
  TextColumn get status =>
      text().map(const JsonEnumConverter<BatchStatus>(batchStatusCodes))();

  /// Frozen once submitted; refreshed on every change while a draft.
  IntColumn get totalCents => integer().withDefault(const Constant(0))();
  TextColumn get submittedDate =>
      text().nullable().map(const DateOnlyColumnConverter())();
  TextColumn get reference => text().nullable()();
  TextColumn get reimbursedDate =>
      text().nullable().map(const DateOnlyColumnConverter())();
  IntColumn get reimbursedCents => integer().nullable()();
  TextColumn get packet => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  // Sync bookkeeping (M4), as on receipts.
  TextColumn get etag => text().nullable()();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();
  DateTimeColumn get lastSyncedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Receipts of a batch, in the order they were added ([position]).
@DataClassName('BatchReceiptRow')
@TableIndex(name: 'batch_receipts_receipt', columns: {#receiptId})
class BatchReceipts extends Table {
  TextColumn get batchId => text().references(
    ReimbursementBatches,
    #id,
    onDelete: KeyAction.cascade,
  )();
  TextColumn get receiptId =>
      text().references(Receipts, #id, onDelete: KeyAction.cascade)();
  IntColumn get position => integer()();

  @override
  Set<Column<Object>> get primaryKey => {batchId, receiptId};
}

/// Files already imported or dismissed (#57, #58), by content hash.
/// Local-only.
@DataClassName('ImportedFileRow')
class ImportedFiles extends Table {
  TextColumn get sha256 => text()();
  TextColumn get originalPath => text()();
  TextColumn get source =>
      text().map(const JsonEnumConverter<ImportSource>(importSourceCodes))();
  DateTimeColumn get importedAt => dateTime()();
  TextColumn get receiptId => text().nullable()();
  BoolColumn get dismissed => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => {sha256};
}

/// Name of the FTS5 table over provider, description, notes and tags.
///
/// Its rowid is the rowid of the matching `receipts` row. Triggers keep it
/// in sync with `receipts` and `receipt_tags`.
const String receiptsFtsTable = 'receipts_fts';

/// Statements that create the full-text index and its sync triggers.
const List<String> searchIndexStatements = [
  '''
CREATE VIRTUAL TABLE receipts_fts USING fts5(
  provider, description, notes, tags,
  tokenize = 'unicode61 remove_diacritics 2'
)''',
  '''
CREATE TRIGGER receipts_fts_after_insert AFTER INSERT ON receipts BEGIN
  INSERT INTO receipts_fts(rowid, provider, description, notes, tags)
  VALUES (
    new.rowid, new.provider, new.description, new.notes,
    (SELECT coalesce(group_concat(tag, ' '), '')
       FROM receipt_tags WHERE receipt_id = new.id)
  );
END''',
  '''
CREATE TRIGGER receipts_fts_after_update
AFTER UPDATE OF provider, description, notes ON receipts BEGIN
  UPDATE receipts_fts
     SET provider = new.provider,
         description = new.description,
         notes = new.notes
   WHERE rowid = new.rowid;
END''',
  '''
CREATE TRIGGER receipts_fts_after_delete AFTER DELETE ON receipts BEGIN
  DELETE FROM receipts_fts WHERE rowid = old.rowid;
END''',
  '''
CREATE TRIGGER receipt_tags_fts_after_insert AFTER INSERT ON receipt_tags BEGIN
  UPDATE receipts_fts
     SET tags = (SELECT coalesce(group_concat(tag, ' '), '')
                   FROM receipt_tags WHERE receipt_id = new.receipt_id)
   WHERE rowid = (SELECT rowid FROM receipts WHERE id = new.receipt_id);
END''',
  '''
CREATE TRIGGER receipt_tags_fts_after_delete AFTER DELETE ON receipt_tags BEGIN
  UPDATE receipts_fts
     SET tags = (SELECT coalesce(group_concat(tag, ' '), '')
                   FROM receipt_tags WHERE receipt_id = old.receipt_id)
   WHERE rowid = (SELECT rowid FROM receipts WHERE id = old.receipt_id);
END''',
];

/// The local SQLite database (docs/PLAN.md section 4).
@DriftDatabase(
  tables: [
    Receipts,
    Attachments,
    ReceiptTags,
    Categories,
    ReimbursementBatches,
    BatchReceipts,
    ImportedFiles,
  ],
)
class AppDatabase extends _$AppDatabase {
  /// Opens the app's database file, or [executor] if given
  /// (e.g. `NativeDatabase.memory()` in tests).
  new([QueryExecutor? executor]) : super(executor ?? _openDefault());

  static QueryExecutor _openDefault() => driftDatabase(
    name: 'rxstash',
    native: const DriftNativeOptions(
      databaseDirectory: getApplicationSupportDirectory,
    ),
  );

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      for (final statement in searchIndexStatements) {
        await customStatement(statement);
      }
      await _seedCategories();
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        // M2: custom categories.
        await m.createTable(categories);
        await _seedCategories();
        await m.createTable(reimbursementBatches);
        await m.createTable(batchReceipts);
        await m.createIndex(batchReceiptsReceipt);
        await m.createTable(importedFiles);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  /// Inserts [defaultCategories], keeping any that already exist.
  Future<void> _seedCategories() async {
    final now = DateTime.now().toUtc();
    await batch((b) {
      b.insertAll(categories, [
        for (final c in defaultCategories)
          CategoriesCompanion.insert(
            id: c.id,
            label: c.label,
            iconName: Value(c.iconName),
            builtIn: const Value(true),
            position: c.position,
            updatedAt: now,
          ),
      ], mode: InsertMode.insertOrIgnore);
    });
  }
}
