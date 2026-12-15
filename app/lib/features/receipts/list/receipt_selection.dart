import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';

/// Receipts picked in the list for a bulk action (#34).
@immutable
class ReceiptSelection {
  const new({this.ids = const {}, this.anchor});

  final Set<String> ids;

  /// Where a Shift-click range starts: the last receipt toggled.
  final String? anchor;

  bool get isEmpty => ids.isEmpty;
}

/// Holds the list's [ReceiptSelection]. Cleared when the search or
/// filters change, so it never holds receipts the user can't see.
class ReceiptSelectionNotifier extends Notifier<ReceiptSelection> {
  @override
  ReceiptSelection build() {
    ref.listen(receiptFilterProvider, (_, _) => clear());
    return const ReceiptSelection();
  }

  /// Adds or removes [id], and makes it the range anchor.
  void toggle(String id) {
    final ids = {...state.ids};
    if (!ids.remove(id)) ids.add(id);
    state = ReceiptSelection(ids: ids, anchor: id);
  }

  /// Selects the receipts of [visible] from the anchor to [id] (Shift-
  /// click), replacing the selection. Without an anchor, selects [id].
  void selectRange(List<String> visible, String id) {
    final anchor = state.anchor;
    final from = anchor == null ? -1 : visible.indexOf(anchor);
    final to = visible.indexOf(id);
    if (from < 0 || to < 0) {
      state = ReceiptSelection(ids: {id}, anchor: id);
      return;
    }
    final (start, end) = from <= to ? (from, to) : (to, from);
    state = ReceiptSelection(
      ids: visible.sublist(start, end + 1).toSet(),
      anchor: anchor,
    );
  }

  void selectAll(Iterable<String> ids) =>
      state = ReceiptSelection(ids: ids.toSet(), anchor: state.anchor);

  void clear() {
    if (state.ids.isNotEmpty || state.anchor != null) {
      state = const ReceiptSelection();
    }
  }
}

/// The receipt list's selection.
final NotifierProvider<ReceiptSelectionNotifier, ReceiptSelection>
receiptSelectionProvider =
    NotifierProvider<ReceiptSelectionNotifier, ReceiptSelection>(
      ReceiptSelectionNotifier.new,
    );

/// The selected receipts that are in the list, in list order. Empty means
/// the list isn't in selection mode.
final Provider<List<Receipt>> selectedReceiptsProvider =
    Provider<List<Receipt>>((ref) {
      final ids = ref.watch(receiptSelectionProvider).ids;
      if (ids.isEmpty) return const [];
      final visible = ref.watch(filteredReceiptsProvider).value ?? const [];
      return [
        for (final r in visible)
          if (ids.contains(r.id)) r,
      ];
    });
