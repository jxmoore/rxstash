import 'package:material_ui/material_ui.dart';

/// Options popup for a [RawAutocomplete] of strings, highlighting the
/// option the arrow keys point at.
class SuggestionList extends StatelessWidget {
  const new({
    required this.options,
    required this.onSelected,
    this.maxWidth = 360,
    super.key,
  });

  final Iterable<String> options;
  final AutocompleteOnSelected<String> onSelected;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final highlighted = AutocompleteHighlightedOption.of(context);
    final colors = Theme.of(context).colorScheme;
    final list = options.toList();
    return Align(
      alignment: Alignment.topLeft,
      child: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: 240, maxWidth: maxWidth),
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 4),
            shrinkWrap: true,
            itemCount: list.length,
            itemBuilder: (context, index) {
              final option = list[index];
              return ListTile(
                dense: true,
                title: Text(option),
                tileColor: index == highlighted
                    ? colors.secondaryContainer
                    : null,
                onTap: () => onSelected(option),
              );
            },
          ),
        ),
      ),
    );
  }
}
