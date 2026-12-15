import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/receipts/receipts_screen.dart';
import 'breakpoints.dart';
import 'placeholder_body.dart';
import 'routes.dart';

/// Main shell: bottom navigation bar on narrow windows, navigation rail on
/// wide ones, plus the Capture action.
class AdaptiveScaffold extends StatelessWidget {
  const new({required this.navigationShell, required this.location, super.key});

  final StatefulNavigationShell navigationShell;

  /// Current location path, used to decide where Capture shows.
  final String location;

  static const List<({IconData icon, IconData selected, String label})>
  _destinations = [
    (icon: Icons.home_outlined, selected: Icons.home, label: 'Home'),
    (
      icon: Icons.receipt_long_outlined,
      selected: Icons.receipt_long,
      label: 'Receipts',
    ),
    (
      icon: Icons.payments_outlined,
      selected: Icons.payments,
      label: 'Reimburse',
    ),
    (
      icon: Icons.settings_outlined,
      selected: Icons.settings,
      label: 'Settings',
    ),
  ];

  void _onSelect(int index) {
    // Tapping the current tab again returns to its root.
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  void _capture(BuildContext context) {
    // Ignored if the result is never awaited.
    // ignore: discarded_futures
    context.push<void>(Routes.capture);
  }

  @override
  Widget build(BuildContext context) {
    if (Breakpoints.isWide(context)) return _buildWide(context);
    return _buildNarrow(context);
  }

  Widget _buildNarrow(BuildContext context) {
    final showFab = location == Routes.home || location == Routes.receipts;
    return Scaffold(
      body: navigationShell,
      floatingActionButton: showFab
          ? FloatingActionButton.extended(
              onPressed: () => _capture(context),
              icon: const Icon(Icons.photo_camera),
              label: const Text('Capture'),
              tooltip: 'Capture a receipt',
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: navigationShell.currentIndex,
        onDestinationSelected: _onSelect,
        destinations: [
          for (final d in _destinations)
            NavigationDestination(
              icon: Icon(d.icon),
              selectedIcon: Icon(d.selected),
              label: d.label,
            ),
        ],
      ),
    );
  }

  Widget _buildWide(BuildContext context) {
    final extended = Breakpoints.isExpanded(context);
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            extended: extended,
            selectedIndex: navigationShell.currentIndex,
            onDestinationSelected: _onSelect,
            labelType: extended
                ? NavigationRailLabelType.none
                : NavigationRailLabelType.all,
            leading: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: extended
                  ? FloatingActionButton.extended(
                      elevation: 0,
                      onPressed: () => _capture(context),
                      icon: const Icon(Icons.photo_camera),
                      label: const Text('Capture'),
                      tooltip: 'Capture a receipt',
                    )
                  : FloatingActionButton(
                      elevation: 0,
                      onPressed: () => _capture(context),
                      tooltip: 'Capture a receipt',
                      child: const Icon(Icons.photo_camera),
                    ),
            ),
            destinations: [
              for (final d in _destinations)
                NavigationRailDestination(
                  icon: Icon(d.icon),
                  selectedIcon: Icon(d.selected),
                  label: Text(d.label),
                ),
            ],
          ),
          const VerticalDivider(width: 1, thickness: 1),
          Expanded(child: navigationShell),
        ],
      ),
    );
  }
}

/// Layout of the Receipts tab. On wide windows the list stays on the left
/// and [child] (the routed detail/edit pages) fills the right pane. On
/// narrow windows [child] is the whole tab, so detail pages are pushed.
class ReceiptsLayout extends StatelessWidget {
  const new({required this.child, super.key});

  /// Width of the list pane on wide windows.
  static const double listPaneWidth = 400;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!Breakpoints.isWide(context)) return child;
    return Row(
      children: [
        const SizedBox(width: listPaneWidth, child: ReceiptsScreen()),
        const VerticalDivider(width: 1, thickness: 1),
        Expanded(child: child),
      ],
    );
  }
}

/// Base page of the Receipts tab: the list on narrow windows, an empty
/// detail pane on wide ones (where the list is drawn by [ReceiptsLayout]).
class ReceiptsIndexPage extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Breakpoints.isWide(context)) return const ReceiptsScreen();
    return const Scaffold(
      body: PlaceholderBody(
        title: 'No receipt selected',
        comingIn: 'Pick a receipt from the list to see it here.',
      ),
    );
  }
}
