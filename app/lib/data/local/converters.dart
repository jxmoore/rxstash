import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/imported_file.dart';
import 'package:rxstash/domain/json_converters.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';

/// Stores a date (no time) as `yyyy-MM-dd` text, same as receipt.json.
///
/// The text form sorts chronologically and makes year filters a `substr`.
class DateOnlyColumnConverter extends TypeConverter<DateTime, String> {
  const new();

  static const _json = DateOnlyConverter();

  @override
  DateTime fromSql(String fromDb) => _json.fromJson(fromDb);

  @override
  String toSql(DateTime value) => _json.toJson(value);
}

/// Stores an enum as the same string code receipt.json uses
/// (e.g. `mental_health`), so the database mirrors the JSON.
class JsonEnumConverter<T extends Enum> extends TypeConverter<T, String> {
  const new(this.codes);

  /// Every enum value and its JSON code.
  final Map<T, String> codes;

  @override
  T fromSql(String fromDb) {
    for (final entry in codes.entries) {
      if (entry.value == fromDb) return entry.key;
    }
    throw ArgumentError.value(fromDb, 'fromDb', 'Unknown $T code');
  }

  @override
  String toSql(T value) => codes[value]!;
}

const Map<PaymentMethod, String> paymentMethodCodes = {
  PaymentMethod.hsaCard: 'hsa_card',
  PaymentMethod.personalCard: 'personal_card',
  PaymentMethod.cash: 'cash',
  PaymentMethod.check: 'check',
  PaymentMethod.other: 'other',
};

const Map<ReimbursementStatus, String> reimbursementStatusCodes = {
  ReimbursementStatus.unreimbursed: 'unreimbursed',
  ReimbursementStatus.submitted: 'submitted',
  ReimbursementStatus.reimbursed: 'reimbursed',
  ReimbursementStatus.paidWithHsa: 'paid_with_hsa',
};

const Map<BatchStatus, String> batchStatusCodes = {
  BatchStatus.draft: 'draft',
  BatchStatus.submitted: 'submitted',
  BatchStatus.reimbursed: 'reimbursed',
};

const Map<ImportSource, String> importSourceCodes = {
  ImportSource.share: 'share',
  ImportSource.watched: 'watched',
  ImportSource.manual: 'manual',
};

const Map<AttachmentKind, String> attachmentKindCodes = {
  AttachmentKind.receipt: 'receipt',
  AttachmentKind.eob: 'eob',
  AttachmentKind.other: 'other',
};

/// Stores [AiInfo] as a small JSON object in a text column.
class AiInfoConverter extends TypeConverter<AiInfo, String> {
  const new();

  @override
  AiInfo fromSql(String fromDb) =>
      AiInfo.fromJson(jsonDecode(fromDb) as Map<String, Object?>);

  @override
  String toSql(AiInfo value) => jsonEncode(value.toJson());
}
