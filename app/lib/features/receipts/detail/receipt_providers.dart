import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/receipt.dart';

/// Live receipt by id; null when it is missing or soft-deleted.
///
/// Errors are not retried: the detail screen shows them instead.
final StreamProviderFamily<Receipt?, String> receiptByIdProvider =
    StreamProvider.autoDispose.family<Receipt?, String>(
      (ref, id) => ref.watch(receiptRepositoryProvider).watchReceipt(id),
      retry: (_, _) => null,
    );
