import 'package:material_ui/material_ui.dart';

import '../../app/placeholder_body.dart';

/// Reimburse tab: batches of receipts to claim from the HSA (#54, #55).
class ReimburseScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Reimburse')),
      body: const PlaceholderBody(
        title: 'Reimburse',
        comingIn: 'Coming in #55',
      ),
    );
  }
}
