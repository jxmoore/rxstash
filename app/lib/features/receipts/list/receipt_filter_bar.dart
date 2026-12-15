import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';

/// One horizontally scrolling row of filter chips: year, status, category
/// and tags, each opening a multi-select menu, led by "Clear filters" when
/// any are active. Scrolls sideways on the 400 px list pane and on phones.
class ReceiptFilterBar extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(receiptFilterProvider);
    final notifier = ref.read(receiptFilterProvider.notifier);
    final years = ref.watch(receiptYearsProvider);
    final tags = ref.watch(allTagsProvider).value ?? const <String>[];
    final categories = ref.watch(categoryLookupProvider);

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        spacing: 8,
        children: [
          // First, so it stays in view on narrow widths.
          if (filter.hasChipFilters)
            ActionChip(
              avatar: const Icon(Icons.filter_alt_off_outlined),
              label: const Text('Clear filters'),
              onPressed: notifier.clearFilters,
            ),
          MultiSelectChip<int>(
            key: const ValueKey('filter-year'),
            label: 'Year',
            allLabel: 'All years',
            options: [for (final y in years) (value: y, label: '$y')],
            selected: filter.years,
            onToggle: notifier.toggleYear,
            onClear: notifier.clearYears,
          ),
          MultiSelectChip<ReimbursementStatus>(
            key: const ValueKey('filter-status'),
            label: 'Status',
            options: [
              for (final s in ReimbursementStatus.values)
                (value: s, label: s.label),
            ],
            selected: filter.statuses,
            onToggle: notifier.toggleStatus,
          ),
          MultiSelectChip<String>(
            key: const ValueKey('filter-category'),
            label: 'Category',
            options: [
              for (final c in categories.visible) (value: c.id, label: c.label),
              // Keep selected hidden/unknown ids listed so they can be cleared.
              for (final id in filter.categories)
                if (!categories.visible.any((c) => c.id == id))
                  (value: id, label: categories.labelOf(id)),
            ],
            selected: filter.categories,
            onToggle: notifier.toggleCategory,
          ),
          if (tags.isNotEmpty || filter.tags.isNotEmpty)
            MultiSelectChip<String>(
              key: const ValueKey('filter-tags'),
              label: 'Tags',
              options: [
                for (final t in {...tags, ...filter.tags}) (value: t, label: t),
              ],
              selected: filter.tags,
              onToggle: notifier.toggleTag,
            ),
        ],
      ),
    );
  }
}

/// A filter chip that opens a menu of checkboxes. Shows the single selected
/// value, or the count when several are selected.
class MultiSelectChip<T> extends StatelessWidget {
  const new({
    required this.label,
    required this.options,
    required this.selected,
    required this.onToggle,
    this.allLabel,
    this.onClear,
    super.key,
  });

  final String label;
  final List<({T value, String label})> options;
  final Set<T> selected;
  final ValueChanged<T> onToggle;

  /// When set with [onClear], adds an "All" entry that clears the selection.
  final String? allLabel;
  final VoidCallback? onClear;

  String get _chipLabel {
    if (selected.isEmpty) return label;
    if (selected.length == 1) {
      final value = selected.single;
      return options
              .where((o) => o.value == value)
              .map((o) => o.label)
              .firstOrNull ??
          '$value';
    }
    return '$label (${selected.length})';
  }

  @override
  Widget build(BuildContext context) {
    final allLabel = this.allLabel;
    final onClear = this.onClear;
    return MenuAnchor(
      menuChildren: [
        if (allLabel != null && onClear != null)
          CheckboxMenuButton(
            value: selected.isEmpty,
            onChanged: (_) => onClear(),
            closeOnActivate: false,
            child: Text(allLabel),
          ),
        for (final option in options)
          CheckboxMenuButton(
            value: selected.contains(option.value),
            onChanged: (_) => onToggle(option.value),
            closeOnActivate: false,
            child: Text(option.label),
          ),
      ],
      builder: (context, controller, _) => FilterChip(
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_chipLabel),
            const Icon(Icons.arrow_drop_down, size: 18),
          ],
        ),
        selected: selected.isNotEmpty,
        showCheckmark: false,
        tooltip: 'Filter by ${label.toLowerCase()}',
        onSelected: (_) =>
            controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }
}
