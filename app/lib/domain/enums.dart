import 'package:json_annotation/json_annotation.dart';

/// How the expense was originally paid.
enum PaymentMethod {
  @JsonValue('hsa_card')
  hsaCard('HSA card'),
  @JsonValue('personal_card')
  personalCard('Personal card'),
  @JsonValue('cash')
  cash('Cash'),
  @JsonValue('check')
  check('Check'),
  @JsonValue('other')
  other('Other');

  new(this.label);

  final String label;
}

/// Where a receipt is in the reimbursement lifecycle.
enum ReimbursementStatus {
  /// Paid out of pocket and not yet claimed from the HSA.
  @JsonValue('unreimbursed')
  unreimbursed('Unreimbursed'),

  /// Included in a claim to the HSA provider, waiting for the money.
  @JsonValue('submitted')
  submitted('Submitted'),

  /// The HSA has paid you back.
  @JsonValue('reimbursed')
  reimbursed('Reimbursed'),

  /// Paid directly with the HSA card, so there is nothing to reimburse.
  @JsonValue('paid_with_hsa')
  paidWithHsa('Paid with HSA');

  new(this.label);

  final String label;

  /// Whether this receipt still represents money you can claim.
  bool get isOutstanding => this == unreimbursed || this == submitted;
}

/// What an attached file is.
enum AttachmentKind {
  @JsonValue('receipt')
  receipt('Receipt'),
  @JsonValue('eob')
  eob('Explanation of benefits'),
  @JsonValue('other')
  other('Other');

  new(this.label);

  final String label;
}
