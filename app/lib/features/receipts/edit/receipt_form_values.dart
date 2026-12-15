import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/receipt_validation.dart';
import 'package:rxstash/features/receipts/edit/money_input.dart';

/// Today's local date as a UTC midnight, the shape `serviceDate` uses.
DateTime todayAsServiceDate([DateTime? now]) {
  final local = now ?? DateTime.now();
  return DateTime.utc(local.year, local.month, local.day);
}

/// A snapshot of the fields the receipt form edits.
///
/// The amount is kept as typed text so the form can tell "not a number"
/// apart from "zero".
@immutable
class ReceiptFormValues {
  const new({
    required this.serviceDate,
    this.provider = '',
    this.description = '',
    this.category = CategoryIds.medical,
    this.amountText = '',
    this.paymentMethod = PaymentMethod.personalCard,
    this.tags = const [],
    this.notes = '',
  });

  /// The form's values for an existing receipt.
  factory fromReceipt(Receipt receipt) => ReceiptFormValues(
    serviceDate: receipt.serviceDate,
    provider: receipt.provider,
    description: receipt.description,
    category: receipt.category,
    amountText: formatCentsForInput(receipt.amountCents),
    paymentMethod: receipt.paymentMethod,
    tags: receipt.tags,
    notes: receipt.notes,
  );

  /// Service date, as a UTC midnight.
  final DateTime serviceDate;
  final String provider;
  final String description;

  /// A category id.
  final String category;
  final String amountText;
  final PaymentMethod paymentMethod;
  final List<String> tags;
  final String notes;

  /// The amount in cents, or null if [amountText] isn't a valid amount.
  int? get amountCents => parseDollarsToCents(amountText);

  /// [base] with the form's fields applied; every other field (status,
  /// reimbursement, attachments, ai, timestamps...) is kept as is.
  ///
  /// An unparseable amount becomes 0, which [validateForm] reports.
  Receipt applyTo(Receipt base) => base.copyWith(
    serviceDate: serviceDate,
    provider: provider.trim(),
    description: description.trim(),
    category: category,
    amountCents: amountCents ?? 0,
    paymentMethod: paymentMethod,
    tags: tags,
    notes: notes.trim(),
  );

  /// A brand-new receipt with these values, created at [now].
  Receipt toNewReceipt({
    required String id,
    required DateTime now,
    List<Attachment> attachments = const [],
  }) {
    final utc = now.toUtc();
    return applyTo(
      Receipt(
        id: id,
        serviceDate: serviceDate,
        provider: '',
        description: '',
        category: category,
        amountCents: 0,
        createdAt: utc,
        updatedAt: utc,
        attachments: attachments,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ReceiptFormValues &&
      other.serviceDate == serviceDate &&
      other.provider == provider &&
      other.description == description &&
      other.category == category &&
      other.amountText.trim() == amountText.trim() &&
      other.paymentMethod == paymentMethod &&
      const ListEquality<String>().equals(other.tags, tags) &&
      other.notes == notes;

  @override
  int get hashCode => Object.hash(
    serviceDate,
    provider,
    description,
    category,
    amountText.trim(),
    paymentMethod,
    Object.hashAll(tags),
    notes,
  );
}

/// Validates [candidate] (the receipt the form would save from [values]).
///
/// Uses [validateReceipt], but explains a bad amount by what was typed:
/// "Enter the amount." when empty, "Enter an amount like 23.47." when it
/// doesn't parse.
List<ValidationError> validateForm(
  ReceiptFormValues values,
  Receipt candidate, {
  DateTime? today,
}) {
  final errors = validateReceipt(candidate, today: today);
  if (values.amountCents == null) {
    errors
      ..removeWhere((e) => e.field == amountField)
      ..add(
        ValidationError(
          amountField,
          values.amountText.trim().isEmpty
              ? 'Enter the amount.'
              : 'Enter an amount like 23.47.',
        ),
      );
  }
  return errors;
}

/// [ValidationError.field] names of the fields the form shows errors on.
const String serviceDateField = 'serviceDate';
const String providerField = 'provider';
const String descriptionField = 'description';
const String amountField = 'amountCents';

/// Every field the form shows an error under; other errors go in a banner.
const Set<String> formFields = {
  serviceDateField,
  providerField,
  descriptionField,
  amountField,
};
