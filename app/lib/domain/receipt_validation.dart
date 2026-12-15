import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:ulid/ulid.dart';

/// A problem with a receipt's fields, tied to the field it concerns.
class ValidationError {
  const new(this.field, this.message);

  final String field;
  final String message;

  @override
  String toString() => '$field: $message';
}

/// Returns every problem with [receipt]; an empty list means it is valid.
///
/// [today] is injectable for tests; it defaults to now.
List<ValidationError> validateReceipt(Receipt receipt, {DateTime? today}) {
  final errors = <ValidationError>[];
  final now = today ?? DateTime.now();

  if (receipt.id.isEmpty) {
    errors.add(const ValidationError('id', 'Missing id.'));
  }
  if (receipt.provider.trim().isEmpty) {
    errors.add(const ValidationError('provider', 'Enter where it was.'));
  }
  if (receipt.description.trim().isEmpty) {
    errors.add(const ValidationError('description', 'Enter what it was.'));
  }
  if (receipt.amountCents <= 0) {
    errors.add(
      const ValidationError('amountCents', 'Amount must be more than zero.'),
    );
  }
  final endOfToday = DateTime.utc(now.year, now.month, now.day, 23, 59, 59);
  if (receipt.serviceDate.isAfter(endOfToday)) {
    errors.add(
      const ValidationError('serviceDate', 'Date canâ€™t be in the future.'),
    );
  }
  if (receipt.status == ReimbursementStatus.reimbursed) {
    if (receipt.reimbursedDate == null) {
      errors.add(
        const ValidationError('reimbursedDate', 'Enter when you were paid.'),
      );
    }
    final paid = receipt.reimbursedAmountCents;
    if (paid == null || paid <= 0) {
      errors.add(
        const ValidationError(
          'reimbursedAmountCents',
          'Enter how much you were paid.',
        ),
      );
    }
  }
  final reimbursedDate = receipt.reimbursedDate;
  if (reimbursedDate != null && reimbursedDate.isBefore(receipt.serviceDate)) {
    errors.add(
      const ValidationError(
        'reimbursedDate',
        'Reimbursement canâ€™t be before the service date.',
      ),
    );
  }
  return errors;
}

/// Creates a new ULID for a receipt, attachment batch, etc.
String newId() => Ulid().toBase32();
