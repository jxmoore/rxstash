import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/data/category_repository.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/category.dart';

import '../../app/helpers.dart';
import '../../data/fixtures.dart';

late LocalCategoryRepository categories;

Future<void> pumpCategories(
  WidgetTester tester, {
  Size size = phoneSize,
}) async {
  final db = memoryDatabase();
  categories = LocalCategoryRepository(db);
  final receipts = LocalReceiptRepository(db);
  await tester.runAsync(() async {
    await categories.add('Chiropractic', iconName: 'accessible');
    await categories.add('Acupuncture');
    await receipts.save(receipt('a'));
    await receipts.save(receipt('b'));
    await receipts.save(receipt('c', category: 'chiropractic'));
  });
  await pumpApp(
    tester,
    size: size,
    initialLocation: Routes.settingsCategories,
    db: db,
  );
}

Finder row(String id) => find.byKey(ValueKey('category-$id'));

Future<List<CategoryDef>> stored(WidgetTester tester) async =>
    (await tester.runAsync(categories.getCategories))!;

/// Scrolls the (lazily built) list until [finder] is on screen.
Future<void> reveal(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find
        .descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
}

Future<void> openMenu(WidgetTester tester, String id, String item) async {
  final menu = find.byKey(ValueKey('category-menu-$id'));
  await reveal(tester, menu);
  await tester.tap(menu);
  await tester.pumpAndSettle();
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

/// Lets drift finish a write started by the UI, then rebuilds.
Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pumpAndSettle();
}

/// Top-to-bottom ids of the rows on screen.
List<String> rowOrder(WidgetTester tester, List<String> ids) => [...ids]
  ..sort(
    (a, b) =>
        tester.getTopLeft(row(a)).dy.compareTo(tester.getTopLeft(row(b)).dy),
  );

void main() {
  testWidgets('lists every category in order with usage counts', (
    tester,
  ) async {
    await pumpCategories(tester, size: const Size(400, 1400));

    final ids = [
      for (final c in defaultCategories) c.id,
      'chiropractic',
      'acupuncture',
    ];
    for (final id in ids) {
      expect(row(id), findsOneWidget);
    }
    expect(rowOrder(tester, ids), ids);
    expect(
      find.descendant(
        of: row(CategoryIds.pharmacy),
        matching: find.text('2 receipts · Built in'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row('chiropractic'),
        matching: find.text('1 receipt'),
      ),
      findsOneWidget,
    );
    expect(find.text('Hidden'), findsNothing);
  });

  testWidgets('adds a category with a picked icon', (tester) async {
    await pumpCategories(tester);

    await tester.tap(find.byKey(const ValueKey('add-category')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('category-label-field')),
      'Hearing aids',
    );
    await tester.tap(find.byKey(const ValueKey('icon-hearing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('category-save')));
    await settle(tester);

    expect(find.text('Added “Hearing aids”'), findsOneWidget);
    final added = (await stored(tester)).last;
    expect(added.id, 'hearing_aids');
    expect(added.label, 'Hearing aids');
    expect(added.iconName, 'hearing');
    await reveal(tester, row('hearing_aids'));
    expect(row('hearing_aids'), findsOneWidget);
  });

  testWidgets('the dialog refuses blank and duplicate names', (tester) async {
    await pumpCategories(tester);

    await tester.tap(find.byKey(const ValueKey('add-category')));
    await tester.pumpAndSettle();
    final save = find.byKey(const ValueKey('category-save'));
    expect(tester.widget<FilledButton>(save).onPressed, isNull);

    await tester.enterText(
      find.byKey(const ValueKey('category-label-field')),
      'dental',
    );
    await tester.pumpAndSettle();
    expect(find.text('Another category already has this name'), findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
  });

  testWidgets('renames and changes the icon', (tester) async {
    await pumpCategories(tester);

    await tester.tap(row(CategoryIds.dental));
    await tester.pumpAndSettle();
    expect(find.text('Edit category'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('category-label-field')),
      'Teeth',
    );
    await tester.tap(find.byKey(const ValueKey('icon-healing')));
    await tester.tap(find.byKey(const ValueKey('category-save')));
    await settle(tester);

    final dental = (await stored(tester))
        .firstWhere((c) => c.id == CategoryIds.dental);
    expect(dental.label, 'Teeth');
    expect(dental.iconName, 'healing');
    expect(
      find.descendant(
        of: row(CategoryIds.dental),
        matching: find.text('Teeth'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('hides into a dimmed section and shows again', (tester) async {
    await pumpCategories(tester);

    await openMenu(tester, CategoryIds.vision, 'Hide');
    await settle(tester);

    expect(find.text('Hid “Vision”'), findsOneWidget);
    await reveal(tester, row(CategoryIds.vision));
    expect(find.text('Hidden'), findsOneWidget);
    expect(
      tester.widget<Opacity>(row(CategoryIds.vision)).opacity,
      lessThan(1),
    );
    expect(
      tester.getTopLeft(row(CategoryIds.vision)).dy,
      greaterThan(tester.getTopLeft(find.text('Hidden')).dy),
    );

    await openMenu(tester, CategoryIds.vision, 'Show');
    await settle(tester);
    expect(find.text('Hidden'), findsNothing);
    expect(
      (await stored(tester))
          .firstWhere((c) => c.id == CategoryIds.vision)
          .hidden,
      isFalse,
    );
  });

  testWidgets('built-in categories can only be hidden', (tester) async {
    await pumpCategories(tester);

    await tester.tap(find.byKey(const ValueKey('category-menu-medical')));
    await tester.pumpAndSettle();
    expect(find.text('Hide'), findsOneWidget);
    expect(find.text('Remove'), findsNothing);
  });

  testWidgets('remove deletes an unused custom category', (tester) async {
    await pumpCategories(tester);

    await openMenu(tester, 'acupuncture', 'Remove');
    expect(find.textContaining('will be deleted'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await settle(tester);

    expect(find.text('Deleted “Acupuncture”'), findsOneWidget);
    expect(row('acupuncture'), findsNothing);
    expect((await stored(tester)).any((c) => c.id == 'acupuncture'), isFalse);
  });

  testWidgets('remove hides a used custom category and says so', (
    tester,
  ) async {
    await pumpCategories(tester);

    await openMenu(tester, 'chiropractic', 'Remove');
    expect(find.textContaining('hidden instead'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await settle(tester);

    expect(
      find.text('“Chiropractic” is in use, so it was hidden instead'),
      findsOneWidget,
    );
    final chiro = (await stored(tester))
        .firstWhere((c) => c.id == 'chiropractic');
    expect(chiro.hidden, isTrue);

    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(
      (await stored(tester)).firstWhere((c) => c.id == 'chiropractic').hidden,
      isFalse,
    );
  });

  testWidgets('drag handles reorder on desktop', (tester) async {
    await pumpCategories(tester, size: desktopSize);

    final handle = find.descendant(
      of: row(CategoryIds.medical),
      matching: find.byIcon(Icons.drag_handle),
    );
    final step =
        tester.getTopLeft(row(CategoryIds.dental)).dy -
        tester.getTopLeft(row(CategoryIds.medical)).dy;
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(0, step * 2.2 / 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await settle(tester);

    final order = [for (final c in await stored(tester)) c.id];
    expect(order.take(3), [
      CategoryIds.dental,
      CategoryIds.vision,
      CategoryIds.medical,
    ]);
    expect(order, hasLength(9));
  });

  testWidgets('long-press drag reorders on phones', (tester) async {
    await pumpCategories(tester);

    expect(find.byIcon(Icons.drag_handle), findsNothing);
    final step =
        tester.getTopLeft(row(CategoryIds.dental)).dy -
        tester.getTopLeft(row(CategoryIds.medical)).dy;
    final gesture = await tester.startGesture(
      tester.getCenter(row(CategoryIds.vision)),
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(0, -step * 2.2 / 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await settle(tester);

    final order = [for (final c in await stored(tester)) c.id];
    expect(order.take(3), [
      CategoryIds.vision,
      CategoryIds.medical,
      CategoryIds.dental,
    ]);
  });
}
