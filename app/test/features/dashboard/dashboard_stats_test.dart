import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/features/dashboard/dashboard_stats.dart';

import '../../data/fixtures.dart';

void main() {
  final receipts = [
    receipt(
      'a',
      serviceDate: DateTime.utc(2026, 1, 10),
      amountCents: 1000,
      createdAt: DateTime.utc(2026, 1, 10),
    ),
    receipt(
      'b',
      serviceDate: DateTime.utc(2026, 1, 20),
      category: CategoryIds.dental,
      amountCents: 3000,
      status: ReimbursementStatus.submitted,
      createdAt: DateTime.utc(2026, 2),
    ),
    receipt(
      'c',
      serviceDate: DateTime.utc(2026, 6, 5),
      category: CategoryIds.dental,
      amountCents: 5000,
      status: ReimbursementStatus.reimbursed,
      createdAt: DateTime.utc(2026, 6, 5),
    ).copyWith(reimbursedAmountCents: 4500),
    receipt(
      'd',
      serviceDate: DateTime.utc(2026, 12),
      amountCents: 1000,
      status: ReimbursementStatus.reimbursed,
      createdAt: DateTime.utc(2026, 12),
    ),
    receipt(
      'e',
      serviceDate: DateTime.utc(2026, 7),
      amountCents: 200,
      status: ReimbursementStatus.paidWithHsa,
      createdAt: DateTime.utc(2026, 7),
    ),
    // Older year: counts toward outstanding only.
    receipt(
      'old',
      serviceDate: DateTime.utc(2024, 3),
      amountCents: 700,
      createdAt: DateTime.utc(2024, 3),
    ),
    // Deleted: ignored everywhere.
    receipt(
      'gone',
      serviceDate: DateTime.utc(2026, 3),
      amountCents: 99999,
      createdAt: DateTime.utc(2026, 12, 14),
      deleted: true,
    ),
  ];

  group('DashboardStats.compute', () {
    final stats = DashboardStats.compute(receipts, year: 2026);

    test('outstanding covers every year, unreimbursed and submitted', () {
      expect(stats.outstandingCents, 1000 + 3000 + 700);
      expect(stats.outstandingCounts, {
        ReimbursementStatus.unreimbursed: 2,
        ReimbursementStatus.submitted: 1,
      });
      expect(stats.totalReceipts, 6);
      expect(stats.isEmpty, isFalse);
    });

    test('yearly totals use the service date', () {
      expect(stats.year, 2026);
      expect(stats.spentCents, 1000 + 3000 + 5000 + 1000 + 200);
      expect(stats.yearCount, 5);
      // Reimbursed amount where recorded, else the receipt amount.
      expect(stats.reimbursedCents, 4500 + 1000);
      expect(stats.statusCounts, {
        ReimbursementStatus.unreimbursed: 1,
        ReimbursementStatus.submitted: 1,
        ReimbursementStatus.reimbursed: 2,
        ReimbursementStatus.paidWithHsa: 1,
      });
    });

    test('monthly spending has 12 entries, January first', () {
      expect(stats.monthlyCents, hasLength(12));
      expect(stats.monthlyCents[0], 4000);
      expect(stats.monthlyCents[5], 5000);
      expect(stats.monthlyCents[6], 200);
      expect(stats.monthlyCents[11], 1000);
      expect(stats.monthlyCents.fold(0, (a, b) => a + b), stats.spentCents);
    });

    test('categories are sorted by spending with shares', () {
      expect(stats.byCategory, [
        (category: CategoryIds.dental, cents: 8000, count: 2),
        (category: CategoryIds.pharmacy, cents: 2200, count: 3),
      ]);
      expect(stats.shareOf(8000), closeTo(8000 / 10200, 1e-9));
    });

    test('recent is the newest added, every year, limited', () {
      expect([for (final r in stats.recent) r.id], ['d', 'e', 'c', 'b', 'a']);
      final two = DashboardStats.compute(receipts, year: 2026, recentLimit: 2);
      expect([for (final r in two.recent) r.id], ['d', 'e']);
    });
  });

  test('a year with no receipts still has the all-time figures', () {
    final stats = DashboardStats.compute(receipts, year: 2025);
    expect(stats.spentCents, 0);
    expect(stats.yearCount, 0);
    expect(stats.byCategory, isEmpty);
    expect(stats.monthlyCents, List.filled(12, 0));
    expect(stats.shareOf(100), 0);
    expect(stats.outstandingCents, 4700);
    expect(stats.recent, hasLength(5));
  });

  test('no receipts is empty', () {
    final stats = DashboardStats.compute(const [], year: 2026);
    expect(stats.isEmpty, isTrue);
    expect(stats.outstandingCents, 0);
    expect(stats.recent, isEmpty);
  });

  test('dashboardYears merges data years, current and selected', () {
    expect(dashboardYears([2024, 2026], currentYear: 2026), [2026, 2024]);
    expect(dashboardYears([2024], currentYear: 2026, selected: 2020), [
      2026,
      2024,
      2020,
    ]);
    expect(dashboardYears(const [], currentYear: 2027), [2027]);
  });
}
