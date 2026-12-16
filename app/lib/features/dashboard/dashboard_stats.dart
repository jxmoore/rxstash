import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';

/// Spending in one category for the selected year.
typedef CategorySpend = ({String category, int cents, int count});

/// Everything the dashboard shows, computed from a list of receipts.
///
/// Pure and synchronous so it can be unit-tested; the providers feed it
/// the live receipt list. "This year" means service dates in [year].
class DashboardStats {
  const new({
    required this.year,
    required this.totalReceipts,
    required this.outstandingCents,
    required this.outstandingCounts,
    required this.reimbursedCents,
    required this.spentCents,
    required this.yearCount,
    required this.statusCounts,
    required this.monthlyCents,
    required this.byCategory,
    required this.recent,
  });

  /// Aggregates [receipts] (assumed non-deleted) for [year], keeping
  /// [recentLimit] most recently added receipts.
  factory compute(
    Iterable<Receipt> receipts, {
    required int year,
    int recentLimit = 5,
  }) {
    var total = 0;
    var outstanding = 0;
    var reimbursed = 0;
    var spent = 0;
    var yearCount = 0;
    final outstandingCounts = <ReimbursementStatus, int>{};
    final statusCounts = <ReimbursementStatus, int>{};
    final monthly = List<int>.filled(12, 0);
    final categoryCents = <String, int>{};
    final categoryCounts = <String, int>{};
    final all = <Receipt>[];

    for (final r in receipts) {
      if (r.deleted) continue;
      total++;
      all.add(r);
      if (r.status.isOutstanding) {
        outstanding += r.amountCents;
        outstandingCounts.update(r.status, (n) => n + 1, ifAbsent: () => 1);
      }
      if (r.serviceDate.year != year) continue;
      yearCount++;
      spent += r.amountCents;
      statusCounts.update(r.status, (n) => n + 1, ifAbsent: () => 1);
      if (r.status == ReimbursementStatus.reimbursed) {
        reimbursed += r.reimbursedAmountCents ?? r.amountCents;
      }
      monthly[r.serviceDate.month - 1] += r.amountCents;
      categoryCents.update(
        r.category,
        (c) => c + r.amountCents,
        ifAbsent: () => r.amountCents,
      );
      categoryCounts.update(r.category, (n) => n + 1, ifAbsent: () => 1);
    }

    final byCategory = [
      for (final MapEntry(:key, :value) in categoryCents.entries)
        (category: key, cents: value, count: categoryCounts[key]!),
    ]..sort(_byCentsDesc);

    all.sort((a, b) {
      final byCreated = b.createdAt.compareTo(a.createdAt);
      return byCreated != 0 ? byCreated : b.id.compareTo(a.id);
    });

    return DashboardStats(
      year: year,
      totalReceipts: total,
      outstandingCents: outstanding,
      outstandingCounts: outstandingCounts,
      reimbursedCents: reimbursed,
      spentCents: spent,
      yearCount: yearCount,
      statusCounts: statusCounts,
      monthlyCents: List.unmodifiable(monthly),
      byCategory: List.unmodifiable(byCategory),
      recent: List.unmodifiable(all.take(recentLimit)),
    );
  }

  static int _byCentsDesc(CategorySpend a, CategorySpend b) {
    final byCents = b.cents.compareTo(a.cents);
    return byCents != 0 ? byCents : a.category.compareTo(b.category);
  }

  /// The year the per-year figures cover.
  final int year;

  /// Non-deleted receipts in every year; zero means first run.
  final int totalReceipts;

  /// Unreimbursed plus submitted, in every year: the "shoebox" balance.
  final int outstandingCents;

  /// Receipts behind [outstandingCents], by status (every year).
  final Map<ReimbursementStatus, int> outstandingCounts;

  /// Reimbursed in [year]: the reimbursed amount where recorded, else the
  /// receipt amount.
  final int reimbursedCents;

  /// Total of every receipt in [year].
  final int spentCents;

  /// Receipts in [year].
  final int yearCount;

  /// Receipts in [year] by status.
  final Map<ReimbursementStatus, int> statusCounts;

  /// Spending in [year] by month, January first (12 entries).
  final List<int> monthlyCents;

  /// Spending in [year] by category id, largest first.
  final List<CategorySpend> byCategory;

  /// Most recently added receipts, every year, newest first.
  final List<Receipt> recent;

  /// Whether there are no receipts at all.
  bool get isEmpty => totalReceipts == 0;

  /// Share of [spentCents] for [cents], 0 to 1.
  double shareOf(int cents) => spentCents <= 0 ? 0 : cents / spentCents;
}

/// Years to offer in the tax-year picker: every year in [receiptYears] plus
/// [currentYear] and [selected], newest first.
List<int> dashboardYears(
  Iterable<int> receiptYears, {
  required int currentYear,
  int? selected,
}) =>
    {...receiptYears, currentYear, ?selected}.toList()
      ..sort((a, b) => b.compareTo(a));
