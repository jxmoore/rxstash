import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';

import '../../app/helpers.dart';
import '../../data/fixtures.dart';
import 'reimburse_harness.dart';

void main() {
  testWidgets('shows an empty state with no batches', (tester) async {
    await pumpReimburse(tester, receiptsToSave: [receipt('a')]);

    expect(find.text('No batches yet'), findsOneWidget);
    expect(find.text('New batch'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('summary-outstanding')),
        matching: find.text(r'$23.47'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('groups batches by status, newest first, with totals', (
    tester,
  ) async {
    final h = await pumpReimburse(
      tester,
      receiptsToSave: [
        receipt('a', amountCents: 1000),
        receipt('b', amountCents: 2000),
        receipt('c', amountCents: 3000),
        receipt('d', amountCents: 4000),
        receipt('e', amountCents: 500),
      ],
      seed: (batches) async {
        final reimbursed = await batches.createDraft(['c']);
        await batches.submit(
          reimbursed.id,
          submittedDate: DateTime.utc(2026, 11, 2),
        );
        await batches.markReimbursed(
          reimbursed.id,
          reimbursedDate: DateTime.utc(2026, 11, 20),
          totalCents: 3000,
        );
        final submitted = await batches.createDraft(['b']);
        await batches.submit(
          submitted.id,
          submittedDate: DateTime.utc(2026, 12, 2),
          reference: 'CLM-7',
        );
        await batches.createDraft(['a']);
        await batches.createDraft(['e']);
      },
    );

    final all = await h.batches.watchBatches().first;
    final drafts = [
      for (final b in all)
        if (b.status == BatchStatus.draft) b,
    ];

    // Section order and contents.
    final draftY = tester.getTopLeft(find.text('Drafts (2)')).dy;
    final submittedY = tester.getTopLeft(find.text('Submitted (1)')).dy;
    final reimbursedY = tester.getTopLeft(find.text('Reimbursed (1)')).dy;
    expect(draftY, lessThan(submittedY));
    expect(submittedY, lessThan(reimbursedY));

    // Newest draft (holding "e") first.
    final newest = tester.getTopLeft(
      find.byKey(ValueKey('batch-${drafts[0].id}')),
    );
    final older = tester.getTopLeft(
      find.byKey(ValueKey('batch-${drafts[1].id}')),
    );
    expect(drafts[0].receiptIds, ['e']);
    expect(newest.dy, lessThan(older.dy));
    expect(older.dy, lessThan(submittedY));

    // The submitted batch shows its reference, count and dates.
    expect(find.text('Claim CLM-7'), findsOneWidget);
    expect(
      find.textContaining('1 receipt · Created', findRichText: true),
      findsNWidgets(4),
    );
    expect(find.textContaining('Submitted Dec 2, 2026'), findsOneWidget);
    expect(find.textContaining('Reimbursed Nov 20, 2026'), findsOneWidget);

    // Outstanding: a, d, e (unreimbursed, drafts included). In flight: b.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('summary-outstanding')),
        matching: find.text(r'$55.00'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('summary-in-flight')),
        matching: find.text(r'$20.00'),
      ),
      findsOneWidget,
    );

    // Tapping a batch opens its detail.
    await tester.tap(find.text('Claim CLM-7'));
    await tester.pumpAndSettle();
    expect(
      currentPath(h.router),
      Routes.reimburseBatch(all.firstWhere((b) => b.reference != null).id),
    );
  });
}
