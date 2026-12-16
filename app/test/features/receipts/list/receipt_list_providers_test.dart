import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/data/receipt_filter.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';

import '../../../data/fixtures.dart';

void main() {
  group('ReceiptFilterNotifier', () {
    late ProviderContainer container;
    late ReceiptFilterNotifier notifier;
    ReceiptFilter filter() => container.read(receiptFilterProvider);

    setUp(() {
      container = ProviderContainer();
      addTearDown(container.dispose);
      notifier = container.read(receiptFilterProvider.notifier);
    });

    test('starts unfiltered, newest first', () {
      expect(filter(), const ReceiptFilter());
      expect(filter().isFiltering, isFalse);
    });

    test('toggles values on and off', () {
      notifier
        ..toggleStatus(ReimbursementStatus.submitted)
        ..toggleCategory(CategoryIds.dental)
        ..toggleYear(2026)
        ..toggleTag('kids');
      expect(filter().statuses, {ReimbursementStatus.submitted});
      expect(filter().categories, {CategoryIds.dental});
      expect(filter().years, {2026});
      expect(filter().tags, {'kids'});
      expect(filter().hasChipFilters, isTrue);

      notifier
        ..toggleStatus(ReimbursementStatus.submitted)
        ..clearYears();
      expect(filter().statuses, isEmpty);
      expect(filter().years, isEmpty);
    });

    test('clearFilters keeps search and sort; clearAll keeps sort', () {
      notifier
        ..setQuery('  walg ')
        ..setSort(ReceiptSort.amountDesc)
        ..toggleTag('kids')
        ..clearFilters();
      expect(filter().query, 'walg');
      expect(filter().sort, ReceiptSort.amountDesc);
      expect(filter().hasChipFilters, isFalse);
      expect(filter().isFiltering, isTrue);

      notifier.clearAll();
      expect(filter(), const ReceiptFilter(sort: ReceiptSort.amountDesc));
    });

    test('showOnly replaces filters and search, keeps sort', () {
      notifier
        ..setQuery('walg')
        ..setSort(ReceiptSort.amountAsc)
        ..toggleYear(2025)
        ..toggleCategory(CategoryIds.vision)
        ..showOnly(tags: {'kids'}, years: {2026});
      expect(
        filter(),
        const ReceiptFilter(
          sort: ReceiptSort.amountAsc,
          years: {2026},
          tags: {'kids'},
        ),
      );
    });
  });

  test('ReceiptSummary totals and outstanding', () {
    final summary = ReceiptSummary.of([
      receipt('a', amountCents: 100),
      receipt('b', amountCents: 200, status: ReimbursementStatus.submitted),
      receipt('c', amountCents: 400, status: ReimbursementStatus.reimbursed),
      receipt('d', amountCents: 800, status: ReimbursementStatus.paidWithHsa),
    ]);
    expect(summary.count, 4);
    expect(summary.totalCents, 1500);
    expect(summary.outstandingCents, 300);
  });
}
