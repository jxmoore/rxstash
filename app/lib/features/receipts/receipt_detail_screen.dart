import 'package:material_ui/material_ui.dart';

import '../../app/placeholder_body.dart';

/// One receipt: images, fields, tags, notes, status timeline.
class ReceiptDetailScreen extends StatelessWidget {
  const new({required this.receiptId, super.key});

  final String receiptId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Receipt')),
      body: PlaceholderBody(
        title: 'Receipt $receiptId',
        comingIn: 'Coming in #17',
      ),
    );
  }
}
