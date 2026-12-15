import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rxstash/data/local/converters.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';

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
  TextColumn get category => text().map(
    const JsonEnumConverter<ReceiptCategory>(receiptCategoryCodes),
  )();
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
@DriftDatabase(tables: [Receipts, Attachments, ReceiptTags])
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
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      for (final statement in searchIndexStatements) {
        await customStatement(statement);
      }
    },
    onUpgrade: (m, from, to) async {
      // Add steps here as schemaVersion grows, e.g.
      // if (from < 2) await m.addColumn(receipts, receipts.someColumn);
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
