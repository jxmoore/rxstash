import 'package:material_ui/material_ui.dart';

import '../../app/placeholder_body.dart';

/// Full-screen capture flow: camera or file, crop, quality check, metadata.
class CaptureScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Capture')),
      body: const PlaceholderBody(
        title: 'Capture a receipt',
        comingIn: 'Coming in #13 and #14',
      ),
    );
  }
}
