import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';

import '../../app/helpers.dart';
import '../../data/fixtures.dart';
import 'reimburse_harness.dart';

DateTime _todayUtc() {
  final now = DateTime.now();
  return DateTime.utc(now.year, now.month, now.day);
}

final List<Receipt> _receipts = [
  receipt('a', amountCents: 1000),
  receipt('b', amountCents: 2000, provider: 'Bright Smiles Dental'),
  receipt('c', amountCents: 500, provider: 'CVS'),
];

const ValueKey<String> _batchKey = ValueKey('batch-total');

/// Pumps the detail of a batch holding a and b, moved to [status].
Future<(ReimburseHarness, String)> _pumpBatch(
  WidgetTester tester,
  BatchStatus status,
) async {
  late String id;
  final h = await pumpReimburse(
    tester,
    receiptsToSave: _receipts,
    seed: (batches) async {
      id = (await batches.createDraft(['a', 'b'])).id;
      if (status == BatchStatus.draft) return;
      await batches.submit(
        id,
        submittedDate: DateTime.utc(2026, 12, 2),
        reference: 'CLM-9',
      );
      if (status == BatchStatus.submitted) return;
      await batches.markReimbursed(
        id,
        reimbursedDate: DateTime.utc(2026, 12, 10),
        totalCents: 2800,
      );
    },
  );
  h.router.go(Routes.reimburseBatch(id));
  await tester.pumpAndSettle();
  return (h, id);
}

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  group('draft', () {
    testWidgets('shows receipts, total, status and timeline', (tester) async {
      final (h, id) = await _pumpBatch(tester, BatchStatus.draft);

      expect(find.text('Draft'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(_batchKey),
          matching: find.text(r'$30.00'),
        ),
        findsOneWidget,
      );
      expect(find.text('Receipts (2)'), findsOneWidget);
      expect(_key('batch-receipt-a'), findsOneWidget);
      expect(_key('batch-receipt-b'), findsOneWidget);
      expect(find.text('Created'), findsOneWidget);
      expect(_key('batch-submit'), findsOneWidget);
      expect(_key('batch-add'), findsOneWidget);
      expect(_key('batch-delete'), findsOneWidget);
      expect(_key('batch-reimbursed'), findsNothing);

      // Tapping a receipt opens its detail.
      await tapVisible(tester, _key('batch-receipt-a'));
      expect(currentPath(h.router), Routes.receiptDetail('a'));
      expect(id, isNotEmpty);
    });

    testWidgets('removes a receipt with undo', (tester) async {
      final (h, id) = await _pumpBatch(tester, BatchStatus.draft);

      await tapVisible(tester, _key('remove-a'));
      expect(_key('batch-receipt-a'), findsNothing);
      expect((await h.batches.getBatch(id))!.receiptIds, ['b']);
      expect(
        find.descendant(
          of: find.byKey(_batchKey),
          matching: find.text(r'$20.00'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect((await h.batches.getBatch(id))!.receiptIds, ['b', 'a']);
      expect(_key('batch-receipt-a'), findsOneWidget);
    });

    testWidgets('adds receipts from the builder', (tester) async {
      final (h, id) = await _pumpBatch(tester, BatchStatus.draft);

      await tapVisible(tester, _key('batch-add'));
      expect(find.text('Add receipts'), findsWidgets);
      expect(_key('pick-a'), findsNothing);
      await tester.tap(_key('pick-c'));
      await tester.pumpAndSettle();
      await tester.tap(_key('builder-confirm'));
      await tester.pumpAndSettle();

      expect((await h.batches.getBatch(id))!.receiptIds, ['a', 'b', 'c']);
      expect(find.text('Receipts (3)'), findsOneWidget);
    });

    testWidgets('deletes after confirming', (tester) async {
      final (h, id) = await _pumpBatch(tester, BatchStatus.draft);

      await tester.tap(_key('batch-delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await h.batches.getBatch(id), isNotNull);

      await tester.tap(_key('batch-delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(await h.batches.getBatch(id), isNull);
      expect(currentPath(h.router), Routes.reimburse);
      expect((await h.receipts.getReceipt('a'))!.reimbursementBatchId, isNull);
    });

    testWidgets('submits with a date and reference', (tester) async {
      final (h, id) = await _pumpBatch(tester, BatchStatus.draft);

      await tapVisible(tester, _key('batch-submit'));
      expect(find.text('Submit batch'), findsOneWidget);
      await tester.enterText(_key('submit-reference'), ' HSA-123 ');
      await tester.tap(_key('submit-confirm'));
      await tester.pumpAndSettle();

      final batch = (await h.batches.getBatch(id))!;
      expect(batch.status, BatchStatus.submitted);
      expect(batch.reference, 'HSA-123');
      expect(batch.submittedDate, _todayUtc());
      expect(
        (await h.receipts.getReceipt('a'))!.status,
        ReimbursementStatus.submitted,
      );
      expect(find.text('Submitted'), findsWidgets);
      expect(_key('batch-reimbursed'), findsOneWidget);
      expect(_key('batch-delete'), findsNothing);
    });

    testWidgets('generates the packet, then opens, shares, saves and prints', (
      tester,
    ) async {
      final (h, id) = await _pumpBatch(tester, BatchStatus.draft);
      expect(_key('packet-open'), findsNothing);

      await tapVisible(tester, _key('packet-generate'));
      expect(h.packets.generated.single.batchId, id);
      expect(h.packets.generated.single.receiptIds, ['a', 'b']);
      expect((await h.batches.getBatch(id))!.packet, '$id.pdf');
      expect(find.text('PDF packet ready'), findsOneWidget);

      await tapVisible(tester, _key('packet-open'));
      expect(h.actions.opened.single, endsWith('$id.pdf'));
      await tapVisible(tester, _key('packet-share'));
      expect(h.actions.shared.single.fileName, startsWith('rxstash-batch-'));
      await tapVisible(tester, _key('packet-save'));
      expect(h.actions.saved, hasLength(1));
      await tapVisible(tester, _key('packet-print'));
      expect(h.actions.printed.single.path, endsWith('$id.pdf'));

      // Changing the draft makes the packet stale.
      await tapVisible(tester, _key('remove-a'));
      expect((await h.batches.getBatch(id))!.packet, isNull);
      expect(_key('packet-open'), findsNothing);
    });
  });

  group('submitted', () {
    testWidgets('is locked and offers the status actions', (tester) async {
      await _pumpBatch(tester, BatchStatus.submitted);

      expect(find.text('Claim CLM-9'), findsOneWidget);
      expect(_key('batch-submit'), findsNothing);
      expect(_key('batch-add'), findsNothing);
      expect(_key('batch-delete'), findsNothing);
      expect(_key('remove-a'), findsNothing);
      expect(_key('batch-reimbursed'), findsOneWidget);
      expect(_key('batch-revert'), findsOneWidget);
      expect(find.textContaining('Dec 2, 2026 · Ref CLM-9'), findsOneWidget);
    });

    testWidgets('marks reimbursed with a per-receipt override', (tester) async {
      final (h, id) = await _pumpBatch(tester, BatchStatus.submitted);

      await tapVisible(tester, _key('batch-reimbursed'));
      // Defaults to the batch total.
      expect(find.widgetWithText(TextField, '30.00'), findsOneWidget);
      await tester.enterText(_key('reimburse-total'), '25');
      await tester.tap(find.text('Per-receipt amounts'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('reimburse-amount-b'), '15.00');
      await tester.tap(_key('reimburse-confirm'));
      await tester.pumpAndSettle();

      final batch = (await h.batches.getBatch(id))!;
      expect(batch.status, BatchStatus.reimbursed);
      expect(batch.reimbursedCents, 2500);
      expect(batch.reimbursedDate, _todayUtc());
      final a = (await h.receipts.getReceipt('a'))!;
      final b = (await h.receipts.getReceipt('b'))!;
      expect(a.status, ReimbursementStatus.reimbursed);
      expect(a.reimbursedAmountCents, 1000);
      expect(b.reimbursedAmountCents, 1500);
      expect(find.text('Reimbursed'), findsWidgets);
    });

    testWidgets('reverts to draft after confirming', (tester) async {
      final (h, id) = await _pumpBatch(tester, BatchStatus.submitted);

      await tapVisible(tester, _key('batch-revert'));
      await tester.tap(find.widgetWithText(FilledButton, 'Revert'));
      await tester.pumpAndSettle();

      final batch = (await h.batches.getBatch(id))!;
      expect(batch.status, BatchStatus.draft);
      expect(batch.submittedDate, isNull);
      expect(
        (await h.receipts.getReceipt('a'))!.status,
        ReimbursementStatus.unreimbursed,
      );
      expect(_key('batch-submit'), findsOneWidget);
    });
  });

  testWidgets('reimbursed is read-only with a summary', (tester) async {
    await _pumpBatch(tester, BatchStatus.reimbursed);

    expect(find.text('Reimbursed'), findsWidgets);
    for (final k in [
      'batch-submit',
      'batch-add',
      'batch-delete',
      'batch-reimbursed',
      'batch-revert',
      'remove-a',
      'packet-generate',
    ]) {
      expect(_key(k), findsNothing, reason: k);
    }
    expect(
      find.text(r'Paid $28.00 of $30.00 claimed ($2.00 less)'),
      findsOneWidget,
    );
    expect(find.textContaining(r'Dec 10, 2026 · $28.00'), findsOneWidget);
  });

  testWidgets('shows a message for a missing batch', (tester) async {
    await pumpReimburse(tester, location: Routes.reimburseBatch('nope'));
    expect(find.text('Batch not found'), findsOneWidget);
  });
}
