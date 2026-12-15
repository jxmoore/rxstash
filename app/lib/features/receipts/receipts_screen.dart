import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/data/receipt_filter.dart';
import 'package:rxstash/features/receipts/list/receipt_filter_bar.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';
import 'package:rxstash/features/receipts/list/receipt_list_view.dart';
import 'package:rxstash/features/receipts/list/receipt_search_field.dart';

/// Receipts tab: searchable, filterable list of receipts.
///
/// Open a receipt with `context.go(Routes.receiptDetail(id))`; the router
/// decides whether it appears in a side pane (wide) or as a pushed page.
class ReceiptsScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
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
