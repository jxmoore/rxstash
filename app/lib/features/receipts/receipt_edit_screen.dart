import 'package:material_ui/material_ui.dart';

import 'package:rxstash/features/capture/new_receipt_draft.dart';

import '../../app/placeholder_body.dart';

/// Create or edit a receipt's metadata. A null [receiptId] means new.
class ReceiptEditScreen extends StatelessWidget {
  const new({this.receiptId, this.draft, super.key});

  final String? receiptId;

  /// Files captured or imported for a new receipt (see [NewReceiptDraft]).
  final NewReceiptDraft? draft;

  bool get isNew => receiptId == null;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(isNew ? 'New receipt' : 'Edit receipt')),
      body: PlaceholderBody(
        title: isNew ? 'New receipt form' : 'Edit receipt $receiptId',
        comingIn: 'Coming in #15',
      ),
    );
  }
}
