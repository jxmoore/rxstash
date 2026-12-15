import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:rxstash/domain/json_converters.dart';

part 'reimbursement_batch.freezed.dart';
part 'reimbursement_batch.g.dart';

/// Where a reimbursement batch is in its lifecycle (docs/PLAN.md §7).
enum BatchStatus {
  /// Being assembled; receipts can be added and removed.
  @JsonValue('draft')
  draft('Draft'),

  /// Sent to the HSA provider; locked except for status changes.
  @JsonValue('submitted')
  submitted('Submitted'),

  /// The HSA paid it out.
  @JsonValue('reimbursed')
  reimbursed('Reimbursed');

  new(this.label);

  final String label;
}

/// A group of receipts claimed from the HSA together (#54).
///
/// Serializes to the `batches/<id>.json` shape in docs/PLAN.md §4, plus
/// `updatedAt`, `reimbursedDate`, `reimbursedCents` and `deleted`.
@freezed
abstract class ReimbursementBatch with _$ReimbursementBatch {
  const factory({
    /// ULID.
    required String id,
    @UtcDateTimeConverter() required DateTime createdAt,
    @UtcDateTimeConverter() required DateTime updatedAt,
    @Default(BatchStatus.draft) BatchStatus status,

    /// Receipts in the batch, in the order they were added.
    @Default(<String>[]) List<String> receiptIds,

    /// Sum of the receipts' amounts, in cents. For a draft it is computed
    /// live from the receipts; once submitted it is frozen.
    @Default(0) int totalCents,

    /// When the claim was sent to the HSA provider.
    @DateOnlyConverter() DateTime? submittedDate,

    /// Optional claim reference from the HSA provider.
    String? reference,

    /// When the HSA paid the batch.
    @DateOnlyConverter() DateTime? reimbursedDate,

    /// What the HSA paid for the whole batch, in cents.
    int? reimbursedCents,

    /// File name of the generated PDF packet, e.g.
    /// `rxstash-batch-2026-12-20.pdf`.
    String? packet,

    /// Soft-delete tombstone so deletes sync between devices.
    @Default(false) bool deleted,
  }) = _ReimbursementBatch;

  factory fromJson(Map<String, Object?> json) =>
      _$ReimbursementBatchFromJson(json);
}
