import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_filter.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';

/// Holds the receipt list's current [ReceiptFilter].
class ReceiptFilterNotifier extends Notifier<ReceiptFilter> {
  @override
  ReceiptFilter build() => const ReceiptFilter();

  void setQuery(String query) {
    final trimmed = query.trim();
    if (trimmed == state.query) return;
    state = state.copyWith(query: trimmed);
  }

  void setSort(ReceiptSort sort) => state = state.copyWith(sort: sort);

  /// Shows every year again.
  void clearYears() => state = state.copyWith(years: const {});

  void toggleYear(int year) =>
      state = state.copyWith(years: _toggle(state.years, year));

  void toggleStatus(ReimbursementStatus status) =>
      state = state.copyWith(statuses: _toggle(state.statuses, status));

  /// Toggles the category with id [category].
  void toggleCategory(String category) =>
      state = state.copyWith(categories: _toggle(state.categories, category));

  void toggleTag(String tag) =>
      state = state.copyWith(tags: _toggle(state.tags, tag));

  /// Clears year, status, category and tag filters; keeps search and sort.
  void clearFilters() => state = state.copyWith(
    years: const {},
    statuses: const {},
    categories: const {},
    tags: const {},
  );

  /// Clears the filters and the search text; keeps the sort.
  void clearAll() => state = ReceiptFilter(sort: state.sort);

  /// Replaces the chip filters with exactly these and clears the search
  /// text; keeps the sort. Used by links into the list (dashboard tiles,
  /// the tags manager).
  void showOnly({
    Set<int> years = const {},
    Set<ReimbursementStatus> statuses = const {},
    Set<String> categories = const {},
    Set<String> tags = const {},
  }) => state = ReceiptFilter(
    sort: state.sort,
    years: years,
    statuses: statuses,
    categories: categories,
    tags: tags,
  );

  static Set<T> _toggle<T>(Set<T> set, T value) =>
      set.contains(value) ? ({...set}..remove(value)) : {...set, value};
}

/// Whether any chip filter (year, status, category, tag) is active.
extension ReceiptFilterX on ReceiptFilter {
  bool get hasChipFilters =>
      years.isNotEmpty ||
      statuses.isNotEmpty ||
      categories.isNotEmpty ||
      tags.isNotEmpty;

  /// Chip filters or search text.
  bool get isFiltering => hasChipFilters || query.isNotEmpty;
}

/// The receipt list's filter, kept while the app runs.
final NotifierProvider<ReceiptFilterNotifier, ReceiptFilter>
receiptFilterProvider = NotifierProvider<ReceiptFilterNotifier, ReceiptFilter>(
  ReceiptFilterNotifier.new,
);

/// Receipts matching [receiptFilterProvider], in its sort order.
final StreamProvider<List<Receipt>> filteredReceiptsProvider =
    StreamProvider<List<Receipt>>(
      (ref) => ref
          .watch(receiptRepositoryProvider)
          .watchReceipts(ref.watch(receiptFilterProvider)),
    );

/// Every non-deleted receipt, unfiltered (for years and the empty state).
final StreamProvider<List<Receipt>> allReceiptsProvider =
    StreamProvider<List<Receipt>>(
      (ref) => ref
          .watch(receiptRepositoryProvider)
          .watchReceipts(const ReceiptFilter()),
    );

/// Service-date years present in the data, newest first.
final Provider<List<int>> receiptYearsProvider = Provider<List<int>>((ref) {
  final receipts = ref.watch(allReceiptsProvider).value ?? const <Receipt>[];
  return {for (final r in receipts) r.serviceDate.year}.toList()
    ..sort((a, b) => b.compareTo(a));
});

/// Every tag in use, sorted.
final StreamProvider<List<String>> allTagsProvider =
    StreamProvider<List<String>>(
      (ref) => ref.watch(receiptRepositoryProvider).watchAllTags(),
    );

/// Count and totals of a list of receipts.
class ReceiptSummary {
  const new({
    required this.count,
    required this.totalCents,
    required this.outstandingCents,
  });

  factory of(Iterable<Receipt> receipts) {
    var count = 0;
    var total = 0;
    var outstanding = 0;
    for (final r in receipts) {
      count++;
      total += r.amountCents;
      if (r.status.isOutstanding) outstanding += r.amountCents;
    }
    return ReceiptSummary(
      count: count,
      totalCents: total,
      outstandingCents: outstanding,
    );
  }

  final int count;
  final int totalCents;

  /// Total of receipts whose status is still outstanding (unreimbursed or
  /// submitted).
  final int outstandingCents;
}
