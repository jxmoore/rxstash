import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/data/receipt_filter.dart';
import 'package:rxstash/features/receipts/list/receipt_filter_bar.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';
import 'package:rxstash/features/receipts/list/receipt_list_view.dart';
import 'package:rxstash/features/receipts/list/receipt_search_field.dart';
import 'package:rxstash/features/receipts/list/receipt_selection.dart';
import 'package:rxstash/features/receipts/list/selection_app_bar.dart';

/// Receipts tab: searchable, filterable list of receipts.
///
/// Open a receipt with `context.go(Routes.receiptDetail(id))`; the router
/// decides whether it appears in a side pane (wide) or as a pushed page.
///
/// With receipts selected (#34) the app bar turns into the bulk-action
/// bar; on narrow windows Back clears the selection first.
class ReceiptsScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectedReceiptsProvider);
    final selecting = selected.isNotEmpty;
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) ref.read(receiptSelectionProvider.notifier).clear();
      },
      child: Scaffold(
        appBar: selecting
            ? SelectionAppBar(receipts: selected)
            : AppBar(
                title: const Text('Receipts'),
                actions: const [ReceiptSortButton(), SizedBox(width: 4)],
              ),
        body: const Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: ReceiptSearchField(),
            ),
            ReceiptFilterBar(),
            SizedBox(height: 4),
            Expanded(child: ReceiptListView()),
          ],
        ),
      ),
    );
  }
}

/// App bar menu with the [ReceiptSort] options.
class ReceiptSortButton extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sort = ref.watch(receiptFilterProvider.select((f) => f.sort));
    return PopupMenuButton<ReceiptSort>(
      icon: const Icon(Icons.sort),
      tooltip: 'Sort: ${sort.label}',
      initialValue: sort,
      onSelected: ref.read(receiptFilterProvider.notifier).setSort,
      itemBuilder: (context) => [
        for (final option in ReceiptSort.values)
          CheckedPopupMenuItem(
            value: option,
            checked: option == sort,
            child: Text(option.label),
          ),
      ],
    );
  }
}
