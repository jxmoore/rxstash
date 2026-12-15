import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/breakpoints.dart';
import 'package:rxstash/app/routes.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/receipts/list/bulk_actions.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';
import 'package:rxstash/features/receipts/list/receipt_list_tile.dart';
import 'package:rxstash/features/receipts/list/receipt_selection.dart';
import 'package:rxstash/features/receipts/status/status_sheet.dart';

/// The results area of the Receipts tab: summary line and rows, or an empty
/// state.
class ReceiptListView extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(allReceiptsProvider);
    final filtered = ref.watch(filteredReceiptsProvider);

    if (all.value?.isEmpty ?? false) return const NoReceiptsYet();

    return switch (filtered) {
      AsyncValue(:final value?) when value.isEmpty =>
        const NoMatchingReceipts(),
      AsyncValue(:final value?) => _ReceiptList(receipts: value),
      AsyncError(:final error) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('Could not load receipts.\n$error'),
        ),
      ),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }
}

class _ReceiptList extends ConsumerStatefulWidget {
  const new({required this.receipts});

  final List<Receipt> receipts;

  @override
  ConsumerState<_ReceiptList> createState() => _ReceiptListState();
}

/// Rows plus multi-select (#34): Ctrl-click toggles, Shift-click selects a
/// range, long-press (or a row's checkbox) toggles. With the list focused,
/// Ctrl+A selects every visible receipt, Esc clears the selection and
/// Delete deletes it.
class _ReceiptListState extends ConsumerState<_ReceiptList> {
  final FocusNode _focus = FocusNode(debugLabel: 'receipt list');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  ReceiptSelectionNotifier get _selection =>
      ref.read(receiptSelectionProvider.notifier);

  List<String> get _visibleIds => [for (final r in widget.receipts) r.id];

  void _onTap(Receipt receipt, {required bool selecting, required bool wide}) {
    final keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed) {
      _focus.requestFocus();
      _selection.selectRange(_visibleIds, receipt.id);
    } else if (keys.isControlPressed || keys.isMetaPressed) {
      _focus.requestFocus();
      _selection.toggle(receipt.id);
    } else if (selecting && !wide) {
      _selection.toggle(receipt.id);
    } else {
      _focus.requestFocus();
      _selection.clear();
      context.go(Routes.receiptDetail(receipt.id));
    }
  }

  void _toggle(Receipt receipt) {
    _focus.requestFocus();
    _selection.toggle(receipt.id);
  }

  void _deleteSelected() {
    final selected = ref.read(selectedReceiptsProvider);
    if (selected.isEmpty) return;
    // Undo is offered in the snack bar.
    unawaited(BulkActions(context, ref, selected).delete());
  }

  @override
  Widget build(BuildContext context) {
    final receipts = widget.receipts;
    final wide = Breakpoints.isWide(context);
    final checked = ref.watch(receiptSelectionProvider).ids;
    final selecting = ref.watch(selectedReceiptsProvider).isNotEmpty;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): () =>
            _selection.selectAll(_visibleIds),
        const SingleActivator(LogicalKeyboardKey.keyA, meta: true): () =>
            _selection.selectAll(_visibleIds),
        const SingleActivator(LogicalKeyboardKey.escape): _selection.clear,
        const SingleActivator(LogicalKeyboardKey.delete): _deleteSelected,
      },
      child: Focus(
        focusNode: _focus,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ReceiptSummaryLine(summary: ReceiptSummary.of(receipts)),
            const Divider(height: 1),
            Expanded(
              child: _SelectedReceiptId(
                builder: (context, openId) => ListView.builder(
                  // Room for the Capture FAB on narrow windows.
                  padding: EdgeInsets.only(bottom: wide ? 8 : 88),
                  itemCount: receipts.length,
                  itemBuilder: (context, index) {
                    final receipt = receipts[index];
                    final isChecked = checked.contains(receipt.id);
                    final tile = ReceiptListTile(
                      key: ValueKey('receipt-${receipt.id}'),
                      receipt: receipt,
                      selected:
                          isChecked ||
                          (wide && !selecting && receipt.id == openId),
                      checked: selecting ? isChecked : null,
                      checkboxOnHover: wide,
                      onCheckedChanged: () => _toggle(receipt),
                      onLongPress: () => _toggle(receipt),
                      onTap: () =>
                          _onTap(receipt, selecting: selecting, wide: wide),
                    );
                    if (wide || selecting) return tile;
                    return _SwipeForStatus(receipt: receipt, child: tile);
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Swipe either way to open the status sheet; the row stays in place.
class _SwipeForStatus extends StatelessWidget {
  const new({required this.receipt, required this.child});

  final Receipt receipt;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget background(Alignment alignment) => ColoredBox(
      color: scheme.primaryContainer,
      child: Align(
        alignment: alignment,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              Icon(Icons.price_check, color: scheme.onPrimaryContainer),
              Text(
                'Status',
                style: TextStyle(color: scheme.onPrimaryContainer),
              ),
            ],
          ),
        ),
      ),
    );

    return Dismissible(
      key: ValueKey('swipe-${receipt.id}'),
      background: background(Alignment.centerLeft),
      secondaryBackground: background(Alignment.centerRight),
      confirmDismiss: (_) async {
        await showStatusSheet(context, receipt);
        return false;
      },
      child: child,
    );
  }
}

/// Rebuilds with the id of the receipt open at the current route
/// (`/receipts/<id>...`), or null.
class _SelectedReceiptId extends StatelessWidget {
  const new({required this.builder});

  final Widget Function(BuildContext context, String? selectedId) builder;

  static String? _idFrom(Uri uri) {
    final segments = uri.pathSegments;
    if (segments.length < 2) return null;
    if ('/${segments[0]}' != Routes.receipts || segments[1] == 'new') {
      return null;
    }
    return segments[1];
  }

  @override
  Widget build(BuildContext context) {
    final delegate = GoRouter.maybeOf(context)?.routerDelegate;
    if (delegate == null) return builder(context, null);
    return ListenableBuilder(
      listenable: delegate,
      builder: (context, _) =>
          builder(context, _idFrom(delegate.currentConfiguration.uri)),
    );
  }
}

/// "3 receipts · $120.00" and the outstanding total.
class ReceiptSummaryLine extends StatelessWidget {
  const new({required this.summary, super.key});

  final ReceiptSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium!.tabular.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final count = summary.count == 1
        ? '1 receipt'
        : '${summary.count} receipts';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 12,
        children: [
          Text('$count · ${formatCents(summary.totalCents)}', style: style),
          Text(
            '${formatCents(summary.outstandingCents)} outstanding',
            style: style.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown when there are no receipts at all.
class NoReceiptsYet extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return _EmptyState(
      icon: Icons.receipt_long_outlined,
      title: 'No receipts yet',
      message: 'Capture a receipt to start your HSA shoebox.',
      action: FilledButton.icon(
        // The result is not needed.
        onPressed: () => context.push<void>(Routes.capture),
        icon: const Icon(Icons.photo_camera),
        label: const Text('Capture'),
      ),
    );
  }
}

/// Shown when receipts exist but none match the search and filters.
class NoMatchingReceipts extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _EmptyState(
      icon: Icons.search_off,
      title: 'No matching receipts',
      message: 'Try a different search or fewer filters.',
      action: OutlinedButton.icon(
        onPressed: ref.read(receiptFilterProvider.notifier).clearAll,
        icon: const Icon(Icons.filter_alt_off_outlined),
        label: const Text('Clear filters'),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.message,
    required this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.onSurfaceVariant),
            Text(title, style: theme.textTheme.titleLarge),
            Text(
              message,
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            action,
          ],
        ),
      ),
    );
  }
}
