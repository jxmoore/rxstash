import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/app/routes.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/capture/capture_screen.dart';
import 'package:rxstash/features/capture/capture_source.dart';
import 'package:rxstash/features/capture/new_receipt_draft.dart';
import 'package:rxstash/features/capture/quality/image_quality.dart';

import 'fake_capture_source.dart';

/// Black text-like bars on white paper.
img.Image receiptLike({int width = 400, int height = 500}) {
  final image = img.Image(width: width, height: height)
    ..clear(img.ColorRgb8(245, 245, 245));
  for (var y = 20; y < height - 20; y += 16) {
    for (var x = 20; x < width - 20; x += 40) {
      img.fillRect(
        image,
        x1: x,
        y1: y,
        x2: x + 26,
        y2: y + 6,
        color: img.ColorRgb8(20, 20, 20),
      );
    }
  }
  return image;
}

final Uint8List sharpPng = img.encodePng(receiptLike());
final Uint8List blurryPng = img.encodePng(
  img.gaussianBlur(receiptLike(), radius: 12),
);
final Uint8List pdfBytes = Uint8List.fromList(
  utf8.encode('%PDF-1.4\n1 0 obj << >> endobj\ntrailer << >>\n%%EOF\n'),
);

/// [ImageStore] that records adds and can hold the second one until
/// [gate] completes.
class GatedImageStore extends ImageStore {
  new(super.baseDir, {this.gate});

  final Completer<void>? gate;
  int calls = 0;

  @override
  Future<Attachment> addAttachment({
    required String receiptId,
    required Uint8List bytes,
    required String originalName,
    AttachmentKind kind = AttachmentKind.receipt,
    bool keepOriginal = false,
  }) async {
    calls++;
    if (calls > 1 && gate != null) await gate!.future;
    return await super.addAttachment(
      receiptId: receiptId,
      bytes: bytes,
      originalName: originalName,
      kind: kind,
      keepOriginal: keepOriginal,
    );
  }
}

class Harness {
  new(this.source, this.store, this.router, this.drafts);

  final FakeCaptureSource source;
  final GatedImageStore store;
  final GoRouter router;
  final List<NewReceiptDraft> drafts;
}

/// Pumps the capture screen pushed on top of a stub home page, with a stub
/// new-receipt route that records the draft.
Future<Harness> pumpCapture(
  WidgetTester tester, {
  required FakeCaptureSource source,
  Completer<void>? gate,
  Future<QualityReport> Function(Uint8List bytes)? analyzeQuality,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(1000, 900);
  addTearDown(tester.view.reset);

  final dir = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('rxstash_capture_test_'),
  ))!;
  addTearDown(() => tester.runAsync(() => dir.delete(recursive: true)));
  final store = GatedImageStore(dir, gate: gate);

  final drafts = <NewReceiptDraft>[];
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) =>
            const Scaffold(body: Center(child: Text('home page'))),
      ),
      GoRoute(
        path: Routes.capture,
        builder: (context, state) =>
            CaptureScreen(analyzeQuality: analyzeQuality),
      ),
      GoRoute(
        path: Routes.newReceipt,
        builder: (context, state) {
          drafts.add(state.extra! as NewReceiptDraft);
          return const Scaffold(body: Text('new receipt form'));
        },
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        captureSourceProvider.overrideWithValue(source),
        imageStoreProvider.overrideWith((ref) async => store),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  unawaited(router.push(Routes.capture));
  await tester.pumpAndSettle();
  return Harness(source, store, router, drafts);
}

/// Lets real async work (isolates, file IO) run until [condition] holds.
Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  String reason = 'condition',
}) async {
  for (var i = 0; i < 500; i++) {
    if (condition()) {
      await tester.pumpAndSettle();
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  fail('Timed out waiting for $reason');
}

bool shows(Finder finder) => finder.evaluate().isNotEmpty;

CapturedFile file(String name, Uint8List bytes) =>
    CapturedFile(name: name, bytes: bytes);

void main() {
  testWidgets('shows the scan action first and the other options', (
    tester,
  ) async {
    await pumpCapture(tester, source: FakeCaptureSource());
    expect(find.widgetWithText(FilledButton, 'Scan receipt'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Choose files'), findsOneWidget);
    expect(find.text('Drop receipt images or PDFs here'), findsNothing);
  });

  testWidgets('desktop source shows the drop zone and Choose files', (
    tester,
  ) async {
    await pumpCapture(tester, source: FakeCaptureSource(supportsDrop: true));
    expect(find.text('Drop receipt images or PDFs here'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Choose files'), findsOneWidget);
  });

  testWidgets('two images are stored under one id and handed to the form', (
    tester,
  ) async {
    final h = await pumpCapture(
      tester,
      source: FakeCaptureSource(
        results: [
          [file('a.png', sharpPng), file('b.png', sharpPng)],
        ],
      ),
    );

    await tester.tap(find.text('Scan receipt'));
    await pumpUntil(tester, () => shows(find.text('2 pages')));
    expect(find.text('Page 1'), findsOneWidget);
    expect(find.text('Page 2'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.text('Continue'));
    await pumpUntil(
      tester,
      () => shows(find.text('new receipt form')),
      reason: 'navigation to the form',
    );

    expect(h.router.state.uri.path, Routes.newReceipt);
    final draft = h.drafts.single;
    expect(draft.attachments.map((a) => a.file), ['img_1.jpg', 'img_2.jpg']);
    expect(draft.attachments.every((a) => a.mime == 'image/jpeg'), isTrue);
    for (final attachment in draft.attachments) {
      expect(h.store.fileFor(draft.receiptId, attachment).existsSync(), isTrue);
    }
  });

  testWidgets('removing a page leaves it out of the draft', (tester) async {
    final h = await pumpCapture(
      tester,
      source: FakeCaptureSource(
        results: [
          [file('a.png', sharpPng), file('b.pdf', pdfBytes)],
        ],
      ),
    );
    await tester.tap(find.text('Scan receipt'));
    await pumpUntil(tester, () => shows(find.text('2 pages')));

    await tester.tap(find.byTooltip('Remove page 1'));
    await tester.pumpAndSettle();
    expect(find.text('1 page'), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await pumpUntil(tester, () => h.drafts.isNotEmpty);
    expect(h.drafts.single.attachments.single.mime, 'application/pdf');
  });

  testWidgets('Add another page appends to the review strip', (tester) async {
    await pumpCapture(
      tester,
      source: FakeCaptureSource(
        supportsDrop: true,
        results: [
          [file('a.png', sharpPng)],
          [file('b.png', sharpPng)],
        ],
      ),
    );
    await tester.tap(find.text('Choose files'));
    await pumpUntil(tester, () => shows(find.text('1 page')));
    await tester.tap(find.text('Add another page'));
    await pumpUntil(tester, () => shows(find.text('2 pages')));
  });

  testWidgets('a blurry image shows the warning and Retake drops it', (
    tester,
  ) async {
    final source = FakeCaptureSource(
      results: [
        [file('blurry.png', blurryPng)],
        [file('sharp.png', sharpPng)],
      ],
    );
    await pumpCapture(tester, source: source);

    await tester.tap(find.text('Scan receipt'));
    await pumpUntil(
      tester,
      () => shows(find.byType(AlertDialog)),
      reason: 'quality warning',
    );
    expect(find.text(QualityIssue.blurry.message), findsOneWidget);

    await tester.tap(find.text('Retake'));
    await pumpUntil(
      tester,
      () => shows(find.text('1 page')),
      reason: 'retaken page',
    );

    // Retake reopened the same picker; only the sharp retake was kept.
    expect(source.picks, [CaptureAction.scan, CaptureAction.scan]);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.bySemanticsLabel(RegExp('sharp.png')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('blurry.png')), findsNothing);
  });

  testWidgets('Keep anyway keeps a blurry image', (tester) async {
    await pumpCapture(
      tester,
      source: FakeCaptureSource(
        results: [
          [file('blurry.png', blurryPng)],
        ],
      ),
    );
    await tester.tap(find.text('Scan receipt'));
    await pumpUntil(tester, () => shows(find.byType(AlertDialog)));
    await tester.tap(find.text('Keep anyway'));
    await pumpUntil(tester, () => shows(find.text('1 page')));
  });

  testWidgets('a PDF skips the quality check', (tester) async {
    var analyzed = 0;
    final h = await pumpCapture(
      tester,
      source: FakeCaptureSource(
        results: [
          [file('statement.pdf', pdfBytes)],
        ],
      ),
      analyzeQuality: (bytes) async {
        analyzed++;
        return const QualityReport(blurScore: 0, brightness: 0, contrast: 0);
      },
    );

    await tester.tap(find.text('Scan receipt'));
    await pumpUntil(tester, () => shows(find.text('1 page')));
    expect(analyzed, 0);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byIcon(Icons.picture_as_pdf_outlined), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await pumpUntil(tester, () => h.drafts.isNotEmpty);
    final attachment = h.drafts.single.attachments.single;
    expect(attachment.file, 'doc_1.pdf');
    expect(
      h.store.fileFor(h.drafts.single.receiptId, attachment).readAsBytesSync(),
      pdfBytes,
    );
  });

  testWidgets('an unsupported file shows an error and is not added', (
    tester,
  ) async {
    await pumpCapture(
      tester,
      source: FakeCaptureSource(
        results: [
          [file('notes.txt', Uint8List.fromList(utf8.encode('hello')))],
        ],
      ),
    );

    await tester.tap(find.text('Scan receipt'));
    await pumpUntil(tester, () => shows(find.byType(SnackBar)));
    expect(
      find.textContaining('"notes.txt" isn\'t a supported file'),
      findsOneWidget,
    );
    expect(find.text('Continue'), findsNothing);
  });

  testWidgets('unsupported files are reported, supported ones kept', (
    tester,
  ) async {
    await pumpCapture(
      tester,
      source: FakeCaptureSource(
        results: [
          [
            file('photo.heic', Uint8List.fromList([0, 0, 0, 24, 102, 116])),
            file('a.png', sharpPng),
          ],
        ],
      ),
    );
    await tester.tap(find.text('Scan receipt'));
    await pumpUntil(tester, () => shows(find.byType(SnackBar)));
    expect(find.textContaining('photo.heic'), findsOneWidget);
    expect(find.text('1 page'), findsOneWidget);
  });

  testWidgets('cancel while storing deletes the stored files', (tester) async {
    final gate = Completer<void>();
    final h = await pumpCapture(
      tester,
      gate: gate,
      source: FakeCaptureSource(
        results: [
          [file('a.png', sharpPng), file('b.png', sharpPng)],
        ],
      ),
    );
    await tester.tap(find.text('Scan receipt'));
    await pumpUntil(tester, () => shows(find.text('2 pages')));

    await tester.tap(find.text('Continue'));
    // The first page is stored; the second is held by the gate.
    await pumpUntil(
      tester,
      () => h.store.calls == 2,
      reason: 'second add to start',
    );
    final receiptDir = h.store.baseDir.listSync().whereType<Directory>().single;
    expect(File(p.join(receiptDir.path, 'img_1.jpg')).existsSync(), isTrue);
    expect(find.textContaining('Saving page'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    gate.complete();
    await pumpUntil(
      tester,
      () => !receiptDir.existsSync(),
      reason: 'receipt folder to be deleted',
    );

    expect(find.text('home page'), findsOneWidget);
    expect(h.drafts, isEmpty);
  });

  testWidgets('cancel before continuing stores nothing', (tester) async {
    final h = await pumpCapture(
      tester,
      source: FakeCaptureSource(
        results: [
          [file('a.png', sharpPng)],
        ],
      ),
    );
    await tester.tap(find.text('Scan receipt'));
    await pumpUntil(tester, () => shows(find.text('1 page')));

    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('home page'), findsOneWidget);
    expect(h.store.calls, 0);
    expect(h.store.baseDir.listSync(), isEmpty);
  });

  test('unsupportedMessage names the files', () {
    expect(unsupportedMessage(['a.txt']), contains('"a.txt" isn\'t'));
    expect(unsupportedMessage(['a.txt', 'b.doc']), contains('2 files'));
  });
}
