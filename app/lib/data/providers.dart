import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/receipt_repository.dart';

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
