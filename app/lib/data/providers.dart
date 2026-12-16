import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/data/batch_repository.dart';
import 'package:rxstash/data/category_repository.dart';
import 'package:rxstash/data/import_registry.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/category.dart';

/// The app's local database, closed when the provider is disposed.
///
/// Override in tests with an in-memory database, e.g.
/// `overrideWithValue(AppDatabase(NativeDatabase.memory()))`.
final Provider<AppDatabase> appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

/// The receipt repository the UI reads and writes through.
final Provider<ReceiptRepository> receiptRepositoryProvider =
    Provider<ReceiptRepository>(
      (ref) => LocalReceiptRepository(ref.watch(appDatabaseProvider)),
    );

/// The category list repository (#32).
final Provider<CategoryRepository> categoryRepositoryProvider =
    Provider<CategoryRepository>(
      (ref) => LocalCategoryRepository(ref.watch(appDatabaseProvider)),
    );

/// Live category list, hidden ones included, in display order.
final StreamProvider<List<CategoryDef>> categoriesProvider =
    StreamProvider<List<CategoryDef>>(
      (ref) => ref.watch(categoryRepositoryProvider).watchCategories(),
    );

/// Resolves category ids for display. Uses [defaultCategories] until the
/// list has loaded (and if it fails), so widgets can read it synchronously.
final Provider<CategoryLookup> categoryLookupProvider =
    Provider<CategoryLookup>(
      (ref) => CategoryLookup(
        ref.watch(categoriesProvider).value ?? defaultCategories,
      ),
    );

/// Reimbursement batches (#54).
final Provider<BatchRepository> batchRepositoryProvider =
    Provider<BatchRepository>(
      (ref) => LocalBatchRepository(ref.watch(appDatabaseProvider)),
    );

/// Registry of imported and dismissed files (#57, #58).
final Provider<ImportRegistry> importRegistryProvider =
    Provider<ImportRegistry>(
      (ref) => LocalImportRegistry(ref.watch(appDatabaseProvider)),
    );
