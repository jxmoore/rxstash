import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';

final DateFormat _date = DateFormat.yMMMd();

/// Formats a date for batch screens, e.g. `Dec 15, 2026`.
String formatBatchDate(DateTime date) => _date.format(date);

/// Short name of a batch: its reference, or when it was created.
String batchTitle(ReimbursementBatch batch) {
  final reference = batch.reference;
  if (reference != null && reference.isNotEmpty) return 'Claim $reference';
  return 'Batch of ${formatBatchDate(batch.createdAt.toLocal())}';
}

/// `1 receipt` or `3 receipts`.
String receiptCount(int n) => n == 1 ? '1 receipt' : '$n receipts';

/// Small colored label for a [BatchStatus].
class BatchStatusChip extends StatelessWidget {
  const new({required this.status, super.key});

  final BatchStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) = switch (status) {
      BatchStatus.draft => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
      ),
      BatchStatus.submitted => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
      ),
      BatchStatus.reimbursed => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(
          status.label,
          style: Theme.of(context).textTheme.labelSmall!
              .copyWith(color: foreground),
        ),
      ),
    );
  }
}

/// One row of the batch list: total, count, dates, reference and status.
class BatchListTile extends StatelessWidget {
  const new({required this.batch, required this.onTap, super.key});

  final ReimbursementBatch batch;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final details = [
      receiptCount(batch.receiptIds.length),
      'Created ${formatBatchDate(batch.createdAt.toLocal())}',
      if (batch.submittedDate != null)
        'Submitted ${formatBatchDate(batch.submittedDate!)}',
      if (batch.reimbursedDate != null)
        'Reimbursed ${formatBatchDate(batch.reimbursedDate!)}',
      if (batch.reference != null) 'Ref ${batch.reference}',
    ];
    return ListTile(
      key: ValueKey('batch-${batch.id}'),
      onTap: onTap,
      leading: const Icon(Icons.request_quote_outlined),
      title: Text(batchTitle(batch)),
      subtitle: Text(details.join(' · ')),
      trailing: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 4,
        children: [
          MoneyText(batch.totalCents),
          BatchStatusChip(status: batch.status),
        ],
      ),
    );
  }
}

/// Created → submitted → reimbursed, with dates where known.
class BatchTimeline extends StatelessWidget {
  const new({required this.batch, super.key});

  final ReimbursementBatch batch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final submitted = batch.status != BatchStatus.draft;
    final reimbursed = batch.status == BatchStatus.reimbursed;
    final steps = <({String title, String? detail, bool done})>[
      (
        title: 'Created',
        detail: formatBatchDate(batch.createdAt.toLocal()),
        done: true,
      ),
      (
        title: 'Submitted',
        detail: submitted
            ? [
                if (batch.submittedDate != null)
                  formatBatchDate(batch.submittedDate!),
                if (batch.reference != null) 'Ref ${batch.reference}',
              ].join(' · ')
            : null,
        done: submitted,
      ),
      (
        title: 'Reimbursed',
        detail: reimbursed
            ? [
                if (batch.reimbursedDate != null)
                  formatBatchDate(batch.reimbursedDate!),
                if (batch.reimbursedCents != null)
                  formatCents(batch.reimbursedCents!),
              ].join(' · ')
            : null,
        done: reimbursed,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < steps.length; i++)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 24,
                  child: Column(
                    children: [
                      Icon(
                        steps[i].done
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        size: 20,
                        color: steps[i].done ? colors.primary : colors.outline,
                      ),
                      if (i < steps.length - 1)
                        Expanded(
                          child: Container(
                            width: 2,
                            margin: const EdgeInsets.symmetric(vertical: 2),
                            color: steps[i + 1].done
                                ? colors.primary
                                : colors.outlineVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          steps[i].title,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: steps[i].done
                                ? null
                                : colors.onSurfaceVariant,
                          ),
                        ),
                        if (steps[i].detail case final detail?
                            when detail.isNotEmpty)
                          Text(
                            detail,
                            style: theme.textTheme.bodySmall?.tabular,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Centered icon, message and hint for an empty list.
class EmptyHint extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.hint,
    super.key,
  });

  final IconData icon;
  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.outline),
            Text(title, style: theme.textTheme.titleMedium),
            Text(
              hint,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
