import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/app.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/data/receipt_filter.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';

import '../../app/helpers.dart';
import '../../data/fixtures.dart';

late LocalReceiptRepository repo;

Future<GoRouter> pumpTags(WidgetTester tester, {Size size = phoneSize}) async {
  final db = memoryDatabase();
  repo = LocalReceiptRepository(db);
  await tester.runAsync(() async {
    await repo.save(receipt('a', tags: const ['kids', 'dental']));
    await repo.save(receipt('b', tags: const ['kids']));
    await repo.save(receipt('c', tags: const ['kid', 'vision']));
  });
  return await pumpApp(
    tester,
    size: size,
    initialLocation: Routes.settingsTags,
    db: db,
  );
}

Finder tagRow(String tag) => find.byKey(ValueKey('tag-$tag'));

/// Tags on each receipt, by id.
Future<Map<String, List<String>>> tagsById(WidgetTester tester) async {
  final result = <String, List<String>>{};
  await tester.runAsync(() async {
    for (final id in ['a', 'b', 'c']) {
      result[id] = (await repo.getReceipt(id))!.tags;
    }
  });
  return result;
}

Future<void> openMenu(WidgetTester tester, String tag, String item) async {
  await tester.tap(find.byKey(ValueKey('tag-menu-$tag')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

/// Lets drift finish a write started by the UI, then rebuilds.
Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('lists tags with counts and filters by search', (tester) async {
    await pumpTags(tester);

    for (final tag in ['dental', 'kid', 'kids', 'vision']) {
      expect(tagRow(tag), findsOneWidget);
    }
    expect(
      find.descendant(of: tagRow('kids'), matching: find.text('2 receipts')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: tagRow('vision'), matching: find.text('1 receipt')),
      findsOneWidget,
    );

    await tester.enterText(find.byKey(const ValueKey('tag-search')), 'KID');
    await tester.pumpAndSettle();
    expect(tagRow('kid'), findsOneWidget);
    expect(tagRow('kids'), findsOneWidget);
    expect(tagRow('dental'), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('tag-search')), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('No matching tags'), findsOneWidget);
  });

  testWidgets('empty state without tags', (tester) async {
    await pumpApp(
      tester,
      size: phoneSize,
      initialLocation: Routes.settingsTags,
    );
    expect(find.text('No tags yet'), findsOneWidget);
  });

  testWidgets('rename updates every receipt that uses the tag', (tester) async {
    await pumpTags(tester);

    await openMenu(tester, 'kids', 'Rename');
    await tester.enterText(
      find.byKey(const ValueKey('rename-tag-field')),
      '  #Children ',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await settle(tester);

    expect(tagRow('children'), findsOneWidget);
    expect(tagRow('kids'), findsNothing);
    expect(find.textContaining('Renamed “kids” to “children”'), findsOneWidget);
    final tags = await tagsById(tester);
    expect(tags['a'], ['children', 'dental']);
    expect(tags['b'], ['children']);
    expect(tags['c'], ['kid', 'vision']);
  });

  testWidgets('renaming to an existing tag confirms the merge', (tester) async {
    await pumpTags(tester);

    await openMenu(tester, 'kid', 'Rename');
    await tester.enterText(
      find.byKey(const ValueKey('rename-tag-field')),
      'kids',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await tester.pumpAndSettle();

    expect(find.text('Merge into “kids”?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Merge'));
    await settle(tester);

    expect(tagRow('kid'), findsNothing);
    expect(
      find.descendant(of: tagRow('kids'), matching: find.text('3 receipts')),
      findsOneWidget,
    );
    expect((await tagsById(tester))['c'], ['kids', 'vision']);
  });

  testWidgets('delete states the count and can be cancelled', (tester) async {
    await pumpTags(tester);

    await openMenu(tester, 'kids', 'Delete');
    expect(find.text('Delete “kids”?'), findsOneWidget);
    expect(find.textContaining('removed from 2 receipts'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tagRow('kids'), findsOneWidget);

    await openMenu(tester, 'kids', 'Delete');
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settle(tester);

    expect(tagRow('kids'), findsNothing);
    final tags = await tagsById(tester);
    expect(tags['a'], ['dental']);
    expect(tags['b'], isEmpty);
  });

  testWidgets('multi-select and merge into a chosen target', (tester) async {
    await pumpTags(tester);

    await tester.longPress(tagRow('kid'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(tagRow('kids'));
    await tester.tap(tagRow('dental'));
    await tester.pumpAndSettle();
    expect(find.text('3 selected'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('tags-merge')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('merge-target-kid')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('merge-confirm')));
    await settle(tester);

    expect(tagRow('kids'), findsNothing);
    expect(tagRow('dental'), findsNothing);
    expect(
      find.descendant(of: tagRow('kid'), matching: find.text('3 receipts')),
      findsOneWidget,
    );
    final tags = await tagsById(tester);
    expect(tags['a'], ['kid']);
    expect(tags['b'], ['kid']);
    expect(tags['c'], ['kid', 'vision']);
    // Selection mode ends after the merge.
    expect(find.textContaining('selected'), findsNothing);
  });

  testWidgets('Ctrl+A selects all and Escape cancels on desktop', (
    tester,
  ) async {
    await pumpTags(tester, size: desktopSize);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('4 selected'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Tags'), findsWidgets);
    expect(find.textContaining('selected'), findsNothing);
  });

  testWidgets('right-click opens the tag menu', (tester) async {
    await pumpTags(tester, size: desktopSize);

    await tester.tap(tagRow('vision'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
  });

  testWidgets('tapping a tag opens the receipts filtered by it', (
    tester,
  ) async {
    final router = await pumpTags(tester);

    await tester.tap(tagRow('kids'));
    await tester.pumpAndSettle();

    expect(currentPath(router), Routes.receipts);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(RxStashApp)),
    );
    expect(
      container.read(receiptFilterProvider),
      const ReceiptFilter(tags: {'kids'}),
    );
    expect(find.byKey(const ValueKey('receipt-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('receipt-b')), findsOneWidget);
    expect(find.byKey(const ValueKey('receipt-c')), findsNothing);
  });
}
