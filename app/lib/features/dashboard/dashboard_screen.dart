import 'package:material_ui/material_ui.dart';

import '../../app/placeholder_body.dart';

/// Home tab: unreimbursed total, counts by status, recent receipts.
class DashboardScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('RxStash')),
      body: const PlaceholderBody(
        title: 'Dashboard',
        comingIn: 'Coming in #33',
      ),
    );
  }
}
