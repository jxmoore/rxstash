import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/json_converters.dart';

part 'receipt.freezed.dart';
part 'receipt.g.dart';

/// Current version of the receipt.json schema (docs/PLAN.md section 4).
const int receiptSchemaVersion = 1;

/// A file attached to a receipt (photo, PDF, EOB...).
///
/// [file] is a name relative to the receipt's own folder, e.g. `img_1.jpg`.
@freezed
abstract class Attachment with _$Attachment {
  const factory({
    required String file,
    required String mime,
    @Default(AttachmentKind.receipt) AttachmentKind kind,

    /// 64-bit perceptual hash as 16 hex chars, for duplicate detection.
    String? phash,
  }) = _Attachment;

  factory fromJson(Map<String, Object?> json) => _$AttachmentFromJson(json);
}

/// Which fields came from on-device AI suggestions (M3).
@freezed
abstract class AiInfo with _$AiInfo {
  const factory({
    required String suggestedBy,
    @Default(<String>[]) List<String> acceptedFields,
  }) = _AiInfo;

  factory fromJson(Map<String, Object?> json) => _$AiInfoFromJson(json);
}

/// One HSA receipt. Serializes to the receipt.json shape stored in OneDrive.
///
/// Money is stored as integer cents to avoid floating-point rounding.
@freezed
abstract class Receipt with _$Receipt {
  const factory({
    /// ULID: sortable by creation time, generated on device.
    required String id,

    /// When the care or purchase happened (date only).
    @DateOnlyConverter() required DateTime serviceDate,

    /// Where: pharmacy, clinic, provider name.
    required String provider,

    /// What: short description of the item or service.
    required String description,

    /// A category id (`CategoryIds` or a custom category's id).
    required String category,

    /// Patient responsibility, in cents.
    required int amountCents,
    @UtcDateTimeConverter() required DateTime createdAt,
    @UtcDateTimeConverter() required DateTime updatedAt,
    @Default(receiptSchemaVersion) int schemaVersion,
    @Default('USD') String currency,
    @Default(PaymentMethod.personalCard) PaymentMethod paymentMethod,
    @Default(ReimbursementStatus.unreimbursed) ReimbursementStatus status,
    @DateOnlyConverter() DateTime? reimbursedDate,
    int? reimbursedAmountCents,
    String? reimbursementBatchId,
    @Default(<String>[]) List<String> tags,
    @Default('') String notes,
    @Default(<Attachment>[]) List<Attachment> attachments,
    AiInfo? ai,

    /// Device that made the last change, for sync diagnostics.
    String? updatedByDevice,

    /// Soft-delete tombstone so deletes sync between devices.
    @Default(false) bool deleted,
  }) = _Receipt;

  factory fromJson(Map<String, Object?> json) => _$ReceiptFromJson(json);
}
