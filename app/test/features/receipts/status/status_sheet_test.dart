import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/receipts/status/status_sheet.dart';

import '../../../app/helpers.dart';
import '../../../data/fixtures.dart';
import '../detail/detail_harness.dart';

const _id = '01JF3K0000000000000000000A';
const _tallPhone = Size(400, 1400);

DateTime _todayUtc() {
  final now = DateTime.now();
  return DateTime.utc(now.year, now.month, now.day);
}

Future<void> _openSheet(WidgetTester tester) =>
    scrollAndTap(tester, find.text('Change status'));

Future<void> _choose(WidgetTester tester, ReimbursementStatus status) async {
  await tester.tap(find.byKey(ValueKey('status-${status.name}')));
  await tester.pumpAndSettle();
}

Finder get _amountField => find.byKey(const ValueKey('reimbursed-amount'));

Future<void> _save(WidgetTester tester) async {
  await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
  await tester.tap(find.widgetWithText(FilledButton, 'Save'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('marks reimbursed with date and amount', (tester) async {
    final h = await pumpDetail(
      tester,
      size: _tallPhone,
      receiptsToSave: [receipt(_id)],
    );
    await _openSheet(tester);
    expect(find.byType(BottomSheet), findsOneWidget);

    await _choose(tester, ReimbursementStatus.reimbursed);
    // Defaults: the receipt amount, today.
    expect(find.widgetWithText(TextField, '23.47'), findsOneWidget);

    await tester.enterText(_amountField, r'$20.10');
    await _save(tester);

    expect(find.byType(BottomSheet), findsNothing);
    final saved = (await h.repository.getReceipt(_id))!;
    expect(saved.status, ReimbursementStatus.reimbursed);
    expect(saved.reimbursedAmountCents, 2010);
    expect(saved.reimbursedDate, _todayUtc());
    expect(find.text('Status: Reimbursed'), findsOneWidget);
  });

  testWidgets('rejects bad amounts', (tester) async {
    final h = await pumpDetail(
      tester,
      size: _tallPhone,
      receiptsToSave: [receipt(_id)],
    );
    await _openSheet(tester);
    await _choose(tester, ReimbursementStatus.reimbursed);

    await tester.enterText(_amountField, '12.345');
    await _save(tester);
    expect(find.text('Enter an amount like 23.47.'), findsOneWidget);

    await tester.enterText(_amountField, '0');
    await _save(tester);
    expect(find.text('Enter how much you were paid.'), findsOneWidget);

    expect(find.byType(BottomSheet), findsOneWidget);
    expect(
      (await h.repository.getReceipt(_id))!.status,
      ReimbursementStatus.unreimbursed,
    );
  });

  testWidgets('rejects a reimbursed date before the service date', (
    tester,
  ) async {
    // E.g. synced from elsewhere with a bad date: the sheet prefills it.
    final h = await pumpDetail(
      tester,
      size: _tallPhone,
      receiptsToSave: [
        receipt(_id, status: ReimbursementStatus.reimbursed).copyWith(
          reimbursedDate: DateTime.utc(2026, 10),
          reimbursedAmountCents: 2347,
        ),
      ],
    );
    await _openSheet(tester);
    await _save(tester);

    expect(
      // Partial match: the message's apostrophe is mis-encoded in
      // lib/domain/receipt_validation.dart.
      find.textContaining('be before the service date.'),
      findsOneWidget,
    );
    expect(
      (await h.repository.getReceipt(_id))!.reimbursedDate,
      DateTime.utc(2026, 10),
    );
  });

  testWidgets('switching back to unreimbursed clears the fields', (
    tester,
  ) async {
    final h = await pumpDetail(
      tester,
      size: _tallPhone,
      receiptsToSave: [
        receipt(_id, status: ReimbursementStatus.reimbursed).copyWith(
          reimbursedDate: DateTime.utc(2026, 12),
          reimbursedAmountCents: 2000,
        ),
      ],
    );
    await _openSheet(tester);
    expect(find.widgetWithText(TextField, '20.00'), findsOneWidget);

    await _choose(tester, ReimbursementStatus.unreimbursed);
    expect(_amountField, findsNothing);
    await _save(tester);

    final saved = (await h.repository.getReceipt(_id))!;
    expect(saved.status, ReimbursementStatus.unreimbursed);
    expect(saved.reimbursedDate, isNull);
    expect(saved.reimbursedAmountCents, isNull);
  });

  testWidgets('cancel saves nothing', (tester) async {
    final h = await pumpDetail(
      tester,
      size: _tallPhone,
      receiptsToSave: [receipt(_id)],
    );
    await _openSheet(tester);
    await _choose(tester, ReimbursementStatus.paidWithHsa);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(
      (await h.repository.getReceipt(_id))!.status,
      ReimbursementStatus.unreimbursed,
    );
  });

  testWidgets('wide layouts use a dialog', (tester) async {
    final h = await pumpDetail(
      tester,
      size: desktopSize,
      receiptsToSave: [receipt(_id)],
    );
    await _openSheet(tester);
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);

    await _choose(tester, ReimbursementStatus.submitted);
    await _save(tester);
    expect(
      (await h.repository.getReceipt(_id))!.status,
      ReimbursementStatus.submitted,
    );
  });

  group('applyStatus', () {
    final base = receipt(_id, status: ReimbursementStatus.reimbursed).copyWith(
      reimbursedDate: DateTime.utc(2026, 12),
      reimbursedAmountCents: 2000,
      reimbursementBatchId: 'batch',
    );

    test('non-reimbursed statuses clear date and amount', () {
      for (final status in [
        ReimbursementStatus.unreimbursed,
        ReimbursementStatus.submitted,
        ReimbursementStatus.paidWithHsa,
      ]) {
        final r = applyStatus(base, status);
        expect(r.status, status);
        expect(r.reimbursedDate, isNull);
        expect(r.reimbursedAmountCents, isNull);
        expect(r.reimbursementBatchId, 'batch');
      }
    });

    test('reimbursed stores a UTC date and the amount', () {
      final r = applyStatus(
        receipt(_id),
        ReimbursementStatus.reimbursed,
        reimbursedDate: DateTime(2026, 12, 5, 14, 30),
        reimbursedAmountCents: 1500,
      );
      expect(r.reimbursedDate, DateTime.utc(2026, 12, 5));
      expect(r.reimbursedAmountCents, 1500);
      expect(r, isA<Receipt>());
    });
  });
}
