import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/capture/capture_source.dart';
import 'package:rxstash/features/receipts/detail/attachment_viewer.dart';
import 'package:rxstash/features/receipts/pages/pdf_preview.dart';

import '../../../data/fixtures.dart';
import '../../capture/fake_capture_source.dart';
import '../detail/detail_harness.dart';

const _id = '01JF3K0000000000000000000A';
const _tall = Size(500, 1600);

const _img1 = Attachment(file: 'img_1.jpg', mime: 'image/jpeg');
const _img2 = Attachment(file: 'img_2.jpg', mime: 'image/jpeg');
const _pdf = Attachment(
  file: 'doc_1.pdf',
  mime: 'application/pdf',
  kind: AttachmentKind.eob,
);

final Uint8List _pdfBytes = Uint8List.fromList(
  utf8.encode(
    '%PDF-1.4\n1 0 obj << /Type /Pages /Count 2 >> endobj\n'
    '2 0 obj << /Type /Page >> endobj\n3 0 obj << /Type/Page >> endobj\n'
    'trailer << >>\n%%EOF\n',
  ),
);

final Uint8List _png = img.encodePng(
  img.Image(width: 8, height: 8)..clear(img.ColorRgb8(200, 200, 200)),
);

Receipt _receipt(List<Attachment> attachments) =>
    receipt(_id).copyWith(attachments: attachments);

Finder _page(String file) => find.byKey(ValueKey('page-$file'));

Future<List<String>> _files(DetailHarness h) async => [
  for (final a in (await h.repository.getReceipt(_id))!.attachments) a.file,
];

void main() {
  testWidgets('shows "Page n of m" and the strip selects pages', (
    tester,
  ) async {
    await pumpDetail(
      tester,
      size: _tall,
      receiptsToSave: [
        _receipt([_img1, _img2, _pdf]),
      ],
    );

    expect(find.text('Page 1 of 3'), findsOneWidget);
    expect(_page('img_1.jpg'), findsOneWidget);
    expect(_page('doc_1.pdf'), findsOneWidget);

    await tester.tap(_page('doc_1.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('Page 3 of 3'), findsOneWidget);
    expect(find.byType(PdfTile), findsOneWidget);

    await tester.tap(find.byTooltip('Previous attachment'));
    await tester.pumpAndSettle();
    expect(find.text('Page 2 of 3'), findsOneWidget);
  });

  testWidgets('one page shows no page label', (tester) async {
    await pumpDetail(
      tester,
      size: _tall,
      receiptsToSave: [
        _receipt([_img1]),
      ],
    );
    expect(find.byKey(const Key('page-label')), findsNothing);
    expect(_page('img_1.jpg'), findsOneWidget);
  });

  testWidgets('Add page stores the file and appends it to the receipt', (
    tester,
  ) async {
    final source = FakeCaptureSource(
      results: [
        [CapturedFile(name: 'eob.pdf', bytes: _pdfBytes)],
      ],
    );
    final h = await pumpDetail(
      tester,
      size: _tall,
      receiptsToSave: [
        _receipt([_img1]),
      ],
      captureSource: source,
    );

    await scrollAndTap(tester, find.byKey(const Key('add-page')));
    // Several capture options: the sheet asks which one.
    await tester.tap(find.text('Choose files'));
    await pumpUntil(
      tester,
      () => find.text('Page added').evaluate().isNotEmpty,
      reason: 'the added page',
    );

    expect(source.picks, [CaptureAction.files]);
    final saved = (await h.repository.getReceipt(_id))!;
    expect(saved.attachments, hasLength(2));
    final added = saved.attachments.last;
    expect(added.mime, 'application/pdf');
    expect(h.store.fileFor(_id, added).readAsBytesSync(), _pdfBytes);
    // The new page is shown.
    expect(find.text('Page 2 of 2'), findsOneWidget);
  });

  testWidgets('unsupported picked files are reported and not added', (
    tester,
  ) async {
    final h = await pumpDetail(
      tester,
      size: _tall,
      receiptsToSave: [
        _receipt([_img1]),
      ],
      captureSource: FakeCaptureSource(
        supportsDrop: true,
        results: [
          [
            CapturedFile(name: 'notes.txt', bytes: Uint8List.fromList([1, 2])),
          ],
        ],
      ),
    );

    await scrollAndTap(tester, find.byKey(const Key('add-page')));
    expect(find.textContaining('"notes.txt" isn\'t a supported'), findsOne);
    expect(await _files(h), ['img_1.jpg']);
  });

  testWidgets('removing a page asks first, then deletes its file', (
    tester,
  ) async {
    final h = await pumpDetail(
      tester,
      size: _tall,
      receiptsToSave: [
        _receipt([_img1, _img2]),
      ],
    );
    final file = h.store.fileFor(_id, _img2);
    expect(file.existsSync(), isTrue);

    await scrollAndTap(tester, find.byTooltip('Remove page 2'));
    expect(find.text('Remove page 2?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await _files(h), ['img_1.jpg', 'img_2.jpg']);

    await scrollAndTap(tester, find.byTooltip('Remove page 2'));
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await pumpUntil(
      tester,
      () => !file.existsSync(),
      reason: 'the file to be deleted',
    );

    expect(await _files(h), ['img_1.jpg']);
    expect(h.store.fileFor(_id, _img1).existsSync(), isTrue);
    expect(_page('img_2.jpg'), findsNothing);
  });

  testWidgets('dragging a page reorders the attachments', (tester) async {
    final h = await pumpDetail(
      tester,
      size: _tall,
      receiptsToSave: [
        _receipt([_img1, _img2, _pdf]),
      ],
    );
    await tester.ensureVisible(_page('img_1.jpg'));
    await tester.pumpAndSettle();

    // Touch: long-press, then drag past the third page.
    final gesture = await tester.startGesture(
      tester.getCenter(_page('img_1.jpg')),
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(25, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(await _files(h), ['img_2.jpg', 'doc_1.pdf', 'img_1.jpg']);
  });

  testWidgets('a PDF tile shows its name, page count and first page', (
    tester,
  ) async {
    final loader = FakePdfPreviewLoader(
      PdfPreview(pageCount: 3, thumbnailPng: _png),
    );
    final h = await pumpDetail(
      tester,
      size: _tall,
      receiptsToSave: [
        _receipt([_pdf]),
      ],
      pdfLoader: loader,
    );

    expect(find.byType(PdfTile), findsOneWidget);
    expect(find.text('doc_1.pdf'), findsOneWidget);
    expect(find.text('Explanation of benefits · 3 pages'), findsOneWidget);
    expect(find.byKey(const Key('pdf-thumbnail')), findsOneWidget);
    expect(loader.loaded, contains(h.store.fileFor(_id, _pdf).path));

    await scrollAndTap(tester, find.text('Open PDF'));
    expect(h.fileActions.opened, [h.store.fileFor(_id, _pdf).path]);
  });

  testWidgets('a PDF without a preview shows the icon', (tester) async {
    await pumpDetail(
      tester,
      size: _tall,
      receiptsToSave: [
        _receipt([_pdf]),
      ],
    );
    expect(find.byKey(const Key('pdf-thumbnail')), findsNothing);
    expect(find.text('Explanation of benefits'), findsWidgets);
    expect(find.byIcon(Icons.picture_as_pdf_outlined), findsWidgets);
  });

  group('pdfPageCount', () {
    test('counts page objects, not the page tree', () {
      expect(pdfPageCount(_pdfBytes), 2);
    });

    test('is null when no page object is visible', () {
      expect(
        pdfPageCount(Uint8List.fromList(utf8.encode('%PDF-1.7\n%%EOF'))),
        isNull,
      );
    });
  });
}
