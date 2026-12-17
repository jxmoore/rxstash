/// Route paths and location builders. Navigate with these instead of
/// building strings, e.g. `context.go(Routes.receiptDetail(id))`.
abstract final class Routes {
  /// Home tab (dashboard).
  static const String home = '/';

  /// Receipts tab (list).
  static const String receipts = '/receipts';

  /// Manual entry of a new receipt (edit form with no id).
  static const String newReceipt = '/receipts/new';

  /// Full-screen capture flow, outside the tabs. Use `context.push` so
  /// back returns to where the user was.
  static const String capture = '/capture';

  /// Settings tab.
  static const String settings = '/settings';

  /// Reimburse tab: reimbursement batches (#54, #55).
  static const String reimburse = '/reimburse';

  /// One reimbursement batch.
  static String reimburseBatch(String id) =>
      '$reimburse/${Uri.encodeComponent(id)}';

  /// Path parameter name for a batch id.
  static const String batchIdParam = 'batchId';

  /// Full-screen export flow (#36, #37). Use `context.push`.
  static const String export = '/export';

  /// Full-screen import inbox: shared and watched-folder files (#57, #58).
  /// Use `context.push`.
  static const String inbox = '/inbox';

  /// Tags manager (#31).
  static const String settingsTags = '/settings/tags';

  /// Categories manager (#32).
  static const String settingsCategories = '/settings/categories';

  /// Watched-folder import settings, Windows only (#58).
  static const String settingsImport = '/settings/import';

  /// On-device AI settings (#47).
  static const String settingsAi = '/settings/ai';

  /// Detail of one receipt. On wide windows it shows next to the list.
  static String receiptDetail(String id) =>
      '$receipts/${Uri.encodeComponent(id)}';

  /// Edit form for one receipt.
  static String receiptEdit(String id) => '${receiptDetail(id)}/edit';

  /// Path parameter name for the receipt id.
  static const String idParam = 'id';
}

/// Tabs of the main shell, in display order.
enum AppTab {
  home(Routes.home),
  receipts(Routes.receipts),
  reimburse(Routes.reimburse),
  settings(Routes.settings);

  new(this.path);

  /// Root location of the tab.
  final String path;
}
