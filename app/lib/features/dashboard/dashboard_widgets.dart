import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/category_icons.dart';
import 'package:rxstash/app/routes.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/features/dashboard/dashboard_stats.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';
import 'package:rxstash/features/receipts/list/receipt_list_tile.dart';

/// Opens the Receipts tab showing exactly these filters (search cleared).
void openFilteredReceipts(
  BuildContext context,
  WidgetRef ref, {
  Set<int> years = const {},
  Set<ReimbursementStatus> statuses = const {},
  Set<String> categories = const {},
}) {
  ref
      .read(receiptFilterProvider.notifier)
      .showOnly(years: years, statuses: statuses, categories: categories);
  context.go(Routes.receipts);
}

/// The four headline figures, [columns] per row. Each opens the Receipts
/// list with the matching filter.
class DashboardTiles extends ConsumerWidget {
  const new({required this.stats, this.columns = 2, super.key});

  final DashboardStats stats;
  final int columns;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final year = stats.year;
    final unreimbursed =
        stats.outstandingCounts[ReimbursementStatus.unreimbursed] ?? 0;
    final submitted =
        stats.outstandingCounts[ReimbursementStatus.submitted] ?? 0;
    final tiles = [
      StatTile(
        key: const ValueKey('tile-outstanding'),
        icon: Icons.savings_outlined,
        label: 'Outstanding',
        value: formatCents(stats.outstandingCents),
        caption: '$unreimbursed unreimbursed · $submitted submitted',
        emphasized: true,
        onTap: () => openFilteredReceipts(
          context,
          ref,
          statuses: {
            ReimbursementStatus.unreimbursed,
            ReimbursementStatus.submitted,
          },
        ),
      ),
      StatTile(
        key: const ValueKey('tile-reimbursed'),
        icon: Icons.task_alt,
        label: 'Reimbursed in $year',
        value: formatCents(stats.reimbursedCents),
        caption: _receipts(
          stats.statusCounts[ReimbursementStatus.reimbursed] ?? 0,
        ),
        onTap: () => openFilteredReceipts(
          context,
          ref,
          years: {year},
          statuses: {ReimbursementStatus.reimbursed},
        ),
      ),
      StatTile(
        key: const ValueKey('tile-spent'),
        icon: Icons.payments_outlined,
        label: 'Spent in $year',
        value: formatCents(stats.spentCents),
        caption: 'All statuses',
        onTap: () => openFilteredReceipts(context, ref, years: {year}),
      ),
      StatTile(
        key: const ValueKey('tile-count'),
        icon: Icons.receipt_long_outlined,
        label: 'Receipts in $year',
        value: '${stats.yearCount}',
        caption: '${stats.totalReceipts} in all',
        onTap: () => openFilteredReceipts(context, ref, years: {year}),
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 12.0;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final t in tiles) SizedBox(width: width, child: t)],
        );
      },
    );
  }
}

String _receipts(int n) => n == 1 ? '1 receipt' : '$n receipts';

/// One headline figure.
class StatTile extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
    this.caption,
    this.emphasized = false,
    super.key,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? caption;
  final bool emphasized;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = emphasized
        ? scheme.onPrimaryContainer
        : scheme.onSurface;
    return Card.filled(
      margin: EdgeInsets.zero,
      color: emphasized
          ? scheme.primaryContainer
          : scheme.surfaceContainerHighest,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Row(
                spacing: 8,
                children: [
                  Icon(icon, size: 20, color: foreground),
                  Expanded(
                    child: Text(
                      label,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: foreground,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: theme.textTheme.headlineSmall!.tabular.copyWith(
                    color: foreground,
                    fontWeight: emphasized ? FontWeight.w700 : null,
                  ),
                ),
              ),
              if (caption != null)
                Text(
                  caption!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: foreground.withValues(alpha: 0.8),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Receipts in the selected year by status, as chips that filter the list.
class StatusCountsRow extends ConsumerWidget {
  const new({required this.stats, super.key});

  final DashboardStats stats;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final status in ReimbursementStatus.values)
          ActionChip(
            key: ValueKey('status-${status.name}'),
            avatar: StatusDot(status: status),
            label: Text('${status.label} ${stats.statusCounts[status] ?? 0}'),
            tooltip: '${status.label} receipts in ${stats.year}',
            onPressed: () => openFilteredReceipts(
              context,
              ref,
              years: {stats.year},
              statuses: {status},
            ),
          ),
      ],
    );
  }
}

/// A small dot in the [StatusChip] color of [status].
class StatusDot extends StatelessWidget {
  const new({required this.status, super.key});

  final ReimbursementStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = switch (status) {
      ReimbursementStatus.unreimbursed => scheme.tertiary,
      ReimbursementStatus.submitted => scheme.secondary,
      ReimbursementStatus.reimbursed => scheme.primary,
      ReimbursementStatus.paidWithHsa => scheme.outline,
    };
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// A titled card section.
class DashboardCard extends StatelessWidget {
  const new({required this.title, required this.child, this.action, super.key});

  final String title;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 40,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  ?action,
                ],
              ),
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}

/// Bar chart of spending per month in the selected year.
class MonthlySpendingCard extends StatelessWidget {
  const new({required this.stats, super.key});

  static const double chartHeight = 160;

  final DashboardStats stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final months = stats.monthlyCents;
    final max = months.fold(0, math.max);
    final names = DateFormat.MMM();
    final narrow = DateFormat('MMMMM'); // J, F, M...

    return DashboardCard(
      title: 'Spending by month, ${stats.year}',
      child: max == 0
          ? SizedBox(
              height: chartHeight,
              child: Center(
                child: Text(
                  'No spending in ${stats.year}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          : SizedBox(
              height: chartHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  for (var m = 0; m < 12; m++)
                    Expanded(
                      child: Tooltip(
                        key: ValueKey('month-${m + 1}'),
                        message:
                            '${names.format(DateTime(stats.year, m + 1))}: '
                            '${formatCents(months[m])}',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: Align(
                                alignment: Alignment.bottomCenter,
                                child: FractionallySizedBox(
                                  heightFactor: months[m] / max,
                                  widthFactor: 1,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: months[m] == max
                                          ? scheme.primary
                                          : scheme.primary.withValues(
                                              alpha: 0.55,
                                            ),
                                      borderRadius: const BorderRadius.vertical(
                                        top: Radius.circular(4),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              narrow.format(DateTime(stats.year, m + 1)),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

/// Spending per category in the selected year, as bars with percentages.
class CategoryBreakdownCard extends ConsumerWidget {
  const new({required this.stats, super.key});

  final DashboardStats stats;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final lookup = ref.watch(categoryLookupProvider);

    return DashboardCard(
      title: 'By category',
      child: stats.byCategory.isEmpty
          ? Text(
              'No receipts in ${stats.year}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            )
          : Column(
              children: [
                for (final spend in stats.byCategory)
                  InkWell(
                    key: ValueKey('category-${spend.category}'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => openFilteredReceipts(
                      context,
                      ref,
                      years: {stats.year},
                      categories: {spend.category},
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 8,
                      ),
                      child: Column(
                        spacing: 6,
                        children: [
                          Row(
                            spacing: 8,
                            children: [
                              Icon(
                                categoryDefIcon(lookup.byId(spend.category)),
                                size: 20,
                                color: scheme.onSurfaceVariant,
                              ),
                              Expanded(
                                child: Text(
                                  lookup.labelOf(spend.category),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              MoneyText(
                                spend.cents,
                                style: theme.textTheme.bodyMedium,
                              ),
                              SizedBox(
                                width: 44,
                                child: Text(
                                  _percent(stats.shareOf(spend.cents)),
                                  textAlign: TextAlign.end,
                                  style: theme.textTheme.bodySmall!.tabular
                                      .copyWith(color: scheme.onSurfaceVariant),
                                ),
                              ),
                            ],
                          ),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: stats.shareOf(spend.cents),
                              minHeight: 8,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

/// [share] (0 to 1) as a whole percentage, or `<1%` for tiny shares.
String _percent(double share) {
  if (share > 0 && share < 0.005) return '<1%';
  return '${(share * 100).round()}%';
}

/// The most recently added receipts, with a link to the full list.
class RecentReceiptsCard extends ConsumerWidget {
  const new({required this.stats, super.key});

  final DashboardStats stats;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DashboardCard(
      title: 'Recent receipts',
      action: TextButton(
        key: const ValueKey('recent-see-all'),
        onPressed: () => openFilteredReceipts(context, ref),
        child: const Text('See all'),
      ),
      child: Column(
        children: [
          for (final r in stats.recent)
            ReceiptListTile(
              key: ValueKey('recent-${r.id}'),
              receipt: r,
              onTap: () => context.go(Routes.receiptDetail(r.id)),
            ),
        ],
      ),
    );
  }
}
