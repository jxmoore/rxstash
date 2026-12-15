import 'package:material_ui/material_ui.dart';

import '../../app/placeholder_body.dart';

/// Export receipts as ZIP + CSV or a PDF bundle (#36, #37).
class ExportScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Export')),
      body: const PlaceholderBody(
        title: 'Export',
        comingIn: 'Coming in #36 and #37',
      ),
    );
  }
}
