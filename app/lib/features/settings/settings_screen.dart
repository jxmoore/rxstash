import 'package:material_ui/material_ui.dart';

import '../../app/placeholder_body.dart';

/// Settings tab: OneDrive, sync, local AI, tags and categories, theme.
class SettingsScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: const PlaceholderBody(
        title: 'App settings',
        comingIn: 'Coming in later milestones',
      ),
    );
  }
}
