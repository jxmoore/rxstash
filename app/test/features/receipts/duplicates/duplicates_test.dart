import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/capture/new_receipt_draft.dart';
import 'package:rxstash/features/receipts/duplicates/duplicate_dialog.dart';
import 'package:rxstash/features/receipts/edit/receipt_form_values.dart';

import '../../../data/fixtures.dart';
import '../detail/detail_harness.dart';

const _existingId = '01JF3K00000000000000EXIST';
const _otherId = '01JF3K00000000000000OTHER';
const _draftId = '01JF3K0000000000000000DRFT';
const _size = Size(500, 1400);
const _phash = 'c3a1e0f09b7d4421';

Receipt _existing({List<Attachment> attachments = const []}) => receipt(
  _existingId,
  provider: 'CVS Pharmacy',
  description: 'Flu shot',
  amountCents: 4000,
  serviceDate: todayAsServiceDate(),
).copyWith(attachments: attachments);

Future<void> _fillAndSave(WidgetTester tester, {String amount = '40'}) async {
  await tester.enterText(find.byKey(const Key('receipt-provider')), 'CVS');
  await tester.enterText(
    find.byKey(const Key('receipt-description')),
    'Flu shot',
  );
  await tester.enterText(find.byKey(const Key('receipt-amount')), amount);
  await tester.tap(find.byKey(const Key('receipt-save-action')));
  await tester.pumpAndSettle();
}

Finder get _dialog => find.byType(AlertDialog);

Future<DetailHarness> _pumpNew(
  WidgetTester tester, {
  required List<Receipt> existing,
  NewReceiptDraft? draft,
}) async {
  final h = await pumpDetail(
    tester,
    size: _size,
    receiptsToSave: existing,
    location: Routes.receipts,
  );
  if (draft != null) {
    for (final a in draft.attachments) {
      DetailHarness.writeAttachmentFile(h.store, draft.receiptId, a);
    }
  }
  h.router.go(Routes.newReceipt, extra: draft);
  await tester.pumpAndSettle();
  return h;
}

void main() {
  group('saving a new receipt', () {
    testWidgets('lists the matches; Cancel goes back to the form', (
      tester,
    ) async {
      final h = await _pumpNew(tester, existing: [_existing()]);
      await _fillAndSave(tester);

      expect(_dialog, findsOneWidget);
      expect(find.text('Possible duplicate'), findsOneWidget);
      final tile = find.byKey(const ValueKey('duplicate-$_existingId'));
      expect(
        find.descendant(of: tile, matching: find.text('CVS Pharmacy')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tile, matching: find.text(r'$40.00')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: tile,
          matching: find.textContaining('Same date and amount'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(find.text('New receipt'), findsOneWidget);
      final all = await h.repository.findDuplicateCandidates(_existing());
      expect(all, isEmpty, reason: 'nothing new was saved');
    });

    testWidgets('Save anyway saves the new receipt', (tester) async {
      final h = await _pumpNew(tester, existing: [_existing()]);
      await _fillAndSave(tester);
      await tester.tap(find.text('Save anyway'));
      await tester.pumpAndSettle();

      expect(find.text('Status: Unreimbursed'), findsOneWidget);
      final matches = await h.repository.findDuplicateCandidates(_existing());
      expect(matches.single.receipt.provider, 'CVS');
    });

    testWidgets('no dialog when nothing matches', (tester) async {
      final h = await _pumpNew(tester, existing: [_existing()]);
      await _fillAndSave(tester, amount: '12.50');
      expect(_dialog, findsNothing);
      expect(find.text('Status: Unreimbursed'), findsOneWidget);
      expect(await h.repository.findDuplicateCandidates(_existing()), isEmpty);
    });

    testWidgets('Open existing discards the draft and its files', (
      tester,
    ) async {
      final h = await _pumpNew(
        tester,
        existing: [_existing()],
        draft: const NewReceiptDraft(
          receiptId: _draftId,
          attachments: [Attachment(file: 'img_1.jpg', mime: 'image/jpeg')],
        ),
      );
      final dir = h.store.receiptDir(_draftId);
      expect(dir.existsSync(), isTrue);

      await _fillAndSave(tester);
      await tester.tap(find.text('Open existing'));
      await pumpUntil(
        tester,
        () => !dir.existsSync(),
        reason: 'the draft files to be deleted',
      );

      expect(currentPathOf(h), Routes.receiptDetail(_existingId));
      expect(await h.repository.getReceipt(_draftId), isNull);
    });
  });

  testWidgets('after capture, a near-identical image warns once', (
    tester,
  ) async {
    final h = await _pumpNew(
      tester,
      existing: [
        _existing(
          attachments: const [
            Attachment(file: 'img_1.jpg', mime: 'image/jpeg', phash: _phash),
          ],
        ),
      ],
      draft: const NewReceiptDraft(
        receiptId: _draftId,
        attachments: [
          Attachment(file: 'img_1.jpg', mime: 'image/jpeg', phash: _phash),
        ],
      ),
    );

    expect(_dialog, findsOneWidget);
    expect(find.textContaining('Near-identical image'), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('New receipt'), findsOneWidget);

    // Already shown: saving doesn't ask again.
    await _fillAndSave(tester);
    expect(_dialog, findsNothing);
    expect(await h.repository.getReceipt(_draftId), isNotNull);
  });

  group('detail banner', () {
    Receipt other({List<String> tags = const []}) => receipt(
      _otherId,
      provider: 'CVS',
      amountCents: 4000,
      serviceDate: todayAsServiceDate(),
      tags: tags,
    );

    testWidgets('links to the matches', (tester) async {
      final h = await pumpDetail(
        tester,
        size: _size,
        receiptsToSave: [_existing(), other()],
        location: Routes.receiptDetail(_otherId),
      );
      expect(find.byKey(const Key('duplicate-banner')), findsOneWidget);
      expect(find.text('Possible duplicate'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('duplicate-$_existingId')));
      await tester.pumpAndSettle();
      expect(currentPathOf(h), Routes.receiptDetail(_existingId));
      // The other side shows the banner too.
      expect(find.byKey(const ValueKey('duplicate-$_otherId')), findsOne);
    });

    testWidgets('"Not a duplicate" tags the receipt and hides it', (
      tester,
    ) async {
      final h = await pumpDetail(
        tester,
        size: _size,
        receiptsToSave: [_existing(), other()],
        location: Routes.receiptDetail(_otherId),
      );
      await tester.tap(find.text('Not a duplicate'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('duplicate-banner')), findsNothing);
      expect((await h.repository.getReceipt(_otherId))!.tags, [
        notDuplicateTag,
      ]);

      // Nor is it listed on the other receipt.
      h.router.go(Routes.receiptDetail(_existingId));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('duplicate-banner')), findsNothing);
    });

    testWidgets('no banner without matches', (tester) async {
      await pumpDetail(
        tester,
        size: _size,
        receiptsToSave: [_existing(), receipt(_otherId, amountCents: 1)],
        location: Routes.receiptDetail(_otherId),
      );
      expect(find.byKey(const Key('duplicate-banner')), findsNothing);
    });
  });
}

String currentPathOf(DetailHarness h) => h.router.state.uri.path;
