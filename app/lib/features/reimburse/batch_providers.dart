import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_filter.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';

/// Every non-deleted batch, newest first.
final StreamProvider<List<ReimbursementBatch>> batchesProvider =
    StreamProvider<List<ReimbursementBatch>>(
      (ref) => ref.watch(batchRepositoryProvider).watchBatches(),
    );

/// Live batch by id; null when it is missing or deleted.
final StreamProviderFamily<ReimbursementBatch?, String> batchByIdProvider =
    StreamProvider.autoDispose.family<ReimbursementBatch?, String>(
      (ref, id) => ref.watch(batchRepositoryProvider).watchBatch(id),
      retry: (_, _) => null,
    );

/// Live receipts of a batch, in batch order.
final StreamProviderFamily<List<Receipt>, String> batchReceiptsProvider =
    StreamProvider.autoDispose.family<List<Receipt>, String>(
      (ref, id) => ref.watch(batchRepositoryProvider).watchBatchReceipts(id),
      retry: (_, _) => null,
    );

/// Every unreimbursed receipt, oldest first, whether in a draft or not.
final StreamProvider<List<Receipt>> unreimbursedReceiptsProvider =
    StreamProvider<List<Receipt>>(
      (ref) => ref
          .watch(receiptRepositoryProvider)
          .watchReceipts(
            const ReceiptFilter(
              statuses: {ReimbursementStatus.unreimbursed},
              sort: ReceiptSort.serviceDateAsc,
            ),
          ),
    );

/// Unreimbursed receipts not in any batch: the ones a draft can take.
final Provider<AsyncValue<List<Receipt>>> availableReceiptsProvider =
    Provider<AsyncValue<List<Receipt>>>(
      (ref) => ref
          .watch(unreimbursedReceiptsProvider)
          .whenData(
            (list) => [
              for (final r in list)
                if (r.reimbursementBatchId == null) r,
            ],
          ),
    );

/// Totals for the Reimburse tab header.
class ReimburseSummary {
  const new({
    required this.outstandingCents,
    required this.outstandingCount,
    required this.inFlightCents,
    required this.inFlightCount,
  });

  /// Sum of every unreimbursed receipt (drafts included).
  final int outstandingCents;
  final int outstandingCount;

  /// Sum of the submitted batches' totals.
  final int inFlightCents;

  /// Number of submitted batches.
  final int inFlightCount;
}

/// Outstanding and in-flight totals; zeros until the data loads.
final Provider<ReimburseSummary> reimburseSummaryProvider =
    Provider<ReimburseSummary>((ref) {
      final receipts =
          ref.watch(unreimbursedReceiptsProvider).value ?? const <Receipt>[];
      final batches =
          ref.watch(batchesProvider).value ?? const <ReimbursementBatch>[];
      final submitted = [
        for (final b in batches)
          if (b.status == BatchStatus.submitted) b,
      ];
      return ReimburseSummary(
        outstandingCents: receipts.fold(0, (sum, r) => sum + r.amountCents),
        outstandingCount: receipts.length,
        inFlightCents: submitted.fold(0, (sum, b) => sum + b.totalCents),
        inFlightCount: submitted.length,
      );
    });
