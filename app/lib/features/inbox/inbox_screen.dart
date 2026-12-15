import 'package:material_ui/material_ui.dart';

import '../../app/placeholder_body.dart';

/// Files shared to the app or found in the watched folder, waiting to
/// become receipts (#57, #58).
class InboxScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Inbox')),
      body: const PlaceholderBody(
        title: 'Inbox',
        comingIn: 'Coming in #57 and #58',
      ),
    );
  }
}
