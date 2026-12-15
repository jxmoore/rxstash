import 'package:material_ui/material_ui.dart';

import '../../app/placeholder_body.dart';

/// Choose a folder to watch for new receipt files (Windows, #58).
class ImportSettingsScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Import folder')),
      body: const PlaceholderBody(
        title: 'Import folder',
        comingIn: 'Coming in #58',
      ),
    );
  }
}
