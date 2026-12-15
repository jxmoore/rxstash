import 'package:material_ui/material_ui.dart';

import '../../app/placeholder_body.dart';

/// Create, rename, merge and delete tags (#31).
class TagsScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tags')),
      body: const PlaceholderBody(title: 'Tags', comingIn: 'Coming in #31'),
    );
  }
}
