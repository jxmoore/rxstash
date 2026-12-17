import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/features/capture/new_receipt_draft.dart';

import '../features/capture/capture_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/export/export_screen.dart';
import '../features/inbox/inbox_screen.dart';
import '../features/receipts/receipt_detail_screen.dart';
import '../features/receipts/receipt_edit_screen.dart';
import '../features/reimburse/batch_detail_screen.dart';
import '../features/reimburse/reimburse_screen.dart';
import '../features/settings/ai_settings_screen.dart';
import '../features/settings/categories_screen.dart';
import '../features/settings/import_settings_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/settings/tags_screen.dart';
import 'adaptive_scaffold.dart';
import 'routes.dart';

export 'routes.dart';

/// The app's single [GoRouter]. Override in tests if needed.
final routerProvider = Provider<GoRouter>((ref) {
  final router = createAppRouter();
  ref.onDispose(router.dispose);
  return router;
});

/// Builds the router. Each tab keeps its own navigation stack
/// (StatefulShellRoute); capture is full screen above the tabs.
GoRouter createAppRouter({String initialLocation = Routes.home}) {
  final rootKey = GlobalKey<NavigatorState>(debugLabel: 'root');

  return GoRouter(
    navigatorKey: rootKey,
    initialLocation: initialLocation,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) => AdaptiveScaffold(
          navigationShell: navigationShell,
          location: state.uri.path,
        ),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.home,
                builder: (context, state) => const DashboardScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            initialLocation: Routes.receipts,
            routes: [
              // Wide windows: list on the left, routed pages on the right.
              // Narrow windows: the list is the base page, detail is pushed.
              ShellRoute(
                builder: (context, state, child) =>
                    ReceiptsLayout(child: child),
                routes: [
                  GoRoute(
                    path: Routes.receipts,
                    builder: (context, state) => const ReceiptsIndexPage(),
                    routes: [
                      GoRoute(
                        path: 'new',
                        builder: (context, state) => ReceiptEditScreen(
                          draft: state.extra is NewReceiptDraft
                              ? state.extra! as NewReceiptDraft
                              : null,
                        ),
                      ),
                      GoRoute(
                        path: ':${Routes.idParam}',
                        builder: (context, state) => ReceiptDetailScreen(
                          receiptId: state.pathParameters[Routes.idParam]!,
                        ),
                        routes: [
                          GoRoute(
                            path: 'edit',
                            builder: (context, state) => ReceiptEditScreen(
                              receiptId: state.pathParameters[Routes.idParam],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.reimburse,
                builder: (context, state) => const ReimburseScreen(),
                routes: [
                  GoRoute(
                    path: ':${Routes.batchIdParam}',
                    builder: (context, state) => BatchDetailScreen(
                      batchId: state.pathParameters[Routes.batchIdParam]!,
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.settings,
                builder: (context, state) => const SettingsScreen(),
                routes: [
                  GoRoute(
                    path: 'tags',
                    builder: (context, state) => const TagsScreen(),
                  ),
                  GoRoute(
                    path: 'categories',
                    builder: (context, state) => const CategoriesScreen(),
                  ),
                  GoRoute(
                    path: 'import',
                    builder: (context, state) => const ImportSettingsScreen(),
                  ),
                  GoRoute(
                    path: 'ai',
                    builder: (context, state) => const AiSettingsScreen(),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: Routes.capture,
        parentNavigatorKey: rootKey,
        builder: (context, state) => const CaptureScreen(),
      ),
      GoRoute(
        path: Routes.export,
        parentNavigatorKey: rootKey,
        builder: (context, state) => ExportScreen(
          selectedIds: state.extra is List<String>
              ? state.extra! as List<String>
              : null,
        ),
      ),
      GoRoute(
        path: Routes.inbox,
        parentNavigatorKey: rootKey,
        builder: (context, state) => const InboxScreen(),
      ),
    ],
  );
}
