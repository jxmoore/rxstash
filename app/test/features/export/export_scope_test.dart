import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/features/export/export_scope.dart';

import '../../data/fixtures.dart';
import 'export_test_data.dart';

void main() {
  final all = [
    receipt('a', serviceDate: DateTime.utc(2025, 12, 31), amountCents: 100),
    receipt(
      'b',
      serviceDate: DateTime.utc(2026),
      amountCents: 200,
      status: ReimbursementStatus.submitted,
      category: CategoryIds.dental,
    ),
    receipt(
      'c',
      serviceDate: DateTime.utc(2026, 6, 30),
      amountCents: 300,
      status: ReimbursementStatus.reimbursed,
    ).copyWith(attachments: const [jpg1, pdf1]),
    receipt(
      'd',
      serviceDate: DateTime.utc(2026, 7),
      amountCents: 400,
      status: ReimbursementStatus.paidWithHsa,
    ),
    receipt('x', serviceDate: DateTime.utc(2026, 3), deleted: true),
  ];

  List<String> ids(ExportScope scope) => [
    for (final r in scope.apply(all)) r.id,
  ];

  test('tax year', () {
    expect(ids(const ExportScope(year: 2026)), ['b', 'c', 'd']);
    expect(ids(const ExportScope(year: 2025)), ['a']);
    expect(ids(const ExportScope()), isEmpty);
  });

  test('date range is inclusive on both ends', () {
    expect(
      ids(
        ExportScope(
          period: ExportPeriod.dateRange,
          from: DateTime(2025, 12, 31),
          to: DateTime(2026, 6, 30, 23, 59),
        ),
      ),
      ['a', 'b', 'c'],
    );
    expect(
      ids(ExportScope(period: ExportPeriod.dateRange, from: DateTime(2026, 2))),
      ['c', 'd'],
    );
  });

  test('all time skips deleted receipts', () {
    expect(ids(const ExportScope(period: ExportPeriod.allTime)), [
      'a',
      'b',
      'c',
      'd',
    ]);
  });

  test('status', () {
    const base = ExportScope(period: ExportPeriod.allTime);
    expect(ids(base.copyWith(status: ExportStatusScope.outstanding)), [
      'a',
      'b',
    ]);
    expect(ids(base.copyWith(status: ExportStatusScope.reimbursed)), ['c']);
  });

  test('categories', () {
    const scope = ExportScope(
      period: ExportPeriod.allTime,
      categories: {CategoryIds.dental},
    );
    expect(ids(scope), ['b']);
  });

  test('selection overrides the other criteria', () {
    const scope = ExportScope(
      year: 1999,
      selectedIds: ['d', 'a', 'x'],
      useSelection: true,
    );
    expect(ids(scope), ['a', 'd']);
    expect(ids(scope.copyWith(useSelection: false)), isEmpty);
    expect(scope.fileLabel, 'selected');
  });

  test('file labels', () {
    expect(const ExportScope(year: 2026).fileLabel, '2026');
    expect(const ExportScope(period: ExportPeriod.allTime).fileLabel, 'all');
    expect(
      ExportScope(
        period: ExportPeriod.dateRange,
        from: DateTime(2026),
        to: DateTime(2026, 6, 30),
      ).fileLabel,
      '2026-01-01_to_2026-06-30',
    );
  });

  test('summary counts and totals', () {
    final summary = ExportSummary.of(const ExportScope(year: 2026).apply(all));
    expect(summary.count, 3);
    expect(summary.totalCents, 900);
    expect(summary.attachmentCount, 2);
    expect(summary.imageCount, 1);
  });
}
