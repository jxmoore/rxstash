import 'package:drift/drift.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/receipt_repository.dart' show Clock;
import 'package:rxstash/domain/category.dart';

DateTime _utcNow() => DateTime.now().toUtc();

/// What [CategoryRepository.remove] did.
enum CategoryRemoval {
  /// The category was custom and unused, so it is gone.
  deleted,

  /// The category is built in or still used by receipts, so it was hidden.
  hidden,
}

/// Reads and edits the category list (#32).
///
/// Changes stamp `updatedAt` and mark the row dirty for sync. Invalid input
/// (blank or duplicate label, unknown id, bad order) throws an
/// [ArgumentError].
abstract interface class CategoryRepository {
  /// Live list of every category, hidden ones included, by position.
  Stream<List<CategoryDef>> watchCategories();

  /// Every category, hidden ones included, by position.
  Future<List<CategoryDef>> getCategories();

  /// Live count of non-deleted receipts per category id. Ids with no
  /// receipts are absent. Includes ids that have no definition.
  Stream<Map<String, int>> watchUsage();

  /// Adds a custom category at the end of the list and returns it. Its id
  /// is derived from [label] (e.g. `Chiropractic` → `chiropractic`) and
  /// never changes afterwards.
  Future<CategoryDef> add(String label, {String? iconName});

  /// Changes the label of category [id]. Built-in ones can be renamed too.
  Future<void> rename(String id, String label);

  /// Changes the icon of category [id].
  Future<void> setIcon(String id, String? iconName);

  /// Puts the categories in the order of [orderedIds], which must list
  /// every category id (hidden ones included) exactly once.
  Future<void> reorder(List<String> orderedIds);

  /// Hides category [id] from pickers and filters, or shows it again.
  Future<void> setHidden(String id, {required bool hidden});

  /// Deletes category [id] if it is custom and no non-deleted receipt uses
  /// it; otherwise hides it.
  Future<CategoryRemoval> remove(String id);
}

/// [CategoryRepository] backed by the local drift database.
class LocalCategoryRepository implements CategoryRepository {
  new(this._db, {this._clock = _utcNow});

  final AppDatabase _db;
  final Clock _clock;

  SimpleSelectStatement<$CategoriesTable, CategoryRow> _ordered() =>
      _db.select(_db.categories)..orderBy([
        (c) => OrderingTerm.asc(c.position),
        (c) => OrderingTerm.asc(c.id),
      ]);

  @override
  Stream<List<CategoryDef>> watchCategories() =>
      _ordered().watch().map((rows) => rows.map(categoryFromRow).toList());

  @override
  Future<List<CategoryDef>> getCategories() async =>
      (await _ordered().get()).map(categoryFromRow).toList();

  @override
  Stream<Map<String, int>> watchUsage() => _db
      .customSelect(
        'SELECT category, COUNT(*) AS n FROM receipts '
        'WHERE deleted = 0 GROUP BY category',
        readsFrom: {_db.receipts},
      )
      .watch()
      .map(
        (rows) => {
          for (final row in rows)
            row.read<String>('category'): row.read<int>('n'),
        },
      );

  @override
  Future<CategoryDef> add(String label, {String? iconName}) => _db.transaction(
    () async {
      final existing = await getCategories();
      final trimmed = _checkLabel(label, existing);
      final ids = {for (final c in existing) c.id};
      final base = categoryIdFromLabel(trimmed);
      var id = base;
      for (var n = 2; ids.contains(id); n++) {
        id = '${base}_$n';
      }
      final position = existing.isEmpty
          ? 0
          : existing.map((c) => c.position).reduce((a, b) => a > b ? a : b) + 1;
      final def = CategoryDef(
        id: id,
        label: trimmed,
        position: position,
        iconName: iconName,
      );
      await _db
          .into(_db.categories)
          .insert(
            CategoriesCompanion.insert(
              id: id,
              label: trimmed,
              iconName: Value(iconName),
              position: position,
              updatedAt: _clock().toUtc(),
            ),
          );
      return def;
    },
  );

  @override
  Future<void> rename(String id, String label) => _db.transaction(() async {
    final existing = await getCategories();
    _require(id, existing);
    final trimmed = _checkLabel(label, existing, except: id);
    await _write(id, CategoriesCompanion(label: Value(trimmed)));
  });

  @override
  Future<void> setIcon(String id, String? iconName) =>
      _db.transaction(() async {
        _require(id, await getCategories());
        await _write(id, CategoriesCompanion(iconName: Value(iconName)));
      });

  @override
  Future<void> reorder(List<String> orderedIds) => _db.transaction(() async {
    final existing = await getCategories();
    final ids = {for (final c in existing) c.id};
    if (orderedIds.length != ids.length ||
        !ids.containsAll(orderedIds) ||
        orderedIds.toSet().length != orderedIds.length) {
      throw ArgumentError.value(
        orderedIds,
        'orderedIds',
        'Must list every category id exactly once',
      );
    }
    final current = {for (final c in existing) c.id: c.position};
    for (final (position, id) in orderedIds.indexed) {
      if (current[id] == position) continue;
      await _write(id, CategoriesCompanion(position: Value(position)));
    }
  });

  @override
  Future<void> setHidden(String id, {required bool hidden}) =>
      _db.transaction(() async {
        _require(id, await getCategories());
        await _write(id, CategoriesCompanion(hidden: Value(hidden)));
      });

  @override
  Future<CategoryRemoval> remove(String id) => _db.transaction(() async {
    final category = _require(id, await getCategories());
    final used = await _db
        .customSelect(
          'SELECT EXISTS (SELECT 1 FROM receipts '
          'WHERE category = ? AND deleted = 0) AS used',
          variables: [Variable<String>(id)],
        )
        .getSingle();
    if (category.builtIn || used.read<bool>('used')) {
      await _write(id, const CategoriesCompanion(hidden: Value(true)));
      return CategoryRemoval.hidden;
    }
    await (_db.delete(_db.categories)..where((c) => c.id.equals(id))).go();
    return CategoryRemoval.deleted;
  });

  Future<void> _write(String id, CategoriesCompanion changes) =>
      (_db.update(_db.categories)..where((c) => c.id.equals(id))).write(
        changes.copyWith(
          updatedAt: Value(_clock().toUtc()),
          dirty: const Value(true),
        ),
      );

  static CategoryDef _require(String id, List<CategoryDef> existing) {
    for (final c in existing) {
      if (c.id == id) return c;
    }
    throw ArgumentError.value(id, 'id', 'No such category');
  }

  /// [label] trimmed; throws if blank or already used (ignoring case) by a
  /// category other than [except].
  static String _checkLabel(
    String label,
    List<CategoryDef> existing, {
    String? except,
  }) {
    final trimmed = label.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(label, 'label', 'Must not be blank');
    }
    final lower = trimmed.toLowerCase();
    for (final c in existing) {
      if (c.id != except && c.label.toLowerCase() == lower) {
        throw ArgumentError.value(label, 'label', 'Already used by ${c.id}');
      }
    }
    return trimmed;
  }
}

/// A category id derived from [label]: lowercase ASCII letters and digits
/// joined by underscores, or `custom` when nothing is left.
String categoryIdFromLabel(String label) {
  final slug = label
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  return slug.isEmpty ? 'custom' : slug;
}

/// The domain [CategoryDef] for a `categories` row.
CategoryDef categoryFromRow(CategoryRow row) => CategoryDef(
  id: row.id,
  label: row.label,
  position: row.position,
  iconName: row.iconName,
  builtIn: row.builtIn,
  hidden: row.hidden,
);
