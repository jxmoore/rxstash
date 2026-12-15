import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/breakpoints.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/receipt_validation.dart';

import '../edit/money_input.dart';

/// Shows the "change status / mark reimbursed" sheet for [receipt] (#18):
/// a bottom sheet on phones, a dialog on wide windows.
///
/// Used by the detail screen (#17) and the list's swipe action (#16).
/// Saves through `receiptRepositoryProvider`. Returns true if it saved.
Future<bool> showStatusSheet(BuildContext context, Receipt receipt) async {
  final bool? saved;
  if (Breakpoints.isWide(context)) {
    saved = await showDialog<bool>(
      context: context,
      builder: (context) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: StatusSheet(receipt: receipt),
        ),
      ),
    );
  } else {
    saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => StatusSheet(receipt: receipt),
    );
  }
  return saved ?? false;
}

/// Returns [receipt] moved to [status].
///
/// [ReimbursementStatus.reimbursed] sets [reimbursedDate] (as a UTC date)
/// and [reimbursedAmountCents]; every other status clears both. The batch
/// id is left alone: batches (M2) manage it.
Receipt applyStatus(
  Receipt receipt,
  ReimbursementStatus status, {
  DateTime? reimbursedDate,
  int? reimbursedAmountCents,
}) {
  if (status != ReimbursementStatus.reimbursed) {
    return receipt.copyWith(
      status: status,
      reimbursedDate: null,
      reimbursedAmountCents: null,
    );
  }
  return receipt.copyWith(
    status: status,
    reimbursedDate: reimbursedDate == null
        ? null
        : DateTime.utc(
            reimbursedDate.year,
            reimbursedDate.month,
            reimbursedDate.day,
          ),
    reimbursedAmountCents: reimbursedAmountCents,
  );
}

const Map<ReimbursementStatus, String> _statusHelp = {
  ReimbursementStatus.unreimbursed: 'Paid out of pocket, not claimed yet',
  ReimbursementStatus.submitted: 'Claimed from your HSA, waiting for the money',
  ReimbursementStatus.reimbursed: 'Your HSA paid you back',
  ReimbursementStatus.paidWithHsa: 'Paid with the HSA card, nothing to claim',
};

/// Content of the status sheet. Pops `true` once it has saved.
class StatusSheet extends ConsumerStatefulWidget {
  const new({required this.receipt, this.today, super.key});

  final Receipt receipt;

  /// Today's date, injectable for tests; defaults to now.
  final DateTime? today;

  @override
  ConsumerState<StatusSheet> createState() => _StatusSheetState();
}

class _StatusSheetState extends ConsumerState<StatusSheet> {
  late ReimbursementStatus _status = widget.receipt.status;
  late DateTime _reimbursedDate;
  late final TextEditingController _amount;
  String? _dateError;
  String? _amountError;
  String? _formError;
  bool _saving = false;

  DateTime get _today {
    final now = widget.today ?? DateTime.now();
    return DateTime.utc(now.year, now.month, now.day);
  }

  DateTime get _serviceDate {
    final d = widget.receipt.serviceDate;
    return DateTime.utc(d.year, d.month, d.day);
  }

  @override
  void initState() {
    super.initState();
    final receipt = widget.receipt;
    final today = _today;
    _reimbursedDate =
        receipt.reimbursedDate ??
        (today.isBefore(_serviceDate) ? _serviceDate : today);
    _amount = TextEditingController(
      text: formatCentsForInput(
        receipt.reimbursedAmountCents ?? receipt.amountCents,
      ),
    );
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final first = _serviceDate;
    final last = _today.isBefore(first) ? first : _today;
    var initial = _reimbursedDate;
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: DateTime(first.year, first.month, first.day),
      lastDate: DateTime(last.year, last.month, last.day),
      helpText: 'Reimbursed on',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _reimbursedDate = DateTime.utc(picked.year, picked.month, picked.day);
      _dateError = null;
    });
  }

  Future<void> _save() async {
    setState(() {
      _dateError = null;
      _amountError = null;
      _formError = null;
    });

    final reimbursed = _status == ReimbursementStatus.reimbursed;
    int? cents;
    if (reimbursed) {
      cents = parseDollarsToCents(_amount.text);
      if (cents == null) {
        setState(() => _amountError = 'Enter an amount like 23.47.');
        return;
      }
    }

    final updated = applyStatus(
      widget.receipt,
      _status,
      reimbursedDate: reimbursed ? _reimbursedDate : null,
      reimbursedAmountCents: cents,
    );
    final errors = validateReceipt(updated, today: widget.today);
    if (errors.isNotEmpty) {
      setState(() {
        final other = <String>[];
        for (final e in errors) {
          switch (e.field) {
            case 'reimbursedDate':
              _dateError ??= e.message;
            case 'reimbursedAmountCents':
              _amountError ??= e.message;
            default:
              other.add(e.message);
          }
        }
        if (other.isNotEmpty) {
          _formError = 'Fix this receipt first: ${other.join(' ')}';
        }
      });
      return;
    }

    setState(() => _saving = true);
    try {
      await ref.read(receiptRepositoryProvider).save(updated);
    } on Object {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _formError = 'Couldn’t save the status. Try again.';
      });
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final receipt = widget.receipt;
    final dateLabel = DateFormat.yMMMd().format(_reimbursedDate);

    return SingleChildScrollView(
      padding: EdgeInsets.only(
        left: 24,
        right: 24,
        top: 16,
        bottom: 16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Change status', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            '${receipt.provider} · '
            '${formatCents(receipt.amountCents, currency: receipt.currency)}',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          RadioGroup<ReimbursementStatus>(
            groupValue: _status,
            onChanged: (value) {
              if (value == null || _saving) return;
              setState(() {
                _status = value;
                _formError = null;
              });
            },
            child: Column(
              children: [
                for (final status in ReimbursementStatus.values)
                  RadioListTile<ReimbursementStatus>(
                    key: ValueKey('status-${status.name}'),
                    value: status,
                    title: Text(status.label),
                    subtitle: Text(_statusHelp[status]!),
                    contentPadding: EdgeInsets.zero,
                  ),
              ],
            ),
          ),
          if (_status == ReimbursementStatus.reimbursed) ...[
            const SizedBox(height: 8),
            InkWell(
              key: const ValueKey('reimbursed-date'),
              onTap: _saving ? null : _pickDate,
              borderRadius: BorderRadius.circular(4),
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: 'Reimbursed on',
                  border: const OutlineInputBorder(),
                  suffixIcon: const Icon(Icons.calendar_today),
                  errorText: _dateError,
                ),
                child: Text(dateLabel),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('reimbursed-amount'),
              controller: _amount,
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: moneyTextStyle(context, theme.textTheme.bodyLarge),
              decoration: InputDecoration(
                labelText: 'Amount reimbursed',
                prefixText: r'$ ',
                border: const OutlineInputBorder(),
                errorText: _amountError,
              ),
              onChanged: (_) {
                if (_amountError != null) setState(() => _amountError = null);
              },
              onSubmitted: (_) => _save(),
            ),
          ],
          if (_formError != null) ...[
            const SizedBox(height: 12),
            Text(
              _formError!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _saving
                    ? null
                    : () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: const Text('Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
