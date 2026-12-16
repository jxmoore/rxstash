import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/routes.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/imported_file.dart';
import 'package:rxstash/features/capture/new_receipt_draft.dart';
import 'package:rxstash/features/inbox/inbox_controller.dart';
import 'package:rxstash/features/inbox/inbox_item.dart';
import 'package:rxstash/features/inbox/inbox_screen.dart';
import 'package:rxstash/features/settings/settings_screen.dart';

import 'inbox_test_utils.dart';

class Harness {
  new(this.fx, this.container, this.router, this.drafts);

  final InboxFixture fx;
  final ProviderContainer container;
  final GoRouter router;
  final List<NewReceiptDraft> drafts;

  InboxController get inbox => container.read(inboxProvider.notifier);
  List<InboxItem> get items => container.read(inboxProvider);
}

Future<Harness> pumpInbox(
  WidgetTester tester, {
  Map<String, List<int>> files = const {},
  String initialLocation = Routes.inbox,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(900, 900);
  addTearDown(tester.view.reset);

  final fx = InboxFixture();
  final container = fx.container();
  final drafts = <NewReceiptDraft>[];
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const Scaffold(body: Text('home page')),
      ),
      GoRoute(
        path: Routes.inbox,
        builder: (context, state) => const InboxScreen(),
      ),
      GoRoute(
        path: Routes.settings,
        builder: (context, state) => const SettingsScreen(),
      ),
      GoRoute(
        path: Routes.settingsImport,
        builder: (context, state) =>
            const Scaffold(body: Text('import settings page')),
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
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
    container.dispose();
    await tester.runAsync(fx.dispose);
  });

  await tester.runAsync(() async {
    for (final entry in files.entries) {
      final file = writeFile(fx.watched, entry.key, entry.value);
      await container
          .read(inboxProvider.notifier)
          .offer(file, ImportSource.watched);
    }
  });

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return Harness(fx, container, router, drafts);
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

void main() {
  testWidgets('shows an empty state with a hint', (tester) async {
    await pumpInbox(tester);
    expect(find.text('Nothing waiting'), findsOneWidget);
    expect(find.textContaining('Share a receipt'), findsOneWidget);
  });

  testWidgets('lists pending files with source and size', (tester) async {
    await pumpInbox(
      tester,
      files: {'scan.pdf': pdfBytes('s'), 'photo.png': pngBytes()},
    );
    expect(find.text('scan.pdf'), findsOneWidget);
    expect(find.text('photo.png'), findsOneWidget);
    expect(find.textContaining('Watched folder ·'), findsNWidgets(2));
    expect(find.byTooltip('Create receipt'), findsNWidgets(2));
    expect(find.byTooltip('Dismiss'), findsNWidgets(2));
  });

  testWidgets('Create receipt opens the form with the file stored', (
    tester,
  ) async {
    final h = await pumpInbox(tester, files: {'scan.pdf': pdfBytes('s')});
    final sha = h.items.single.sha256;

    await tester.tap(find.byTooltip('Create receipt'));
    await pumpUntil(tester, () => h.drafts.isNotEmpty, reason: 'draft');

    expect(find.text('new receipt form'), findsOneWidget);
    final draft = h.drafts.single;
    expect(draft.attachments.single.mime, 'application/pdf');
    expect(h.items, isEmpty);
    final record = await tester.runAsync(
      () => h.container.read(importRegistryProvider).get(sha),
    );
    expect(record!.receiptId, draft.receiptId);
  });

  testWidgets('selected files combine into one receipt', (tester) async {
    final h = await pumpInbox(
      tester,
      files: {
        'a.pdf': pdfBytes('a'),
        'b.pdf': pdfBytes('b'),
        'c.pdf': pdfBytes('c'),
      },
    );

    await tester.tap(find.text('c.pdf'));
    await tester.pump();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('Create receipt'), findsOneWidget);
    await tester.tap(find.text('a.pdf'));
    await tester.pump();
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.text('Combine 2 files into one receipt'));
    await pumpUntil(tester, () => h.drafts.isNotEmpty, reason: 'draft');

    expect(h.drafts.single.attachments, hasLength(2));
    expect(h.items.map((i) => i.name), ['b.pdf']);
  });

  testWidgets('an unreadable file shows a message and stays', (tester) async {
    final h = await pumpInbox(
      tester,
      files: {'photo.heic': utf8.encode('not an image')},
    );

    await tester.tap(find.byTooltip('Create receipt'));
    await pumpUntil(
      tester,
      () => find.textContaining('could not be read').evaluate().isNotEmpty,
      reason: 'error message',
    );
    expect(h.drafts, isEmpty);
    expect(h.items, hasLength(1));
  });

  testWidgets('Dismiss can be undone', (tester) async {
    final h = await pumpInbox(tester, files: {'junk.pdf': pdfBytes('j')});
    final sha = h.items.single.sha256;

    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.text('Dismissed "junk.pdf"'), findsOneWidget);
    expect(find.text('junk.pdf'), findsNothing);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(find.text('junk.pdf'), findsOneWidget);
    expect(
      await tester.runAsync(
        () => h.container.read(importRegistryProvider).isKnown(sha),
      ),
      isFalse,
    );
  });

  testWidgets('Dismiss is saved when the snack bar closes', (tester) async {
    final h = await pumpInbox(tester, files: {'junk.pdf': pdfBytes('j')});
    final item = h.items.single;

    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    // Let the snack bar time out.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();

    bool? dismissed;
    for (var i = 0; i < 50 && dismissed != true; i++) {
      final record = await tester.runAsync(
        () => h.container.read(importRegistryProvider).get(item.sha256),
      );
      dismissed = record?.dismissed;
      await tester.pump();
    }
    expect(dismissed, isTrue);
    // The watched-folder file is kept.
    expect(File(item.path).existsSync(), isTrue);
    expect(find.text('Nothing waiting'), findsOneWidget);
  });

  testWidgets('Ctrl+A selects all, Delete dismisses the selection', (
    tester,
  ) async {
    final h = await pumpInbox(
      tester,
      files: {'a.pdf': pdfBytes('a'), 'b.pdf': pdfBytes('b')},
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(find.text('2 selected'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Inbox'), findsOneWidget);

    await tester.tap(find.text('a.pdf'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(find.text('Dismissed "a.pdf"'), findsOneWidget);
    expect(h.items.map((i) => i.name), ['b.pdf']);
  });

  testWidgets('Settings shows the pending count on the Inbox entry', (
    tester,
  ) async {
    await pumpInbox(
      tester,
      files: {'a.pdf': pdfBytes('a'), 'b.pdf': pdfBytes('b')},
      initialLocation: Routes.settings,
    );
    expect(find.text('2 files waiting'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(Badge), matching: find.text('2')),
      findsOneWidget,
    );
  });
}
