import 'package:material_ui/material_ui.dart';

import '../../app/placeholder_body.dart';

/// One reimbursement batch: its receipts, packet PDF and status (#55).
class BatchDetailScreen extends StatelessWidget {
  const new({required this.batchId, super.key});

  final String batchId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Batch')),
      body: PlaceholderBody(title: 'Batch $batchId', comingIn: 'Coming in #55'),
    );
  }
}
