import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/app.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/data/local/database.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';

import '../data/fixtures.dart';

const phoneSize = Size(400, 800);
const desktopSize = Size(1400, 900);
const mediumDesktopSize = Size(1000, 800);

/// Pumps [RxStashApp] at a logical [size] and returns its router.
///
/// Uses an in-memory database and a temp-dir image store, so screens that
/// read data finish loading in tests.
Future<GoRouter> pumpApp(
  WidgetTester tester, {
  required Size size,
  String initialLocation = Routes.home,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);

  final router = createAppRouter(initialLocation: initialLocation);
  addTearDown(router.dispose);

  final db = memoryDatabase();
  final temp = Directory.systemTemp.createTempSync('rxstash_app_');
  addTearDown(() async {
    await closeDatabase(tester, db);
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        routerProvider.overrideWithValue(router),
        appDatabaseProvider.overrideWithValue(db),
        imageStoreProvider.overrideWith((ref) async => ImageStore(temp)),
      ],
      child: const RxStashApp(),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

/// Path of the top-most route, including pushed ones.
String currentPath(GoRouter router) => router.state.uri.path;

/// Unmounts the app, lets drift cancel its stream queries (it does so on a
/// timer), then closes [db]. Closing with live queries hangs the test.
Future<void> closeDatabase(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
  await db.close();
}
