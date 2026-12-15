import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/receipts/detail/attachment_viewer.dart';
import 'package:rxstash/features/receipts/detail/status_timeline.dart';

import '../../../app/helpers.dart';
import '../../../data/fixtures.dart';
import 'detail_harness.dart';

const _id = '01JF3K0000000000000000000A';
const _tallPhone = Size(400, 1400);

const _image = Attachment(file: 'img_1.jpg', mime: 'image/jpeg');
const _pdf = Attachment(
  file: 'doc_1.pdf',
  mime: 'application/pdf',
  kind: AttachmentKind.eob,
);

Receipt _receipt({List<Attachment> attachments = const [_image]}) => receipt(
  _id,
  tags: ['prescription', 'kids'],
  notes: 'Picked up after the clinic visit.',
).copyWith(attachments: attachments);

void main() {
  testWidgets('shows the receipt fields', (tester) async {
    await pumpDetail(tester, size: _tallPhone, receiptsToSave: [_receipt()]);

    expect(find.text('Walgreens'), findsWidgets);
    expect(find.text('Amoxicillin 500mg'), findsOneWidget);
    expect(find.text(r'$23.47'), findsOneWidget);
    expect(find.text('Nov 3, 2026'), findsWidgets);
    expect(find.text('Pharmacy'), findsOneWidget);
    expect(find.text('Personal card'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'prescription'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'kids'), findsOneWidget);
    expect(find.text('Picked up after the clinic visit.'), findsOneWidget);
    expect(find.text('Status: Unreimbursed'), findsOneWidget);
    expect(find.byType(StatusTimeline), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
  });

  testWidgets('missing receipt shows a friendly message', (tester) async {
    await pumpDetail(
      tester,
      size: phoneSize,
      location: Routes.receiptDetail('nope'),
    );
    expect(find.text('Receipt not found'), findsOneWidget);
    expect(find.byTooltip('Edit'), findsNothing);
  });

  testWidgets('soft-deleted receipt shows the not-found message', (
    tester,
  ) async {
    await pumpDetail(
      tester,
      size: phoneSize,
      receiptsToSave: [receipt(_id, deleted: true)],
    );
    expect(find.text('Receipt not found'), findsOneWidget);
  });

  testWidgets('delete asks first, then hides the receipt', (tester) async {
    final h = await pumpDetail(
      tester,
      size: phoneSize,
      receiptsToSave: [_receipt()],
    );

    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this receipt?'), findsOneWidget);

    // Cancel keeps it.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await h.repository.getReceipt(_id), isNotNull);

    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(await h.repository.getReceipt(_id), isNull);
    expect(currentPath(h.router), Routes.receipts);
    expect(find.text('Receipt deleted'), findsOneWidget);
  });

  testWidgets('edit goes to the edit route', (tester) async {
    final h = await pumpDetail(
      tester,
      size: phoneSize,
      receiptsToSave: [_receipt()],
    );
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    expect(currentPath(h.router), Routes.receiptEdit(_id));
  });

  testWidgets('phone shows a back arrow', (tester) async {
    await pumpDetail(
      tester,
      size: phoneSize,
      receiptsToSave: [_receipt()],
      location: Routes.receipts,
    ).then((h) async {
      h.router.go(Routes.receiptDetail(_id));
      await tester.pumpAndSettle();
    });
    expect(find.byType(BackButton), findsOneWidget);
  });

  testWidgets('no back arrow at desktop width', (tester) async {
    final h = await pumpDetail(
      tester,
      size: desktopSize,
      receiptsToSave: [_receipt()],
      location: Routes.receipts,
    );
    h.router.go(Routes.receiptDetail(_id));
    await tester.pumpAndSettle();

    expect(find.text('Amoxicillin 500mg'), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
  });

  testWidgets('tapping an image opens it full screen', (tester) async {
    await pumpDetail(tester, size: _tallPhone, receiptsToSave: [_receipt()]);
    await tester.tap(find.byType(ZoomableImage));
    await tester.pumpAndSettle();
    expect(find.byType(FullScreenImageViewer), findsOneWidget);
  });

  testWidgets('pages to a PDF tile', (tester) async {
    await pumpDetail(
      tester,
      size: _tallPhone,
      receiptsToSave: [
        _receipt(attachments: [_image, _pdf]),
      ],
    );
    await scrollAndTap(tester, find.byTooltip('Next attachment'));
    expect(find.byType(PdfTile), findsOneWidget);
  });

  test('timeline shows reimbursed date and amount', () {
    final steps = timelineSteps(
      receipt(_id, status: ReimbursementStatus.reimbursed).copyWith(
        reimbursedDate: DateTime.utc(2026, 12),
        reimbursedAmountCents: 2000,
      ),
    );
    expect(steps.map((s) => s.title), ['Added', 'Submitted', 'Reimbursed']);
    expect(steps.every((s) => s.done), isTrue);
    expect(steps.last.detail, r'Dec 1, 2026 · $20.00');
  });
}
