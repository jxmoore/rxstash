import 'package:material_ui/material_ui.dart';

/// Temporary body for screens that later issues will build out.
class PlaceholderBody extends StatelessWidget {
  const new({required this.title, required this.comingIn, super.key});

  /// Heading shown in the middle of the screen.
  final String title;

  /// Short note, e.g. `Coming in #16`.
  final String comingIn;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(comingIn, style: textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}
