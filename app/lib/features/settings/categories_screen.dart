import 'package:material_ui/material_ui.dart';

import '../../app/placeholder_body.dart';

/// Edit the category list (#32).
class CategoriesScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Categories')),
      body: const PlaceholderBody(
        title: 'Categories',
        comingIn: 'Coming in #32',
      ),
    );
  }
}
