import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/app/router.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/capture/capture_source.dart';
import 'package:rxstash/features/capture/new_receipt_draft.dart';

import '../../../data/fixtures.dart';
import '../../capture/fake_capture_source.dart';
import '../detail/detail_harness.dart';

const _id = '01JF3K0000000000000000000A';
const _draftId = '01JF3K0000000000000000DRFT';
const _size = Size(500, 1400);

const _img1 = Attachment(file: 'img_1.jpg', mime: 'image/jpeg');
const _img2 = Attachment(file: 'img_2.jpg', mime: 'image/jpeg');

final Uint8List _pdfBytes = Uint8List.fromList(
  utf8.encode('%PDF-1.4\n1 0 obj << /Type /Page >> endobj\n%%EOF\n'),
);

FakeCaptureSource _source() => FakeCaptureSource(
  supportsDrop: true,
  results: [
    [CapturedFile(name: 'eob.pdf', bytes: _pdfBytes)],
  ],
);

Finder _page(String file) => find.byKey(ValueKey('page-$file'));

/// Whether the page strip is idle again (its Add page tile is enabled).
bool _idle(WidgetTester tester) =>
    tester.widget<OutlinedButton>(find.byKey(const Key('add-page'))).enabled;

Future<void> _addPage(WidgetTester tester) async {
  await scrollAndTap(tester, find.byKey(const Key('add-page')));
  await pumpUntil(
    tester,
    () => _page('doc_1.pdf').evaluate().isNotEmpty && _idle(tester),
    reason: 'the added page',
  );
}

Future<void> _removePage(WidgetTester tester, int number, File file) async {
  final count = find.byTooltip(RegExp('^Remove page')).evaluate().length;
  await scrollAndTap(tester, find.byTooltip('Remove page $number'));
  await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
  await pumpUntil(
    tester,
    () =>
        !file.existsSync() &&
        _idle(tester) &&
        find.byTooltip(RegExp('^Remove page')).evaluate().length < count,
    reason: 'the page to be removed',
  );
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('receipt-save-action')));
  await pumpUntil(
    tester,
    () => find.text('Status: Unreimbursed').evaluate().isNotEmpty,
    reason: 'the detail screen',
  );
}

void main() {
  testWidgets('editing a saved receipt changes its pages right away', (
    tester,
  ) async {
    final h = await pumpDetail(
      tester,
      size: _size,
      receiptsToSave: [
        receipt(_id).copyWith(attachments: [_img1, _img2]),
      ],
      location: Routes.receiptEdit(_id),
      captureSource: _source(),
    );
    expect(find.text('Edit receipt'), findsOneWidget);

    await _addPage(tester);
    var saved = (await h.repository.getReceipt(_id))!;
    expect(
      [for (final a in saved.attachments) a.file],
      ['img_1.jpg', 'img_2.jpg', 'doc_1.pdf'],
    );

    await _removePage(tester, 1, h.store.fileFor(_id, _img1));
    saved = (await h.repository.getReceipt(_id))!;
    expect(
      [for (final a in saved.attachments) a.file],
      ['img_2.jpg', 'doc_1.pdf'],
    );

    // Saving the form keeps the new page list.
    await tester.enterText(
      find.byKey(const Key('receipt-description')),
      'Changed',
    );
    await _save(tester);
    saved = (await h.repository.getReceipt(_id))!;
    expect(saved.description, 'Changed');
    expect(
      [for (final a in saved.attachments) a.file],
      ['img_2.jpg', 'doc_1.pdf'],
    );
  });

  testWidgets('a new receipt saves the pages added and kept in the form', (
    tester,
  ) async {
    final h = await pumpDetail(
      tester,
      size: _size,
      location: Routes.receipts,
      captureSource: _source(),
    );
    for (final a in const [_img1, _img2]) {
      DetailHarness.writeAttachmentFile(h.store, _draftId, a);
    }
    h.router.go(
      Routes.newReceipt,
      extra: const NewReceiptDraft(
        receiptId: _draftId,
        attachments: [_img1, _img2],
      ),
    );
    await tester.pumpAndSettle();

    await _addPage(tester);
    final pdf = File(p.join(h.store.receiptDir(_draftId).path, 'doc_1.pdf'));
    expect(pdf.existsSync(), isTrue);
    // Nothing is saved until the form is.
    expect(await h.repository.getReceipt(_draftId), isNull);

    await _removePage(tester, 2, h.store.fileFor(_draftId, _img2));

    await tester.enterText(find.byKey(const Key('receipt-provider')), 'CVS');
    await tester.enterText(
      find.byKey(const Key('receipt-description')),
      'Flu shot',
    );
    await tester.enterText(find.byKey(const Key('receipt-amount')), '40');
    await _save(tester);

    final saved = (await h.repository.getReceipt(_draftId))!;
    expect(
      [for (final a in saved.attachments) a.file],
      ['img_1.jpg', 'doc_1.pdf'],
    );
  });

  testWidgets('discarding a manual receipt deletes the pages added to it', (
    tester,
  ) async {
    final h = await pumpDetail(
      tester,
      size: _size,
      location: Routes.newReceipt,
      captureSource: _source(),
    );
    await _addPage(tester);
    final dirs = h.store.baseDir.listSync().whereType<Directory>().toList();
    expect(dirs, hasLength(1));

    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Discard this receipt?'), findsOneWidget);
    await tester.tap(find.text('Discard'));
    await pumpUntil(
      tester,
      () => !dirs.single.existsSync(),
      reason: 'the files to be deleted',
    );
  });
}
