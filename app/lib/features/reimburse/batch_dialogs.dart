import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';

import '../receipts/edit/money_input.dart';
import 'batch_widgets.dart';

/// Asks to confirm a destructive action. Returns true if confirmed.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok ?? false;
}

DateTime _dateOnly(DateTime d) => DateTime.utc(d.year, d.month, d.day);

/// A tappable date field that opens a date picker.
class _DateField extends StatelessWidget {
  const new({
    required this.label,
    required this.value,
    required this.first,
    required this.last,
    required this.onChanged,
    super.key,
  });

  final String label;
  final DateTime value;
  final DateTime first;
  final DateTime last;
  final ValueChanged<DateTime> onChanged;

  Future<void> _pick(BuildContext context) async {
    var initial = value;
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: DateTime(first.year, first.month, first.day),
      lastDate: DateTime(last.year, last.month, last.day),
      helpText: label,
    );
    if (picked != null) onChanged(_dateOnly(picked));
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => _pick(context),
      borderRadius: BorderRadius.circular(4),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          suffixIcon: const Icon(Icons.calendar_today),
        ),
        child: Text(formatBatchDate(value)),
      ),
    );
  }
}

/// What the submit dialog returns.
typedef SubmitInput = ({DateTime submittedDate, String? reference});

/// Asks for the submitted date (default [today]) and an optional claim
/// reference. Returns null when cancelled.
Future<SubmitInput?> showSubmitDialog(
  BuildContext context, {
  DateTime? today,
}) => showDialog<SubmitInput>(
  context: context,
  builder: (context) =>
      _SubmitDialog(today: _dateOnly(today ?? DateTime.now())),
);

class _SubmitDialog extends StatefulWidget {
  const new({required this.today});

  final DateTime today;

  @override
  State<_SubmitDialog> createState() => _SubmitDialogState();
}

class _SubmitDialogState extends State<_SubmitDialog> {
  late DateTime _date = widget.today;
  final TextEditingController _reference = TextEditingController();

  @override
  void dispose() {
    _reference.dispose();
    super.dispose();
  }

  void _submit() =>
      Navigator.of(context)
          .pop<SubmitInput>((submittedDate: _date, reference: _reference.text));

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Submit batch'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            const Text(
              'Mark the batch as sent to your HSA. Its receipts become '
              'submitted and the batch is locked.',
            ),
            _DateField(
              key: const ValueKey('submit-date'),
              label: 'Submitted on',
              value: _date,
              first: DateTime.utc(2000),
              last: widget.today,
              onChanged: (d) => setState(() => _date = d),
            ),
            TextField(
              key: const ValueKey('submit-reference'),
              controller: _reference,
              decoration: const InputDecoration(
                labelText: 'Reference or claim number (optional)',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('submit-confirm'),
          onPressed: _submit,
          child: const Text('Submit'),
        ),
      ],
    );
  }
}

/// What the mark-reimbursed dialog returns.
typedef ReimburseInput = ({
  DateTime reimbursedDate,
  int totalCents,
  Map<String, int> receiptAmounts,
});

/// Asks for the reimbursed date (default [today]), the amount paid
/// (default the batch total) and, optionally, per-receipt amounts. Returns
/// null when cancelled.
Future<ReimburseInput?> showReimburseDialog(
  BuildContext context, {
  required ReimbursementBatch batch,
  required List<Receipt> receipts,
  DateTime? today,
}) => showDialog<ReimburseInput>(
  context: context,
  builder: (context) => _ReimburseDialog(
    batch: batch,
    receipts: receipts,
    today: _dateOnly(today ?? DateTime.now()),
  ),
);

class _ReimburseDialog extends StatefulWidget {
  const new({required this.batch, required this.receipts, required this.today});

  final ReimbursementBatch batch;
  final List<Receipt> receipts;
  final DateTime today;

  @override
  State<_ReimburseDialog> createState() => _ReimburseDialogState();
}

class _ReimburseDialogState extends State<_ReimburseDialog> {
  late DateTime _date;
  late final TextEditingController _total = TextEditingController(
    text: formatCentsForInput(widget.batch.totalCents),
  );
  late final Map<String, TextEditingController> _perReceipt = {
    for (final r in widget.receipts)
      r.id: TextEditingController(text: formatCentsForInput(r.amountCents)),
  };
  String? _totalError;
  final Map<String, String> _receiptErrors = {};

  DateTime get _first => widget.batch.submittedDate ?? DateTime.utc(2000);

  @override
  void initState() {
    super.initState();
    _date = widget.today.isBefore(_first) ? _first : widget.today;
  }

  @override
  void dispose() {
    _total.dispose();
    for (final c in _perReceipt.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final total = parseDollarsToCents(_total.text);
    final amounts = <String, int>{};
    final errors = <String, String>{};
    for (final r in widget.receipts) {
      final cents = parseDollarsToCents(_perReceipt[r.id]!.text);
      if (cents == null) {
        errors[r.id] = 'Enter an amount like 23.47.';
      } else if (cents != r.amountCents) {
        amounts[r.id] = cents;
      }
    }
    setState(() {
      _totalError = total == null ? 'Enter an amount like 23.47.' : null;
      _receiptErrors
        ..clear()
        ..addAll(errors);
    });
    if (total == null || errors.isNotEmpty) return;
    Navigator.of(context).pop<ReimburseInput>((
      reimbursedDate: _date,
      totalCents: total,
      receiptAmounts: amounts,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final last = widget.today.isBefore(_first) ? _first : widget.today;
    return AlertDialog(
      title: const Text('Mark reimbursed'),
      scrollable: true,
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            _DateField(
              key: const ValueKey('reimburse-date'),
              label: 'Reimbursed on',
              value: _date,
              first: _first,
              last: last,
              onChanged: (d) => setState(() => _date = d),
            ),
            TextField(
              key: const ValueKey('reimburse-total'),
              controller: _total,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: moneyTextStyle(context, theme.textTheme.bodyLarge),
              decoration: InputDecoration(
                labelText: 'Amount paid by the HSA',
                prefixText: r'$ ',
                helperText: 'Claimed ${formatCents(widget.batch.totalCents)}',
                border: const OutlineInputBorder(),
                errorText: _totalError,
              ),
            ),
            ExpansionTile(
              key: const ValueKey('reimburse-per-receipt'),
              title: const Text('Per-receipt amounts'),
              subtitle: const Text('Only if the HSA paid some receipts less'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 8),
              children: [
                for (final r in widget.receipts)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TextField(
                      key: ValueKey('reimburse-amount-${r.id}'),
                      controller: _perReceipt[r.id],
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      style: moneyTextStyle(context, theme.textTheme.bodyLarge),
                      decoration: InputDecoration(
                        labelText:
                            '${r.provider} · '
                            '${formatBatchDate(r.serviceDate)}',
                        prefixText: r'$ ',
                        border: const OutlineInputBorder(),
                        errorText: _receiptErrors[r.id],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('reimburse-confirm'),
          onPressed: _save,
          child: const Text('Mark reimbursed'),
        ),
      ],
    );
  }
}
