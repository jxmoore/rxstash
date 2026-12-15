import 'package:drift/drift.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/receipt_repository.dart' show Clock;
import 'package:rxstash/domain/imported_file.dart';

DateTime _utcNow() => DateTime.now().toUtc();

/// Remembers which files (by SHA-256) were imported or dismissed, so the
/// share target and the watched-folder inbox (#57, #58) don't offer the
/// same file twice. Hashes are compared lowercase.
abstract interface class ImportRegistry {
  /// Whether [sha256] was recorded, imported or dismissed.
  Future<bool> isKnown(String sha256);

  /// Which of [hashes] are known; handy for filtering a folder listing.
  Future<Set<String>> knownAmong(Iterable<String> hashes);

  /// The record for [sha256], or null.
  Future<ImportedFile?> get(String sha256);

  /// Records that [sha256] was imported (into [receiptId], if any). A
  /// file recorded again keeps its first `importedAt`; its path, source
  /// and receipt are updated and it is no longer dismissed.
  Future<void> record({
    required String sha256,
    required String originalPath,
    required ImportSource source,
    String? receiptId,
  });

  /// Marks [sha256] as dismissed, recording it first if it is new.
  Future<void> dismiss(
    String sha256, {
    String originalPath = '',
    ImportSource source = ImportSource.watched,
  });
}

/// [ImportRegistry] backed by the local drift database.
class LocalImportRegistry implements ImportRegistry {
  new(this._db, {this._clock = _utcNow});

  final AppDatabase _db;
  final Clock _clock;

  static String _key(String sha256) => sha256.trim().toLowerCase();

  @override
  Future<bool> isKnown(String sha256) async => await get(sha256) != null;

  @override
  Future<Set<String>> knownAmong(Iterable<String> hashes) async {
    final keys = {for (final h in hashes) _key(h)}.toList();
    final known = <String>{};
    for (var i = 0; i < keys.length; i += 500) {
      final chunk = keys.sublist(
        i,
        i + 500 > keys.length ? keys.length : i + 500,
      );
      final rows = await (_db.select(
        _db.importedFiles,
      )..where((f) => f.sha256.isIn(chunk))).get();
      known.addAll(rows.map((r) => r.sha256));
    }
    return known;
  }

  @override
  Future<ImportedFile?> get(String sha256) async {
    final row = await (_db.select(
      _db.importedFiles,
    )..where((f) => f.sha256.equals(_key(sha256)))).getSingleOrNull();
    return row == null ? null : _fromRow(row);
  }

  @override
  Future<void> record({
    required String sha256,
    required String originalPath,
    required ImportSource source,
    String? receiptId,
  }) => _db
      .into(_db.importedFiles)
      .insert(
        ImportedFilesCompanion.insert(
          sha256: _key(sha256),
          originalPath: originalPath,
          source: source,
          importedAt: _clock().toUtc(),
          receiptId: Value(receiptId),
        ),
        onConflict: DoUpdate(
          (_) => ImportedFilesCompanion(
            originalPath: Value(originalPath),
            source: Value(source),
            receiptId: Value(receiptId),
            dismissed: const Value(false),
          ),
        ),
      );

  @override
  Future<void> dismiss(
    String sha256, {
    String originalPath = '',
    ImportSource source = ImportSource.watched,
  }) => _db
      .into(_db.importedFiles)
      .insert(
        ImportedFilesCompanion.insert(
          sha256: _key(sha256),
          originalPath: originalPath,
          source: source,
          importedAt: _clock().toUtc(),
          dismissed: const Value(true),
        ),
        onConflict: DoUpdate(
          (_) => const ImportedFilesCompanion(dismissed: Value(true)),
        ),
      );

  static ImportedFile _fromRow(ImportedFileRow row) => ImportedFile(
    sha256: row.sha256,
    originalPath: row.originalPath,
    source: row.source,
    importedAt: row.importedAt.toUtc(),
    receiptId: row.receiptId,
    dismissed: row.dismissed,
  );
}
