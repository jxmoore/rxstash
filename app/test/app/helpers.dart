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
import '../test_temp.dart';

const phoneSize = Size(400, 800);
const desktopSize = Size(1400, 900);
const mediumDesktopSize = Size(1000, 800);

/// Pumps [RxStashApp] at a logical [size] and returns its router.
///
/// Uses an in-memory database (or [db]) and a temp-dir [ImageStore], so
/// screens that read data work without platform plugins.
Future<GoRouter> pumpApp(
  WidgetTester tester, {
  required Size size,
  String initialLocation = Routes.home,
  AppDatabase? db,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);

  final router = createAppRouter(initialLocation: initialLocation);
  addTearDown(router.dispose);

  final database = db ?? memoryDatabase();
  final imageDir = tempDir('rxstash_app_test');

  // Owned by the test, not the widget tree, so its database streams are
  // cancelled after the test (drift schedules a timer when a stream is
  // cancelled, which would trip the pending-timer check).
  final container = ProviderContainer(
    overrides: [
      routerProvider.overrideWithValue(router),
      appDatabaseProvider.overrideWithValue(database),
      imageStoreProvider.overrideWith((ref) async => ImageStore(imageDir)),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    container.dispose();
    await database.close();
    deleteTempDir(imageDir);
  });

  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const RxStashApp()),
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
