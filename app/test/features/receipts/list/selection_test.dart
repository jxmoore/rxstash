import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/data/batch_repository.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';
import 'package:rxstash/features/receipts/list/receipt_search_field.dart';

import '../../../app/helpers.dart';
import '../../../data/fixtures.dart';

// Listed newest first: c, b, a.
final List<Receipt> _seed = [
  receipt('a', amountCents: 1000, serviceDate: DateTime.utc(2025, 3)),
  receipt(
    'b',
    provider: 'Bright Smiles Dental',
    category: CategoryIds.dental,
    amountCents: 2000,
    serviceDate: DateTime.utc(2025, 5),
    tags: const ['kids'],
  ),
  receipt(
    'c',
    provider: 'City Eye Care',
    category: CategoryIds.vision,
    amountCents: 3000,
    status: ReimbursementStatus.reimbursed,
    serviceDate: DateTime.utc(2025, 8),
  ).copyWith(
    reimbursedDate: DateTime.utc(2025, 9),
    reimbursedAmountCents: 3000,
  ),
];

class _App {
  new(this.tester, this.router, this.repo, this.batches);

  final WidgetTester tester;
  final GoRouter router;
  final ReceiptRepository repo;
  final BatchRepository batches;

  Future<Receipt?> load(String id) => repo.getReceipt(id);

  Future<void> click(String id, {LogicalKeyboardKey? modifier}) async {
    if (modifier != null) await tester.sendKeyDownEvent(modifier);
    await tester.tap(row(id));
    if (modifier != null) await tester.sendKeyUpEvent(modifier);
    await tester.pumpAndSettle();
  }

  Future<void> ctrl(LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  Future<void> key(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  Future<void> action(String tooltip) async {
    await tester.tap(find.byTooltip(tooltip));
    await tester.pumpAndSettle();
  }

  Future<void> more(String label) async {
    await action('More actions');
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }
}

Future<_App> _pump(WidgetTester tester, {Size size = desktopSize}) async {
  final db = memoryDatabase();
  final repo = LocalReceiptRepository(db);
  await tester.runAsync(() async {
    for (final r in _seed) {
      await repo.save(r);
    }
  });
  final router = await pumpApp(
    tester,
    size: size,
    initialLocation: Routes.receipts,
    db: db,
  );
  return _App(tester, router, repo, LocalBatchRepository(db));
}

Finder row(String id) => find.byKey(ValueKey('receipt-$id'));

String? get _count => _text('selection-count');
String? get _total => _text('selection-total');

String? _text(String key) {
  final f = find.byKey(ValueKey(key));
  if (f.evaluate().isEmpty) return null;
  return (f.evaluate().single.widget as Text).data;
}

DateTime get _today {
  final now = DateTime.now();
  return DateTime.utc(now.year, now.month, now.day);
}

void main() {
  group('selecting on desktop', () {
    testWidgets('Ctrl-click toggles, Shift-click selects a range', (
      tester,
    ) async {
      final app = await _pump(tester);
      expect(_count, isNull);

      await app.click('c', modifier: LogicalKeyboardKey.controlLeft);
      expect(_count, '1 selected');
      expect(_total, r'$30.00');
      expect(find.byType(Checkbox), findsNWidgets(3));

      await app.click('a', modifier: LogicalKeyboardKey.controlLeft);
      expect(_count, '2 selected');
      expect(_total, r'$40.00');

      await app.click('a', modifier: LogicalKeyboardKey.controlLeft);
      expect(_count, '1 selected');

      // Range from the anchor (a, last toggled) to c.
      await app.click('c', modifier: LogicalKeyboardKey.shiftLeft);
      expect(_count, '3 selected');
      expect(_total, r'$60.00');

      // A plain click opens the receipt and ends the selection.
      await app.click('b');
      expect(_count, isNull);
      expect(currentPath(app.router), Routes.receiptDetail('b'));
    });

    testWidgets('checkboxes toggle and Clear selection ends it', (
      tester,
    ) async {
      final app = await _pump(tester);
      await app.click('b', modifier: LogicalKeyboardKey.controlLeft);
      await tester.tap(find.byKey(const ValueKey('select-a')));
      await tester.pumpAndSettle();
      expect(_count, '2 selected');

      await app.action('Clear selection');
      expect(_count, isNull);
      expect(find.text('Receipts'), findsWidgets);
    });

    testWidgets('Ctrl+A selects all visible, Esc clears', (tester) async {
      final app = await _pump(tester);
      await app.click('a', modifier: LogicalKeyboardKey.controlLeft);

      await app.ctrl(LogicalKeyboardKey.keyA);
      expect(_count, '3 selected');

      await app.key(LogicalKeyboardKey.escape);
      expect(_count, isNull);
    });

    testWidgets('Select all in the menu', (tester) async {
      final app = await _pump(tester);
      await app.click('a', modifier: LogicalKeyboardKey.controlLeft);
      await app.more('Select all');
      expect(_count, '3 selected');
    });

    testWidgets('Delete deletes the selection, Undo restores it', (
      tester,
    ) async {
      final app = await _pump(tester);
      await app.click('a', modifier: LogicalKeyboardKey.controlLeft);
      await app.click('b', modifier: LogicalKeyboardKey.controlLeft);

      await app.key(LogicalKeyboardKey.delete);
      expect(find.text('Deleted 2 receipts.'), findsOneWidget);
      expect(_count, isNull);
      expect(row('a'), findsNothing);
      expect(row('b'), findsNothing);
      expect(await app.load('a'), isNull);
      expect(await app.load('b'), isNull);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(row('a'), findsOneWidget);
      expect((await app.load('b'))!.tags, ['kids']);
    });

    testWidgets('the Delete button deletes too', (tester) async {
      final app = await _pump(tester);
      await app.click('c', modifier: LogicalKeyboardKey.controlLeft);
      await app.action('Delete');
      expect(await app.load('c'), isNull);
      expect(find.text('Deleted 1 receipt.'), findsOneWidget);
    });

    testWidgets('Mark reimbursed asks for a date and skips reimbursed ones', (
      tester,
    ) async {
      final app = await _pump(tester);
      await app.click('a', modifier: LogicalKeyboardKey.controlLeft);
      await app.ctrl(LogicalKeyboardKey.keyA);
      expect(_count, '3 selected');

      await app.action('Mark reimbursed');
      expect(find.text('Mark 3 receipts reimbursed'), findsOneWidget);
      // Cancel changes nothing.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect((await app.load('a'))!.status, ReimbursementStatus.unreimbursed);

      await app.action('Mark reimbursed');
      await tester.tap(find.widgetWithText(FilledButton, 'Mark reimbursed'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Marked 2 receipts reimbursed. Skipped 1 already reimbursed.',
        ),
        findsOneWidget,
      );
      final a = (await app.load('a'))!;
      expect(a.status, ReimbursementStatus.reimbursed);
      expect(a.reimbursedDate, _today);
      expect(a.reimbursedAmountCents, 1000);
      expect((await app.load('b'))!.reimbursedAmountCents, 2000);
      // Untouched.
      expect((await app.load('c'))!.reimbursedDate, DateTime.utc(2025, 9));
      // Still selected for the next action.
      expect(_count, '3 selected');
    });

    testWidgets('Mark unreimbursed clears payment details', (tester) async {
      final app = await _pump(tester);
      await app.click('c', modifier: LogicalKeyboardKey.controlLeft);
      await app.click('a', modifier: LogicalKeyboardKey.controlLeft);
      await app.more('Mark unreimbursed');

      expect(find.text('Marked 1 receipt unreimbursed.'), findsOneWidget);
      final c = (await app.load('c'))!;
      expect(c.status, ReimbursementStatus.unreimbursed);
      expect(c.reimbursedDate, isNull);
      expect(c.reimbursedAmountCents, isNull);
    });

    testWidgets('Set category moves every selected receipt', (tester) async {
      final app = await _pump(tester);
      await app.click('a', modifier: LogicalKeyboardKey.controlLeft);
      await app.click('b', modifier: LogicalKeyboardKey.controlLeft);
      await app.more('Set category');
      expect(find.text('Set category of 2 receipts'), findsOneWidget);
      await tester.tap(find.widgetWithText(SimpleDialogOption, 'Vision').last);
      await tester.pumpAndSettle();

      expect((await app.load('a'))!.category, CategoryIds.vision);
      expect((await app.load('b'))!.category, CategoryIds.vision);
      expect(find.text('Moved 2 receipts to Vision.'), findsOneWidget);
    });

    testWidgets('Add tag and Remove tag', (tester) async {
      final app = await _pump(tester);
      await app.click('a', modifier: LogicalKeyboardKey.controlLeft);
      await app.click('b', modifier: LogicalKeyboardKey.controlLeft);

      await app.more('Add tag');
      await tester.enterText(
        find.byKey(const Key('bulk-tag-input')),
        '#Taxes 2025, kids',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Add tag'));
      await tester.pumpAndSettle();
      expect((await app.load('a'))!.tags, ['taxes 2025', 'kids']);
      expect((await app.load('b'))!.tags, ['kids', 'taxes 2025']);

      await app.more('Remove tag');
      await tester.tap(find.widgetWithText(SimpleDialogOption, 'kids'));
      await tester.pumpAndSettle();
      expect((await app.load('a'))!.tags, ['taxes 2025']);
      expect((await app.load('b'))!.tags, ['taxes 2025']);
      expect(find.text('Removed kids from 2 receipts.'), findsOneWidget);
    });

    testWidgets('Add to batch: a new draft, skipping ineligible receipts', (
      tester,
    ) async {
      final app = await _pump(tester);
      await app.click('a', modifier: LogicalKeyboardKey.controlLeft);
      await app.ctrl(LogicalKeyboardKey.keyA);
      expect(_count, '3 selected');

      await app.action('Add to reimbursement batch');
      expect(find.text('Add to reimbursement batch'), findsWidgets);
      expect(find.textContaining('1 receipt can’t join a batch'), findsOne);
      await tester.tap(find.text('New draft batch'));
      await tester.pumpAndSettle();

      final batch = (await app.batches.watchBatches().first).single;
      expect(batch.status, BatchStatus.draft);
      expect(batch.receiptIds, ['b', 'a']);
      expect((await app.load('a'))!.reimbursementBatchId, batch.id);
      expect(
        find.text(
          'Added 2 receipts to the batch. Skipped 1 receipt already in a '
          'batch or not unreimbursed.',
        ),
        findsOneWidget,
      );
      expect(_count, isNull);

      await tester.tap(find.text('View'));
      await tester.pumpAndSettle();
      expect(currentPath(app.router), Routes.reimburseBatch(batch.id));
    });

    testWidgets('Add to batch: an existing draft', (tester) async {
      final app = await _pump(tester);
      final draft = await app.batches.createDraft(const []);
      await tester.pumpAndSettle();

      await app.click('a', modifier: LogicalKeyboardKey.controlLeft);
      await app.action('Add to reimbursement batch');
      await tester.tap(find.textContaining('Draft from'));
      await tester.pumpAndSettle();

      expect((await app.batches.getBatch(draft.id))!.receiptIds, ['a']);
    });

    testWidgets('Add to batch with nothing eligible says so', (tester) async {
      final app = await _pump(tester);
      await app.click('c', modifier: LogicalKeyboardKey.controlLeft);
      await app.action('Add to reimbursement batch');
      expect(find.textContaining('None of these can join a batch'), findsOne);
      expect(await app.batches.watchBatches().first, isEmpty);
    });

    testWidgets('Export selected opens export with the ids', (tester) async {
      final app = await _pump(tester);
      await app.click('a', modifier: LogicalKeyboardKey.controlLeft);
      await app.click('c', modifier: LogicalKeyboardKey.controlLeft);
      await app.action('Export selected');

      expect(currentPath(app.router), Routes.export);
      expect(app.router.state.extra, ['c', 'a']);
    });
  });

  group('selecting on a phone', () {
    testWidgets('long-press starts selection, taps toggle, Back ends it', (
      tester,
    ) async {
      final app = await _pump(tester, size: phoneSize);
      await tester.longPress(row('b'));
      await tester.pumpAndSettle();
      expect(_count, '1 selected');
      expect(find.byType(Checkbox), findsNWidgets(3));

      await app.click('a');
      expect(_count, '2 selected');
      expect(currentPath(app.router), Routes.receipts);

      await app.click('a');
      expect(_count, '1 selected');

      // System back clears the selection instead of leaving.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_count, isNull);
      expect(find.byType(Checkbox), findsNothing);
    });

    testWidgets('changing the search clears the selection', (tester) async {
      await _pump(tester, size: phoneSize);
      await tester.longPress(row('b'));
      await tester.pumpAndSettle();
      expect(_count, '1 selected');

      await tester.enterText(find.byType(ReceiptSearchField), 'smiles');
      await tester.pump(ReceiptSearchField.debounce);
      await tester.pumpAndSettle();
      expect(_count, isNull);
      expect(row('b'), findsOneWidget);
    });
  });
}
