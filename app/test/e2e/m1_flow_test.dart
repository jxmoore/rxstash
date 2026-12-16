// End-to-end journeys through the M1 app (#20): the real router and
// screens, an in-memory database, a temp-dir image store, and fakes for the
// platform pickers and file actions.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/app.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/capture/capture_source.dart';
import 'package:rxstash/features/capture/quality/image_quality.dart';
import 'package:rxstash/features/receipts/detail/file_actions.dart';
import 'package:rxstash/features/receipts/list/receipt_list_tile.dart';
import 'package:rxstash/features/receipts/list/receipt_search_field.dart';
import 'package:rxstash/features/receipts/receipt_detail_screen.dart';

import '../app/helpers.dart';
import '../data/fixtures.dart';
import '../features/capture/fake_capture_source.dart';
import '../features/receipts/detail/detail_harness.dart' show FakeFileActions;
import '../test_temp.dart';

/// Black text-like bars on white paper.
img.Image _receiptLike() {
  final image = img.Image(width: 400, height: 500)
    ..clear(img.ColorRgb8(245, 245, 245));
  for (var y = 20; y < 480; y += 16) {
    for (var x = 20; x < 380; x += 40) {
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

final Uint8List _sharpJpeg = img.encodeJpg(_receiptLike(), quality: 90);
final Uint8List _blurryJpeg = img.encodeJpg(
  img.gaussianBlur(_receiptLike(), radius: 12),
  quality: 90,
);

/// The running app and the fakes behind it.
class _App {
  new({
    required this.tester,
    required this.db,
    required this.repo,
    required this.store,
    required this.router,
    required this.source,
    required this.fileActions,
  });

  final WidgetTester tester;
  final AppDatabase db;
  final ReceiptRepository repo;
  final ImageStore store;
  final GoRouter router;
  final FakeCaptureSource source;
  final FakeFileActions fileActions;

  bool get wide => tester.view.physicalSize.width >= 840;

  /// Lets real I/O (sqlite, files) finish, then settles the UI.
  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
    }
  }

  Future<Receipt?> load(String id) =>
      tester.runAsync<Receipt?>(() => repo.getReceipt(id));

  /// Taps [finder] after scrolling it into view.
  Future<void> tap(Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await settle();
  }

  /// Shows the Receipts list: the side list on wide windows is always
  /// there; on phones, go back to the list via the Receipts tab.
  Future<void> openList() async {
    if (wide) return;
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Receipts'),
      ),
    );
    await settle();
  }

  /// The detail screen; on wide windows it is the right pane.
  Finder inDetail(Finder finder) =>
      find.descendant(of: find.byType(ReceiptDetailScreen), matching: finder);
}

/// Pumps [RxStashApp] at [size] with [seed] in an in-memory database.
Future<_App> _pumpApp(
  WidgetTester tester, {
  required Size size,
  String initialLocation = Routes.home,
  List<Receipt> seed = const [],
  List<List<CapturedFile>> captures = const [],
  Future<void> Function(ImageStore store, ReceiptRepository repo)? prepare,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);

  final db = memoryDatabase();
  final repo = LocalReceiptRepository(db);
  final temp = tempDir('rxstash_e2e_');
  final store = ImageStore(temp);
  await tester.runAsync(() async {
    for (final r in seed) {
      await repo.save(r);
    }
    await prepare?.call(store, repo);
  });

  final router = createAppRouter(initialLocation: initialLocation);
  // Desktop windows can drop files; the fake then offers "Choose files".
  final source = FakeCaptureSource(
    supportsDrop: size.width >= 840,
    results: captures,
  );
  final fileActions = FakeFileActions();
  final container = ProviderContainer(
    overrides: [
      routerProvider.overrideWithValue(router),
      appDatabaseProvider.overrideWithValue(db),
      imageStoreProvider.overrideWith((ref) async => store),
      captureSourceProvider.overrideWithValue(source),
      fileActionsProvider.overrideWithValue(fileActions),
    ],
  );
  addTearDown(() async {
    // Unmount first so drift stream subscriptions are cancelled.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    container.dispose();
    router.dispose();
    await tester.runAsync(db.close);
    deleteTempDir(temp);
  });

  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const RxStashApp()),
  );
  final app = _App(
    tester: tester,
    db: db,
    repo: repo,
    store: store,
    router: router,
    source: source,
    fileActions: fileActions,
  );
  await app.settle();
  return app;
}

/// Id of the receipt open at the current route.
String _openId(GoRouter router) {
  final segments = router.state.uri.pathSegments;
  return Uri.decodeComponent(segments[1]);
}

Finder _row(String id) => find.byKey(ValueKey('receipt-$id'));

Finder _field(String key) => find.byKey(Key(key));

List<String> _visibleProviders(WidgetTester tester) => [
  for (final t in tester.widgetList<ReceiptListTile>(
    find.byType(ReceiptListTile),
  ))
    t.receipt.provider,
];

/// First day of this month: always pickable in a date picker that ends
/// today and opens on the current month.
DateTime _firstOfThisMonth() {
  final now = DateTime.now();
  return DateTime.utc(now.year, now.month);
}

/// Picks the 1st of the month the open date picker shows.
Future<void> _pickFirstOfMonth(_App app) async {
  // Inside the picker: the form's page strip also shows a "1".
  await app.tester.tap(
    find.descendant(
      of: find.byType(DatePickerDialog),
      matching: find.text('1'),
    ),
  );
  await app.tester.pumpAndSettle();
  await app.tester.tap(find.text('OK'));
  await app.tester.pumpAndSettle();
}

/// Lets real async work (isolates, file I/O) run until [condition] holds.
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

final DateFormat _dateFormat = DateFormat.yMMMd();

/// Two unreimbursed receipts; [_mainId] is served last month so the 1st of
/// this month is a valid reimbursement date.
const _mainId = '01E2E0000000000000000MAIN';
const _otherId = '01E2E000000000000000OTHER';

List<Receipt> _twoReceipts() {
  final now = DateTime.now();
  return [
    receipt(_mainId, serviceDate: DateTime.utc(now.year, now.month - 1)),
    receipt(
      _otherId,
      provider: 'City Eye Care',
      description: 'Glasses',
      category: CategoryIds.vision,
      amountCents: 1000,
      serviceDate: DateTime.utc(now.year, now.month - 1, 2),
    ),
  ];
}

void main() {
  const sizes = {'phone': phoneSize, 'desktop': desktopSize};

  for (final MapEntry(key: name, value: size) in sizes.entries) {
    group('at $name size', () {
      testWidgets('capture → form → detail → list', (tester) async {
        final app = await _pumpApp(
          tester,
          size: size,
          captures: [
            [CapturedFile(name: 'receipt.jpg', bytes: _sharpJpeg)],
          ],
        );
        expect(currentPath(app.router), Routes.home);

        await tester.tap(find.byTooltip('Capture a receipt'));
        await tester.pumpAndSettle();
        expect(currentPath(app.router), Routes.capture);

        await tester.tap(find.text(app.source.options.first.label));
        await pumpUntil(
          tester,
          () => shows(find.text('1 page')),
          reason: 'the captured page',
        );
        expect(find.byType(AlertDialog), findsNothing);

        await tester.tap(find.text('Continue'));
        await pumpUntil(
          tester,
          () => shows(find.text('New receipt')),
          reason: 'the new-receipt form',
        );
        await app.settle();

        // Fill in the form.
        await app.tap(find.bySemanticsLabel(RegExp('^Service date')));
        await _pickFirstOfMonth(app);
        await tester.enterText(_field('receipt-provider'), 'Walgreens');
        await tester.enterText(
          _field('receipt-description'),
          'Amoxicillin 500mg',
        );
        await tester.enterText(_field('receipt-amount'), '23.47');
        await app.tap(_field('receipt-category'));
        await tester.tap(find.text('Pharmacy').last);
        await tester.pumpAndSettle();
        final tagInput = find.descendant(
          of: _field('receipt-tags'),
          matching: find.byType(TextField),
        );
        await tester.ensureVisible(tagInput);
        await tester.enterText(tagInput, 'Rx,');
        await tester.pump();
        expect(find.widgetWithText(InputChip, 'rx'), findsOneWidget);

        await app.tap(_field('receipt-save-action'));

        // Lands on the detail with those values.
        final id = _openId(app.router);
        expect(currentPath(app.router), Routes.receiptDetail(id));
        expect(app.inDetail(find.text('Amoxicillin 500mg')), findsOneWidget);
        expect(app.inDetail(find.text(r'$23.47')), findsOneWidget);
        expect(app.inDetail(find.text('Walgreens')), findsWidgets);
        expect(app.inDetail(find.text('Pharmacy')), findsOneWidget);
        expect(
          app.inDetail(find.text(_dateFormat.format(_firstOfThisMonth()))),
          findsOneWidget,
        );
        expect(app.inDetail(find.widgetWithText(Chip, 'rx')), findsOneWidget);
        expect(app.inDetail(find.text('Status: Unreimbursed')), findsOne);

        final saved = (await app.load(id))!;
        expect(saved.serviceDate, _firstOfThisMonth());
        expect(saved.category, CategoryIds.pharmacy);
        expect(saved.amountCents, 2347);
        expect(saved.tags, ['rx']);
        expect(saved.attachments.single.mime, 'image/jpeg');
        expect(
          app.store.fileFor(id, saved.attachments.single).existsSync(),
          isTrue,
        );

        // The list shows the row and the summary.
        await app.openList();
        expect(
          find.descendant(of: _row(id), matching: find.text(r'$23.47')),
          findsOneWidget,
        );
        expect(find.text(r'1 receipt · $23.47'), findsOneWidget);
        expect(find.text(r'$23.47 outstanding'), findsOneWidget);
      });

      testWidgets('mark reimbursed updates detail and list', (tester) async {
        final app = await _pumpApp(
          tester,
          size: size,
          seed: _twoReceipts(),
          initialLocation: Routes.receiptDetail(_mainId),
        );
        if (app.wide) {
          expect(find.text(r'$33.47 outstanding'), findsOneWidget);
        }

        await app.tap(find.text('Change status'));
        await app.tap(find.byKey(const ValueKey('status-reimbursed')));
        await app.tap(find.byKey(const ValueKey('reimbursed-date')));
        await _pickFirstOfMonth(app);
        await tester.enterText(
          find.byKey(const ValueKey('reimbursed-amount')),
          '20.00',
        );
        await app.tap(find.widgetWithText(FilledButton, 'Save'));

        expect(find.text('Change status'), findsOneWidget); // Sheet closed.
        expect(app.inDetail(find.text('Status: Reimbursed')), findsOne);
        final paid = _firstOfThisMonth();
        expect(
          app.inDetail(find.text('${_dateFormat.format(paid)} · \$20.00')),
          findsOneWidget,
        );

        final saved = (await app.load(_mainId))!;
        expect(saved.status, ReimbursementStatus.reimbursed);
        expect(saved.reimbursedDate, paid);
        expect(saved.reimbursedAmountCents, 2000);

        // Only the other receipt is still outstanding.
        await app.openList();
        expect(find.text(r'2 receipts · $33.47'), findsOneWidget);
        expect(find.text(r'$10.00 outstanding'), findsOneWidget);
        expect(
          find.descendant(of: _row(_mainId), matching: find.text('Reimbursed')),
          findsOneWidget,
        );
      });

      testWidgets('delete removes the receipt from the list', (tester) async {
        final app = await _pumpApp(
          tester,
          size: size,
          seed: _twoReceipts(),
          initialLocation: Routes.receiptDetail(_mainId),
        );
        if (app.wide) expect(_row(_mainId), findsOneWidget);

        await app.tap(find.byTooltip('Delete'));
        expect(find.text('Delete this receipt?'), findsOneWidget);
        await app.tap(find.widgetWithText(FilledButton, 'Delete'));

        expect(currentPath(app.router), Routes.receipts);
        expect(find.byType(ReceiptDetailScreen), findsNothing);
        expect(_row(_mainId), findsNothing);
        expect(_row(_otherId), findsOneWidget);
        expect(find.text(r'1 receipt · $10.00'), findsOneWidget);
        expect((await app.load(_mainId))?.deleted ?? true, isTrue);
      });
    });
  }

  testWidgets('search and filters narrow the list; clear restores it', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      size: phoneSize,
      initialLocation: Routes.receipts,
      seed: [
        receipt('a', serviceDate: DateTime.utc(2026, 3)),
        receipt(
          'b',
          provider: 'Bright Smiles Dental',
          description: 'Cleaning',
          category: CategoryIds.dental,
          amountCents: 2000,
          status: ReimbursementStatus.submitted,
          serviceDate: DateTime.utc(2026, 5),
        ),
        receipt(
          'c',
          provider: 'City Eye Care',
          description: 'Glasses',
          category: CategoryIds.vision,
          amountCents: 3000,
          status: ReimbursementStatus.reimbursed,
          serviceDate: DateTime.utc(2025, 8),
        ),
      ],
    );
    expect(_visibleProviders(tester), hasLength(3));

    // Search narrows.
    await tester.enterText(find.byType(ReceiptSearchField), 'glasses');
    await tester.pump(ReceiptSearchField.debounce);
    await tester.pumpAndSettle();
    expect(_visibleProviders(tester), ['City Eye Care']);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(_visibleProviders(tester), hasLength(3));

    // A status filter narrows.
    Future<void> pickFilter(String chipKey, String label) async {
      final chip = find.byKey(ValueKey(chipKey));
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxMenuButton, label));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }

    await pickFilter('filter-status', 'Submitted');
    expect(_visibleProviders(tester), ['Bright Smiles Dental']);
    await pickFilter('filter-status', 'Unreimbursed');
    expect(_visibleProviders(tester), ['Bright Smiles Dental', 'Walgreens']);

    // A year filter narrows further.
    await pickFilter('filter-year', '2025');
    expect(find.text('No matching receipts'), findsOneWidget);

    // Clear filters restores everything.
    final clear = find.widgetWithText(ActionChip, 'Clear filters');
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(_visibleProviders(tester), hasLength(3));
    expect(find.text(r'3 receipts · $73.47'), findsOneWidget);
  });

  testWidgets('editing the description keeps status and reimbursement', (
    tester,
  ) async {
    final original = receipt(_mainId, status: ReimbursementStatus.reimbursed)
        .copyWith(
          reimbursedDate: DateTime.utc(2026, 11, 20),
          reimbursedAmountCents: 2000,
        );
    final app = await _pumpApp(
      tester,
      size: phoneSize,
      seed: [original],
      initialLocation: Routes.receiptDetail(_mainId),
    );

    await app.tap(find.byTooltip('Edit'));
    expect(find.text('Edit receipt'), findsOneWidget);
    await tester.enterText(_field('receipt-description'), 'Amoxicillin 250mg');
    await app.tap(_field('receipt-save-action'));

    expect(currentPath(app.router), Routes.receiptDetail(_mainId));
    expect(app.inDetail(find.text('Amoxicillin 250mg')), findsOneWidget);
    expect(app.inDetail(find.text('Status: Reimbursed')), findsOne);
    expect(app.inDetail(find.text(r'Nov 20, 2026 · $20.00')), findsOneWidget);

    final saved = (await app.load(_mainId))!;
    expect(
      saved,
      original.copyWith(
        description: 'Amoxicillin 250mg',
        updatedAt: saved.updatedAt,
      ),
    );
  });

  testWidgets('Share and Save a copy get the stored file', (tester) async {
    late Attachment attachment;
    final app = await _pumpApp(
      tester,
      size: phoneSize,
      initialLocation: Routes.receiptDetail(_mainId),
      prepare: (store, repo) async {
        attachment = await store.addAttachment(
          receiptId: _mainId,
          bytes: _sharpJpeg,
          originalName: 'receipt.jpg',
        );
        await repo.save(receipt(_mainId).copyWith(attachments: [attachment]));
      },
    );
    final path = app.store.fileFor(_mainId, attachment).path;
    expect(File(path).existsSync(), isTrue);

    await app.tap(find.widgetWithText(OutlinedButton, 'Share'));
    expect(app.fileActions.shared.single.path, path);
    expect(app.fileActions.shared.single.mime, 'image/jpeg');

    await app.tap(find.widgetWithText(OutlinedButton, 'Save a copy'));
    expect(app.fileActions.saved.single.path, path);
    expect(app.fileActions.saved.single.fileName, endsWith('.jpg'));
    expect(find.text('Copy saved.'), findsOneWidget);
  });

  testWidgets('a blurry capture warns and Retake drops it', (tester) async {
    final app = await _pumpApp(
      tester,
      size: phoneSize,
      captures: [
        [CapturedFile(name: 'blurry.jpg', bytes: _blurryJpeg)],
        [CapturedFile(name: 'sharp.jpg', bytes: _sharpJpeg)],
      ],
    );

    await tester.tap(find.byTooltip('Capture a receipt'));
    await tester.pumpAndSettle();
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
    expect(app.source.picks, [CaptureAction.scan, CaptureAction.scan]);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.bySemanticsLabel(RegExp('sharp.jpg')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('blurry.jpg')), findsNothing);
  });
}
