import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/app.dart';
import 'package:rxstash/app/router.dart';

const phoneSize = Size(400, 800);
const desktopSize = Size(1400, 900);
const mediumDesktopSize = Size(1000, 800);

/// Pumps [RxStashApp] at a logical [size] and returns its router.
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

  await tester.pumpWidget(
    ProviderScope(
      overrides: [routerProvider.overrideWithValue(router)],
      child: const RxStashApp(),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

/// Path of the top-most route, including pushed ones.
String currentPath(GoRouter router) => router.state.uri.path;
