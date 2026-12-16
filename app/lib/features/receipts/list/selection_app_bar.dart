import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/receipts/list/bulk_actions.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';
import 'package:rxstash/features/receipts/list/receipt_selection.dart';

enum _MoreAction {
  markUnreimbursed('Mark unreimbursed', Icons.undo),
  setCategory('Set category', Icons.category_outlined),
  addTag('Add tag', Icons.label_outline),
  removeTag('Remove tag', Icons.label_off_outlined),
  selectAll('Select all', Icons.select_all);

  new(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// App bar of the receipt list in selection mode (#34): the count and
/// total of the selected receipts, and the bulk actions.
class SelectionAppBar extends ConsumerWidget implements PreferredSizeWidget {
  const new({required this.receipts, super.key});

  /// The selected receipts (never empty).
  final List<Receipt> receipts;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final actions = BulkActions(context, ref, receipts);
    final total = receipts.fold(0, (sum, r) => sum + r.amountCents);
    final selection = ref.read(receiptSelectionProvider.notifier);

    return AppBar(
      backgroundColor: scheme.secondaryContainer,
      foregroundColor: scheme.onSecondaryContainer,
      leading: IconButton(
        tooltip: 'Clear selection',
        icon: const Icon(Icons.close),
        onPressed: selection.clear,
      ),
      titleSpacing: 0,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${receipts.length} selected',
            key: const Key('selection-count'),
            style: theme.textTheme.titleMedium,
          ),
          Text(
            formatCents(total),
            key: const Key('selection-total'),
            style: theme.textTheme.bodySmall!.tabular,
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: 'Mark reimbursed',
          icon: const Icon(Icons.price_check),
          onPressed: actions.markReimbursed,
        ),
        IconButton(
          tooltip: 'Add to reimbursement batch',
          icon: const Icon(Icons.playlist_add),
          onPressed: actions.addToBatch,
        ),
        IconButton(
          tooltip: 'Export selected',
          icon: const Icon(Icons.ios_share),
          onPressed: actions.export,
        ),
        IconButton(
          tooltip: 'Delete',
          icon: const Icon(Icons.delete_outline),
          onPressed: actions.delete,
        ),
        PopupMenuButton<_MoreAction>(
          tooltip: 'More actions',
          onSelected: (action) => switch (action) {
            _MoreAction.markUnreimbursed => actions.markUnreimbursed(),
            _MoreAction.setCategory => actions.setCategory(),
            _MoreAction.addTag => actions.addTag(),
            _MoreAction.removeTag => actions.removeTag(),
            _MoreAction.selectAll => selection.selectAll([
              for (final r
                  in ref.read(filteredReceiptsProvider).value ?? <Receipt>[])
                r.id,
            ]),
          },
          itemBuilder: (context) => [
            for (final a in _MoreAction.values)
              PopupMenuItem(
                value: a,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(a.icon),
                  title: Text(a.label),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
