import 'package:material_ui/material_ui.dart';

import '../../app/placeholder_body.dart';

/// Receipts tab: searchable, filterable list of receipts.
///
/// Open a receipt with `context.go(Routes.receiptDetail(id))`; the router
/// decides whether it appears in a side pane (wide) or as a pushed page.
class ReceiptsScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Receipts')),
      body: const PlaceholderBody(
        title: 'Receipt list',
        comingIn: 'Coming in #16',
      ),
    );
  }
}
