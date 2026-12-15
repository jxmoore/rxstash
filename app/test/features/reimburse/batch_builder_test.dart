import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';

import '../../app/helpers.dart';
import '../../data/fixtures.dart';
import 'reimburse_harness.dart';

final List<Receipt> _receipts = [
  receipt('a', amountCents: 1000, serviceDate: DateTime.utc(2026, 1, 5)),
  receipt(
    'b',
    amountCents: 2500,
    serviceDate: DateTime.utc(2026, 2, 5),
    provider: 'Bright Smiles Dental',
    category: CategoryIds.dental,
    description: 'Cleaning',
  ),
  receipt(
    'c',
    amountCents: 4000,
    serviceDate: DateTime.utc(2026, 3, 5),
    provider: 'City Eye Care',
    category: CategoryIds.vision,
    description: 'Glasses',
  ),
  // Already in a draft: not offered.
  receipt('taken', amountCents: 999, provider: 'Taken Pharmacy'),
];

Future<ReimburseHarness> _pumpBuilder(WidgetTester tester) async {
  final h = await pumpReimburse(
    tester,
    receiptsToSave: _receipts,
    seed: (batches) => batches.createDraft(['taken']),
  );
  await tester.tap(find.text('New batch'));
  await tester.pumpAndSettle();
  return h;
}

Finder _pick(String id) => find.byKey(ValueKey('pick-$id'));

Future<ReimbursementBatch> _newest(ReimburseHarness h) async =>
    (await h.batches.watchBatches().first).first;

void main() {
  testWidgets('picks receipts by hand, with search, and creates a draft', (
    tester,
  ) async {
    final h = await _pumpBuilder(tester);

    expect(find.text('New batch'), findsWidgets);
    expect(_pick('a'), findsOneWidget);
    expect(_pick('b'), findsOneWidget);
    expect(_pick('c'), findsOneWidget);
    expect(_pick('taken'), findsNothing);
    expect(find.text('3 available'), findsOneWidget);

    // Nothing selected: can't confirm.
    final confirm = find.byKey(const ValueKey('builder-confirm'));
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

    // Search narrows the list; selections survive it.
    await tester.enterText(find.byType(SearchBar), 'dental');
    await tester.pumpAndSettle();
    expect(_pick('a'), findsNothing);
    await tester.tap(_pick('b'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(SearchBar), '');
    await tester.pumpAndSettle();
    await tester.tap(_pick('c'));
    await tester.pumpAndSettle();

    expect(find.text('2 receipts selected'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('builder-total')),
        matching: find.text(r'$65.00'),
      ),
      findsOneWidget,
    );

    await tester.tap(confirm);
    await tester.pumpAndSettle();

    final batch = await _newest(h);
    expect(batch.status, BatchStatus.draft);
    expect(batch.receiptIds, ['b', 'c']);
    expect(batch.totalCents, 6500);
    expect(currentPath(h.router), Routes.reimburseBatch(batch.id));
  });

  testWidgets('select all toggles every visible receipt', (tester) async {
    await _pumpBuilder(tester);
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect(find.text('3 receipts selected'), findsOneWidget);
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('0 receipts selected'), findsOneWidget);
  });

  testWidgets('fills to a target amount and shows the difference', (
    tester,
  ) async {
    final h = await _pumpBuilder(tester);
    await tester.tap(find.text('Fill to amount'));
    await tester.pumpAndSettle();

    final target = find.byKey(const ValueKey('builder-target'));
    final fill = find.byKey(const ValueKey('builder-fill'));

    await tester.enterText(target, 'abc');
    await tester.tap(fill);
    await tester.pumpAndSettle();
    expect(find.text('Enter an amount like 250.00.'), findsOneWidget);

    // $60: the best fit is a + c ($50), oldest-first among ties.
    await tester.enterText(target, '60');
    await tester.tap(fill);
    await tester.pumpAndSettle();

    CheckboxListTile tile(String id) => tester.widget(_pick(id));
    expect(tile('a').value, isTrue);
    expect(tile('b').value, isFalse);
    expect(tile('c').value, isTrue);
    expect(
      find.text(r'$50.00 of $60.00 target · $10.00 under'),
      findsOneWidget,
    );

    // $35: exactly a + b.
    await tester.enterText(target, '35');
    await tester.tap(fill);
    await tester.pumpAndSettle();
    expect(find.text(r'$35.00 of $35.00 target · exact'), findsOneWidget);

    // Still editable: add c by hand, now over the target.
    await tester.tap(_pick('c'));
    await tester.pumpAndSettle();
    expect(find.text(r'$75.00 of $35.00 target · $40.00 over'), findsOneWidget);
    await tester.tap(_pick('c'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('builder-confirm')));
    await tester.pumpAndSettle();
    final batch = await _newest(h);
    expect(batch.receiptIds, ['a', 'b']);
    expect(batch.totalCents, 3500);
  });
}
