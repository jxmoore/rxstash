import 'package:material_ui/material_ui.dart';
import 'package:rxstash/domain/receipt.dart';

/// Shows the "change status / mark reimbursed" sheet for [receipt] (#18).
///
/// Used by the detail screen (#17) and the list's swipe action (#16).
/// Saves through `receiptRepositoryProvider`. Returns true if it saved.
///
/// Placeholder until #18 is implemented.
Future<bool> showStatusSheet(BuildContext context, Receipt receipt) async {
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content: Text('Status changes are coming in #18')),
  );
  return false;
}
