import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/breakpoints.dart';
import 'package:rxstash/app/routes.dart';
import 'package:rxstash/features/dashboard/dashboard_providers.dart';
import 'package:rxstash/features/dashboard/dashboard_stats.dart';
import 'package:rxstash/features/dashboard/dashboard_widgets.dart';

/// Home tab (#33): the outstanding "shoebox" balance, this year's totals,
/// spending by month and category, and recent receipts. Every figure
/// follows the live receipt list.
class DashboardScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(dashboardStatsProvider);
    final hasData = stats.value?.isEmpty == false;
    return Scaffold(
      appBar: AppBar(
        title: const Text('RxStash'),
        actions: [
          if (hasData) const DashboardYearPicker(),
          const SizedBox(width: 8),
        ],
      ),
      body: switch (stats) {
        AsyncData(:final value) when value.isEmpty =>
          const DashboardEmptyState(),
        AsyncData(:final value) => DashboardBody(stats: value),
        AsyncError(:final error) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Couldn’t load your receipts: $error'),
          ),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

/// App bar menu that picks the dashboard's tax year.
class DashboardYearPicker extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final year = ref.watch(dashboardYearProvider);
    final years = ref.watch(dashboardYearsProvider);
    return PopupMenuButton<int>(
      key: const ValueKey('dashboard-year'),
      tooltip: 'Tax year',
      initialValue: year,
      onSelected: ref.read(dashboardYearProvider.notifier).select,
      itemBuilder: (context) => [
        for (final y in years)
          CheckedPopupMenuItem(value: y, checked: y == year, child: Text('$y')),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            const Icon(Icons.calendar_today_outlined, size: 18),
            Text('$year', style: Theme.of(context).textTheme.titleMedium),
            const Icon(Icons.arrow_drop_down),
          ],
        ),
      ),
    );
  }
}

/// First-run state: no receipts yet.
class DashboardEmptyState extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              Icon(
                Icons.receipt_long_outlined,
                size: 72,
                color: theme.colorScheme.primary,
              ),
              Text(
                'Welcome to RxStash',
                style: theme.textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              Text(
                'Snap your pharmacy, doctor and dental receipts. RxStash '
                'keeps a running total of what your HSA can still pay '
                'you back.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const ValueKey('dashboard-capture'),
                onPressed: () => context.push<void>(Routes.capture),
                icon: const Icon(Icons.photo_camera),
                label: const Text('Capture your first receipt'),
              ),
              TextButton(
                onPressed: () => context.go(Routes.newReceipt),
                child: const Text('Or enter one by hand'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The dashboard content: one column on phones, two on wide windows.
class DashboardBody extends StatelessWidget {
  const new({required this.stats, super.key});

  final DashboardStats stats;

  @override
  Widget build(BuildContext context) {
    final wide = Breakpoints.isWide(context);
    final tiles = DashboardTiles(stats: stats, columns: wide ? 4 : 2);
    final status = StatusCountsRow(stats: stats);
    final monthly = MonthlySpendingCard(stats: stats);
    final categories = CategoryBreakdownCard(stats: stats);
    final recent = RecentReceiptsCard(stats: stats);

    if (!wide) {
      // A short page: build it all at once (Column) rather than lazily.
      return SingleChildScrollView(
        // Room below for the Capture button.
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            tiles,
            const SizedBox(height: 12),
            status,
            const SizedBox(height: 16),
            monthly,
            const SizedBox(height: 16),
            categories,
            const SizedBox(height: 16),
            recent,
          ],
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          tiles,
          status,
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 16,
                  children: [monthly, categories],
                ),
              ),
              Expanded(child: recent),
            ],
          ),
        ],
      ),
    );
  }
}
