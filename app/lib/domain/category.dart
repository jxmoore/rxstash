import 'package:freezed_annotation/freezed_annotation.dart';

part 'category.freezed.dart';
part 'category.g.dart';

/// Ids of the built-in categories. A receipt's `category` is one of these
/// or the id of a custom category.
abstract final class CategoryIds {
  static const String medical = 'medical';
  static const String dental = 'dental';
  static const String vision = 'vision';
  static const String pharmacy = 'pharmacy';
  static const String otc = 'otc';
  static const String mentalHealth = 'mental_health';
  static const String other = 'other';
}

/// One entry of the editable category list (#32).
///
/// Serializes to an entry of `settings/categories.json`. [iconName] is a
/// key of the app's icon set (see `lib/app/category_icons.dart`), not a
/// Flutter type, so the domain stays UI-free.
@freezed
abstract class CategoryDef with _$CategoryDef {
  const factory({
    /// Stable id stored on receipts, e.g. `pharmacy`. Never changes.
    required String id,

    /// What the UI shows; editable.
    required String label,

    /// Display order, ascending.
    required int position,
    String? iconName,

    /// One of the defaults; built-in categories can be hidden but not
    /// deleted.
    @Default(false) bool builtIn,

    /// Hidden categories are left out of pickers and filters but still
    /// label the receipts that use them.
    @Default(false) bool hidden,
  }) = _CategoryDef;

  factory fromJson(Map<String, Object?> json) => _$CategoryDefFromJson(json);

  /// A stand-in for an id with no definition (e.g. a category deleted on
  /// another device): labelled with the id itself.
  factory unknown(String id) =>
      CategoryDef(id: id, label: id, position: 1 << 30);
}

/// The categories every new database starts with, in display order.
const List<CategoryDef> defaultCategories = [
  CategoryDef(
    id: CategoryIds.medical,
    label: 'Medical',
    position: 0,
    iconName: 'medical_services',
    builtIn: true,
  ),
  CategoryDef(
    id: CategoryIds.dental,
    label: 'Dental',
    position: 1,
    iconName: 'health_and_safety',
    builtIn: true,
  ),
  CategoryDef(
    id: CategoryIds.vision,
    label: 'Vision',
    position: 2,
    iconName: 'visibility',
    builtIn: true,
  ),
  CategoryDef(
    id: CategoryIds.pharmacy,
    label: 'Pharmacy',
    position: 3,
    iconName: 'local_pharmacy',
    builtIn: true,
  ),
  CategoryDef(
    id: CategoryIds.otc,
    label: 'Over the counter',
    position: 4,
    iconName: 'medication',
    builtIn: true,
  ),
  CategoryDef(
    id: CategoryIds.mentalHealth,
    label: 'Mental health',
    position: 5,
    iconName: 'psychology',
    builtIn: true,
  ),
  CategoryDef(
    id: CategoryIds.other,
    label: 'Other',
    position: 6,
    iconName: 'receipt_long',
    builtIn: true,
  ),
];

/// Resolves category ids to definitions, for widgets that only have a
/// receipt's `category` string.
class CategoryLookup {
  /// [categories] in any order; they are sorted by position.
  new(Iterable<CategoryDef> categories)
    : all = List.unmodifiable(
        categories.toList()..sort((a, b) => a.position.compareTo(b.position)),
      ) {
    for (final c in all) {
      _byId[c.id] = c;
    }
  }

  /// Every category, hidden ones included, in display order.
  final List<CategoryDef> all;
  final Map<String, CategoryDef> _byId = {};

  /// Categories to offer in pickers and filters.
  List<CategoryDef> get visible => [
    for (final c in all)
      if (!c.hidden) c,
  ];

  /// The definition of [id], or [CategoryDef.unknown] for an unknown id.
  CategoryDef byId(String id) => _byId[id] ?? CategoryDef.unknown(id);

  /// Label for [id]; the id itself when unknown.
  String labelOf(String id) => byId(id).label;

  /// Picker choices for a receipt currently in [current]: the visible
  /// categories, plus [current] if it is hidden or unknown (so editing a
  /// receipt never silently changes its category).
  List<CategoryDef> choicesFor(String? current) {
    final choices = visible;
    if (current != null && !choices.any((c) => c.id == current)) {
      choices.add(byId(current));
    }
    return choices;
  }
}
