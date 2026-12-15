import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/app/app.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/capture/new_receipt_draft.dart';
import 'package:rxstash/features/receipts/edit/receipt_form_values.dart';

import '../../../app/helpers.dart';
import '../../../data/fixtures.dart';

const _draftId = '01JF3K0000000000000000DRFT';
const _draftAttachments = [
  Attachment(file: 'img_1.jpg', mime: 'image/jpeg'),
  Attachment(file: 'doc_1.pdf', mime: 'application/pdf'),
];

Finder _field(String key) => find.byKey(Key(key));

/// The app with an in-memory database and a temp-dir image store.
class _Harness {
  new(this.tester);

  final WidgetTester tester;
  late final AppDatabase db = memoryDatabase();
  late final Directory temp = Directory.systemTemp.createTempSync(
    'rxstash_edit_',
  );
  late final ImageStore store = ImageStore(temp);
  late final GoRouter router;
  late final ProviderContainer container;

  ReceiptRepository get repo => container.read(receiptRepositoryProvider);

  Future<void> pump({required Size size}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);

    router = createAppRouter(initialLocation: Routes.receipts);
    container = ProviderContainer(
      overrides: [
        routerProvider.overrideWithValue(router),
        appDatabaseProvider.overrideWithValue(db),
        imageStoreProvider.overrideWith((ref) async => store),
      ],
    );
    addTearDown(() async {
      // Unmount first so drift stream subscriptions are cancelled.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(Duration.zero);
      container.dispose();
      router.dispose();
      await tester.runAsync(db.close);
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const RxStashApp(),
      ),
    );
    await settle();
  }

  /// Lets real I/O (sqlite, files) finish, then settles the UI.
  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
    }
  }

  /// Writes the draft's files the way capture would have.
  NewReceiptDraft writeDraftFiles() {
    final dir = Directory(p.join(temp.path, _draftId))
      ..createSync(recursive: true);
    for (final a in _draftAttachments) {
      File(p.join(dir.path, a.file)).writeAsBytesSync([1, 2, 3]);
    }
    return const NewReceiptDraft(
      receiptId: _draftId,
      attachments: _draftAttachments,
    );
  }

  Directory get draftDir => Directory(p.join(temp.path, _draftId));

  Future<void> open(String location, {Object? extra}) async {
    router.go(location, extra: extra);
    await settle();
  }

  Future<void> save() async {
    await tester.tap(_field('receipt-save-action'));
    await settle();
  }

  Future<Receipt?> load(String id) =>
      tester.runAsync<Receipt?>(() => repo.getReceipt(id));
}

void main() {
  testWidgets('creates a receipt from a draft', (tester) async {
    final h = _Harness(tester);
    await h.pump(size: phoneSize);
    final draft = h.writeDraftFiles();
    await h.open(Routes.newReceipt, extra: draft);

    expect(find.text('New receipt'), findsOneWidget);
    // Both attachments are shown at the top.
    expect(find.byIcon(Icons.picture_as_pdf_outlined), findsOneWidget);
    expect(find.byIcon(Icons.image_outlined), findsOneWidget);

    await tester.enterText(_field('receipt-provider'), 'Walgreens');
    await tester.enterText(_field('receipt-description'), 'Amoxicillin');
    await tester.enterText(_field('receipt-amount'), r'$1,234.50');
    final tagInput = find.descendant(
      of: _field('receipt-tags'),
      matching: find.byType(TextField),
    );
    await tester.enterText(tagInput, 'Kids, Rx,');
    await tester.pump();
    expect(find.widgetWithText(InputChip, 'kids'), findsOneWidget);
    expect(find.widgetWithText(InputChip, 'rx'), findsOneWidget);

    await h.save();

    expect(currentPath(h.router), Routes.receiptDetail(_draftId));
    final saved = (await h.load(_draftId))!;
    expect(saved.provider, 'Walgreens');
    expect(saved.description, 'Amoxicillin');
    expect(saved.amountCents, 123450);
    expect(saved.tags, ['kids', 'rx']);
    expect(saved.attachments, _draftAttachments);
    expect(saved.serviceDate, todayAsServiceDate());
    expect(saved.category, ReceiptCategory.medical);
    expect(saved.createdAt.isUtc, isTrue);
    // The files stay where capture put them.
    expect(h.draftDir.existsSync(), isTrue);
  });

  testWidgets('shows validation errors on their fields', (tester) async {
    final h = _Harness(tester);
    await h.pump(size: phoneSize);
    await h.open(Routes.newReceipt);

    await h.save();

    expect(currentPath(h.router), Routes.newReceipt);
    expect(find.text('Enter where it was.'), findsOneWidget);
    expect(find.text('Enter what it was.'), findsOneWidget);
    expect(find.text('Enter the amount.'), findsOneWidget);

    await tester.enterText(_field('receipt-amount'), '1.234');
    await tester.enterText(_field('receipt-provider'), 'CVS');
    await h.save();
    expect(find.text('Enter an amount like 23.47.'), findsOneWidget);
    expect(find.text('Enter where it was.'), findsNothing);
    expect(find.text('Enter what it was.'), findsOneWidget);
    final all = await tester.runAsync(() => h.db.select(h.db.receipts).get());
    expect(all, isEmpty);
  });

  testWidgets('editing keeps the fields the form does not show', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.pump(size: phoneSize);
    final original = fullReceipt('01EDIT');
    await tester.runAsync(() => h.repo.save(original));

    await h.open(Routes.receiptEdit('01EDIT'));
    expect(find.text('Edit receipt'), findsOneWidget);
    expect(find.text('23.47'), findsOneWidget);
    // Three attachments in the strip.
    expect(find.byType(ClipRRect), findsNWidgets(3));

    await tester.enterText(_field('receipt-description'), 'Amoxicillin 250mg');
    await h.save();

    expect(currentPath(h.router), Routes.receiptDetail('01EDIT'));
    final saved = (await h.load('01EDIT'))!;
    expect(
      saved,
      original.copyWith(
        description: 'Amoxicillin 250mg',
        updatedAt: saved.updatedAt,
      ),
    );
  });

  testWidgets('cancelling a new receipt deletes the draft files', (
    tester,
  ) async {
    final h = _Harness(tester);
    await h.pump(size: phoneSize);
    final draft = h.writeDraftFiles();
    await h.open(Routes.newReceipt, extra: draft);

    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Discard this receipt?'), findsOneWidget);

    // Keep editing: nothing happens.
    await tester.tap(find.text('Keep editing'));
    await h.settle();
    expect(h.draftDir.existsSync(), isTrue);
    expect(currentPath(h.router), Routes.newReceipt);

    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await h.settle();

    expect(h.draftDir.existsSync(), isFalse);
    expect(currentPath(h.router), Routes.receipts);
  });

  testWidgets('system back asks before discarding edits', (tester) async {
    final h = _Harness(tester);
    await h.pump(size: phoneSize);
    await tester.runAsync(() => h.repo.save(fullReceipt('01EDIT')));
    await h.open(Routes.receiptEdit('01EDIT'));

    // No changes: back leaves without asking.
    await tester.binding.handlePopRoute();
    await h.settle();
    expect(currentPath(h.router), Routes.receiptDetail('01EDIT'));

    await h.open(Routes.receiptEdit('01EDIT'));
    await tester.enterText(_field('receipt-provider'), 'CVS');
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Discard'));
    await h.settle();
    expect(currentPath(h.router), Routes.receiptDetail('01EDIT'));
    expect((await h.load('01EDIT'))!.provider, 'Walgreens');
  });

  testWidgets('wide windows pair fields and Ctrl+S saves', (tester) async {
    final h = _Harness(tester);
    await h.pump(size: desktopSize);
    await h.open(Routes.newReceipt);

    final provider = tester.getRect(_field('receipt-provider'));
    final description = tester.getRect(_field('receipt-description'));
    expect(provider.top, description.top);
    expect(description.left, greaterThan(provider.right));

    await tester.enterText(_field('receipt-provider'), 'CVS');
    await tester.enterText(_field('receipt-description'), 'Bandages');
    await tester.enterText(_field('receipt-amount'), '4');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await h.settle();

    final path = currentPath(h.router);
    expect(path, startsWith('${Routes.receipts}/'));
    final id = Uri.decodeComponent(path.split('/').last);
    final saved = (await h.load(id))!;
    expect(saved.amountCents, 400);
    expect(saved.attachments, isEmpty);
  });
}
