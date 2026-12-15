import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';

/// One step of the [StatusTimeline].
typedef TimelineStep = ({String title, String? detail, bool done});

/// The steps shown for [receipt]: created, then submitted and reimbursed
/// (or "paid with HSA"), with dates where they are known.
List<TimelineStep> timelineSteps(Receipt receipt) {
  final dateFormat = DateFormat.yMMMd();
  final created = (
    title: 'Added',
    detail: dateFormat.format(receipt.createdAt.toLocal()),
    done: true,
  );
  final status = receipt.status;
  if (status == ReimbursementStatus.paidWithHsa) {
    return [
      created,
      (title: 'Paid with HSA card', detail: 'Nothing to claim', done: true),
    ];
  }
  final reimbursedDate = receipt.reimbursedDate;
  final reimbursedAmount = receipt.reimbursedAmountCents;
  final reimbursedDetail = [
    if (reimbursedDate != null) dateFormat.format(reimbursedDate),
    if (reimbursedAmount != null)
      formatCents(reimbursedAmount, currency: receipt.currency),
  ].join(' · ');
  return [
    created,
    (
      title: 'Submitted',
      detail: null,
      done:
          status == ReimbursementStatus.submitted ||
          status == ReimbursementStatus.reimbursed,
    ),
    (
      title: 'Reimbursed',
      detail: reimbursedDetail.isEmpty ? null : reimbursedDetail,
      done: status == ReimbursementStatus.reimbursed,
    ),
  ];
}

/// A simple vertical timeline of a receipt's reimbursement status.
class StatusTimeline extends StatelessWidget {
  const new({required this.receipt, super.key});

  final Receipt receipt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final steps = timelineSteps(receipt);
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
                        if (steps[i].detail != null)
                          Text(
                            steps[i].detail!,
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
