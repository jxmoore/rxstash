import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/features/dashboard/dashboard_stats.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';

/// Today's date; override in tests to pin "this year".
final Provider<DateTime Function()> dashboardClockProvider =
    Provider<DateTime Function()>((ref) => DateTime.now);

/// The tax year the dashboard shows; starts at the current year.
class DashboardYearNotifier extends Notifier<int> {
  @override
  int build() => ref.read(dashboardClockProvider)().year;

  /// Shows [year].
  void select(int year) {
    if (year != state) state = year;
  }
}

/// The tax year selected on the dashboard.
final NotifierProvider<DashboardYearNotifier, int> dashboardYearProvider =
    NotifierProvider<DashboardYearNotifier, int>(DashboardYearNotifier.new);

/// Live dashboard figures for the selected year, from every receipt.
final Provider<AsyncValue<DashboardStats>> dashboardStatsProvider =
    Provider<AsyncValue<DashboardStats>>((ref) {
      final year = ref.watch(dashboardYearProvider);
      return ref
          .watch(allReceiptsProvider)
          .whenData((receipts) => DashboardStats.compute(receipts, year: year));
    });

/// Years for the tax-year picker, newest first.
final Provider<List<int>> dashboardYearsProvider = Provider<List<int>>(
  (ref) => dashboardYears(
    ref.watch(receiptYearsProvider),
    currentYear: ref.watch(dashboardClockProvider)().year,
    selected: ref.watch(dashboardYearProvider),
  ),
);
