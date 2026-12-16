import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:rxstash/domain/enums.dart';

part 'receipt_filter.freezed.dart';

/// Sort orders for the receipt list.
enum ReceiptSort {
  serviceDateDesc('Newest first'),
  serviceDateAsc('Oldest first'),
  amountDesc('Amount, high to low'),
  amountAsc('Amount, low to high'),
  providerAsc('Provider A–Z'),
  createdAtDesc('Recently added');

  new(this.label);

  final String label;
}

/// What to show in a receipt list. Empty sets mean "no restriction".
///
/// Within one dimension values are any-of; dimensions combine with AND.
@freezed
abstract class ReceiptFilter with _$ReceiptFilter {
  const factory({
    /// Free text, matched by prefix against provider, description, notes
    /// and tags.
    @Default('') String query,

    /// Years of the service date.
    @Default(<int>{}) Set<int> years,
    @Default(<ReimbursementStatus>{}) Set<ReimbursementStatus> statuses,

    /// Category ids.
    @Default(<String>{}) Set<String> categories,

    /// Receipts with at least one of these tags.
    @Default(<String>{}) Set<String> tags,
    @Default(ReceiptSort.serviceDateDesc) ReceiptSort sort,
  }) = _ReceiptFilter;
}
