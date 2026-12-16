import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/routes.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';

import 'batch_providers.dart';
import 'batch_widgets.dart';
import 'builder/batch_builder_screen.dart';

/// Reimburse tab: batches of receipts to claim from the HSA (#54, #55).
///
/// A header with the outstanding and in-flight totals, then the batches
/// grouped as drafts, submitted and reimbursed, newest first.
class ReimburseScreen extends ConsumerWidget {
  const new({super.key});

  /// Opens the batch builder and, once a draft is created, its detail.
  static Future<void> newBatch(BuildContext context) async {
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => const BatchBuilderScreen(),
      ),
    );
    if (id != null && context.mounted) {
      context.go(Routes.reimburseBatch(id));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final batches = ref.watch(batchesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Reimburse')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => newBatch(context),
        tooltip: 'Build a batch of receipts to claim',
        icon: const Icon(Icons.add),
        label: const Text('New batch'),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: switch (batches) {
            AsyncValue(:final value?) => _BatchList(batches: value),
            AsyncValue(:final error?) => Center(
              child: Text('Couldn’t load batches: $error'),
            ),
            _ => const Center(child: CircularProgressIndicator()),
          },
        ),
      ),
    );
  }
}

class _BatchList extends StatelessWidget {
  const new({required this.batches});

  final List<ReimbursementBatch> batches;

  @override
  Widget build(BuildContext context) {
    final groups = [
      for (final status in BatchStatus.values)
        (
          status: status,
          batches: [
            for (final b in batches)
              if (b.status == status) b,
          ],
        ),
    ];
    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        const _SummaryHeader(),
        if (batches.isEmpty)
          const EmptyHint(
            icon: Icons.request_quote_outlined,
            title: 'No batches yet',
            hint:
                'Tap “New batch” to group unreimbursed receipts into one '
                'claim and make a PDF packet for your HSA.',
          ),
        for (final group in groups)
          if (group.batches.isNotEmpty) ...[
            _SectionHeader(
              key: ValueKey('section-${group.status.name}'),
              title: _sectionTitle(group.status),
              count: group.batches.length,
            ),
            for (final b in group.batches)
              BatchListTile(
                batch: b,
                onTap: () => context.go(Routes.reimburseBatch(b.id)),
              ),
          ],
      ],
    );
  }

  static String _sectionTitle(BatchStatus status) => switch (status) {
    BatchStatus.draft => 'Drafts',
    BatchStatus.submitted => 'Submitted',
    BatchStatus.reimbursed => 'Reimbursed',
  };
}

class _SectionHeader extends StatelessWidget {
  const new({required this.title, required this.count, super.key});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        '$title ($count)',
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}

class _SummaryHeader extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(reimburseSummaryProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: _SummaryCard(
              key: const ValueKey('summary-outstanding'),
              label: 'Unreimbursed',
              cents: summary.outstandingCents,
              detail: receiptCount(summary.outstandingCount),
              highlight: true,
            ),
          ),
          Expanded(
            child: _SummaryCard(
              key: const ValueKey('summary-in-flight'),
              label: 'In flight',
              cents: summary.inFlightCents,
              detail: summary.inFlightCount == 1
                  ? '1 submitted batch'
                  : '${summary.inFlightCount} submitted batches',
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const new({
    required this.label,
    required this.cents,
    required this.detail,
    this.highlight = false,
    super.key,
  });

  final String label;
  final int cents;
  final String detail;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card.filled(
      color: highlight ? scheme.primaryContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text(label, style: theme.textTheme.labelLarge),
            MoneyText(cents, style: theme.textTheme.headlineSmall),
            Text(detail, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
