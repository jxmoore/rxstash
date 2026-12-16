import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/routes.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/data/batch_repository.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';
import 'package:rxstash/features/receipts/edit/tag_normalization.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';
import 'package:rxstash/features/receipts/list/receipt_selection.dart';
import 'package:rxstash/features/receipts/status/status_sheet.dart';

/// Bulk actions on the selected receipts (#34). Each saves every changed
/// receipt in one transaction (`saveAll`), which marks them dirty for
/// sync, and reports what it did in a snack bar.
class BulkActions {
  const new(this.context, this.ref, this.receipts);

  final BuildContext context;
  final WidgetRef ref;

  /// The selected receipts, in list order.
  final List<Receipt> receipts;

  /// "1 receipt" / "3 receipts".
  static String count(int n) => n == 1 ? '1 receipt' : '$n receipts';

  void _clearSelection() => ref.read(receiptSelectionProvider.notifier).clear();

  void _message(
    ScaffoldMessengerState messenger,
    String message, {
    SnackBarAction? action,
  }) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), action: action, persist: false),
      );
  }

  /// Saves [changed]; reports [done] or a failure. Returns whether it saved.
  Future<bool> _save(
    ScaffoldMessengerState messenger,
    List<Receipt> changed,
    String done,
  ) async {
    try {
      if (changed.isNotEmpty) {
        await ref.read(receiptRepositoryProvider).saveAll(changed);
      }
    } on Object catch (e) {
      debugPrint('Bulk save failed: $e');
      _message(messenger, 'Couldn’t update the receipts.');
      return false;
    }
    _message(messenger, done);
    return true;
  }

  /// Asks for a date and marks the receipts reimbursed in full on it.
  /// Skips ones already reimbursed and ones served after that date.
  Future<void> markReimbursed() async {
    final messenger = ScaffoldMessenger.of(context);
    final date = await showDialog<DateTime>(
      context: context,
      builder: (context) => _ReimbursedDateDialog(count: receipts.length),
    );
    if (date == null) return;
    final already = receipts
        .where((r) => r.status == ReimbursementStatus.reimbursed)
        .length;
    final tooEarly = receipts
        .where(
          (r) =>
              r.status != ReimbursementStatus.reimbursed &&
              r.serviceDate.isAfter(date),
        )
        .length;
    final changed = [
      for (final r in receipts)
        if (r.status != ReimbursementStatus.reimbursed &&
            !r.serviceDate.isAfter(date))
          applyStatus(
            r,
            ReimbursementStatus.reimbursed,
            reimbursedDate: date,
            reimbursedAmountCents: r.amountCents,
          ),
    ];
    final dateText = DateFormat.yMMMd().format(date);
    final skipped = [
      if (already > 0) '$already already reimbursed',
      if (tooEarly > 0) '$tooEarly with a service date after $dateText',
    ];
    await _save(
      messenger,
      changed,
      [
        'Marked ${count(changed.length)} reimbursed.',
        if (skipped.isNotEmpty) 'Skipped ${skipped.join(' and ')}.',
      ].join(' '),
    );
  }

  /// Moves the receipts back to unreimbursed, clearing payment details.
  Future<void> markUnreimbursed() async {
    final messenger = ScaffoldMessenger.of(context);
    final changed = [
      for (final r in receipts)
        if (r.status != ReimbursementStatus.unreimbursed)
          applyStatus(r, ReimbursementStatus.unreimbursed),
    ];
    await _save(
      messenger,
      changed,
      'Marked ${count(changed.length)} unreimbursed.',
    );
  }

  /// Asks for a category and moves the receipts to it.
  Future<void> setCategory() async {
    final messenger = ScaffoldMessenger.of(context);
    final lookup = ref.read(categoryLookupProvider);
    final id = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Set category of ${count(receipts.length)}'),
        children: [
          for (final c in lookup.choicesFor(null))
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(c.id),
              child: Text(c.label),
            ),
        ],
      ),
    );
    if (id == null) return;
    final changed = [
      for (final r in receipts)
        if (r.category != id) r.copyWith(category: id),
    ];
    await _save(
      messenger,
      changed,
      'Moved ${count(changed.length)} to ${lookup.labelOf(id)}.',
    );
  }

  /// Asks for one or more tags (comma-separated) and adds them.
  Future<void> addTag() async {
    final messenger = ScaffoldMessenger.of(context);
    final raw = await showDialog<String>(
      context: context,
      builder: (context) => _AddTagDialog(
        count: receipts.length,
        suggestions: ref.read(allTagsProvider).value ?? const [],
      ),
    );
    if (raw == null) return;
    final tags = addTags(const [], raw);
    if (tags.isEmpty) return;
    final changed = <Receipt>[];
    for (final r in receipts) {
      final updated = addTags(r.tags, raw);
      if (updated.length != r.tags.length) {
        changed.add(r.copyWith(tags: updated));
      }
    }
    await _save(
      messenger,
      changed,
      'Tagged ${count(changed.length)} ${tags.join(', ')}.',
    );
  }

  /// Asks which of the receipts' tags to remove, and removes it.
  Future<void> removeTag() async {
    final messenger = ScaffoldMessenger.of(context);
    final present = {for (final r in receipts) ...r.tags}.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (present.isEmpty) {
      _message(messenger, 'The selected receipts have no tags.');
      return;
    }
    final tag = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Remove tag'),
        children: [
          for (final t in present)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(t),
              child: Text(t),
            ),
        ],
      ),
    );
    if (tag == null) return;
    final changed = [
      for (final r in receipts)
        if (r.tags.contains(tag))
          r.copyWith(
            tags: [
              for (final t in r.tags)
                if (t != tag) t,
            ],
          ),
    ];
    await _save(
      messenger,
      changed,
      'Removed $tag from ${count(changed.length)}.',
    );
  }

  /// Adds the eligible receipts (unreimbursed, in no batch) to a new or
  /// existing draft batch; says how many were skipped.
  Future<void> addToBatch() async {
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    final batches = ref.read(batchRepositoryProvider);
    final List<ReimbursementBatch> drafts;
    try {
      drafts = [
        for (final b in await batches.watchBatches().first)
          if (b.status == BatchStatus.draft) b,
      ];
    } on Object catch (e) {
      debugPrint('Could not load batches: $e');
      _message(messenger, 'Couldn’t load your batches.');
      return;
    }
    if (!context.mounted) return;
    final eligible = [
      for (final r in receipts)
        if (r.status == ReimbursementStatus.unreimbursed &&
            r.reimbursementBatchId == null)
          r.id,
    ];
    final skipped = receipts.length - eligible.length;
    if (eligible.isEmpty) {
      _message(
        messenger,
        'None of these can join a batch. Only unreimbursed receipts that '
        'aren’t in a batch yet can.',
      );
      return;
    }
    final target = await showDialog<_BatchTarget>(
      context: context,
      builder: (context) => _BatchDialog(
        drafts: drafts,
        eligible: eligible.length,
        skipped: skipped,
      ),
    );
    if (target == null) return;
    final String batchId;
    try {
      if (target.batchId case final id?) {
        await batches.addReceipts(id, eligible);
        batchId = id;
      } else {
        batchId = (await batches.createDraft(eligible)).id;
      }
    } on BatchException catch (e) {
      _message(messenger, e.message);
      return;
    } on Object catch (e) {
      debugPrint('Add to batch failed: $e');
      _message(messenger, 'Couldn’t add the receipts to the batch.');
      return;
    }
    _clearSelection();
    _message(
      messenger,
      [
        'Added ${count(eligible.length)} to the batch.',
        if (skipped > 0)
          'Skipped ${count(skipped)} already in a batch or not unreimbursed.',
      ].join(' '),
      action: SnackBarAction(
        label: 'View',
        onPressed: () => router.go(Routes.reimburseBatch(batchId)),
      ),
    );
  }

  /// Opens the export flow for the selected receipts.
  void export() {
    final ids = [for (final r in receipts) r.id];
    _clearSelection();
    // The export screen's result isn't needed.
    unawaited(context.push<void>(Routes.export, extra: ids));
  }

  /// Deletes the receipts (tombstones that sync), with Undo.
  Future<void> delete() async {
    final messenger = ScaffoldMessenger.of(context);
    final repository = ref.read(receiptRepositoryProvider);
    final originals = [...receipts];
    try {
      await repository.saveAll([
        for (final r in originals) r.copyWith(deleted: true),
      ]);
    } on Object catch (e) {
      debugPrint('Bulk delete failed: $e');
      _message(messenger, 'Couldn’t delete the receipts.');
      return;
    }
    _clearSelection();
    _message(
      messenger,
      'Deleted ${count(originals.length)}.',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () async {
          try {
            await repository.saveAll([
              for (final r in originals) r.copyWith(deleted: false),
            ]);
          } on Object catch (e) {
            debugPrint('Undo delete failed: $e');
            _message(messenger, 'Couldn’t restore the receipts.');
          }
        },
      ),
    );
  }
}

class _ReimbursedDateDialog extends StatefulWidget {
  const new({required this.count});

  final int count;

  @override
  State<_ReimbursedDateDialog> createState() => _ReimbursedDateDialogState();
}

class _ReimbursedDateDialogState extends State<_ReimbursedDateDialog> {
  late DateTime _date = _today;

  static DateTime get _today {
    final now = DateTime.now();
    return DateTime.utc(now.year, now.month, now.day);
  }

  Future<void> _pick() async {
    final today = _today;
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(_date.year, _date.month, _date.day),
      firstDate: DateTime(2000),
      lastDate: DateTime(today.year, today.month, today.day),
      helpText: 'Reimbursed on',
    );
    if (picked != null) {
      setState(
        () => _date = DateTime.utc(picked.year, picked.month, picked.day),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Mark ${BulkActions.count(widget.count)} reimbursed'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('bulk-reimbursed-date'),
            onTap: _pick,
            borderRadius: BorderRadius.circular(4),
            child: InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Reimbursed on',
                border: OutlineInputBorder(),
                suffixIcon: Icon(Icons.calendar_today_outlined),
              ),
              child: Text(DateFormat.yMMMd().format(_date)),
            ),
          ),
          const SizedBox(height: 12),
          const Text('Each receipt is recorded as paid back in full.'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_date),
          child: const Text('Mark reimbursed'),
        ),
      ],
    );
  }
}

class _AddTagDialog extends StatefulWidget {
  const new({required this.count, required this.suggestions});

  final int count;
  final List<String> suggestions;

  @override
  State<_AddTagDialog> createState() => _AddTagDialogState();
}

class _AddTagDialogState extends State<_AddTagDialog> {
  final TextEditingController _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit([String? value]) =>
      Navigator.of(context).pop(value ?? _text.text);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Tag ${BulkActions.count(widget.count)}'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('bulk-tag-input'),
              controller: _text,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Tag',
                hintText: 'Separate several with commas',
                border: OutlineInputBorder(),
              ),
              onSubmitted: _submit,
            ),
            if (widget.suggestions.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final t in widget.suggestions.take(12))
                    ActionChip(label: Text(t), onPressed: () => _submit(t)),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Add tag')),
      ],
    );
  }
}

/// Where to add receipts: an existing draft, or a new one (null id).
class _BatchTarget {
  const new(this.batchId);

  final String? batchId;
}

class _BatchDialog extends StatelessWidget {
  const new({
    required this.drafts,
    required this.eligible,
    required this.skipped,
  });

  final List<ReimbursementBatch> drafts;
  final int eligible;
  final int skipped;

  static final DateFormat _date = DateFormat.yMMMd();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final skippedNote =
        '${BulkActions.count(skipped)} can’t join a batch (already in one, '
        'or not unreimbursed) and will be skipped.';
    return SimpleDialog(
      title: const Text('Add to reimbursement batch'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(
            [
              'Adds ${BulkActions.count(eligible)}.',
              if (skipped > 0) skippedNote,
            ].join(' '),
            style: theme.textTheme.bodyMedium,
          ),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.of(context).pop(const _BatchTarget(null)),
          child: const ListTile(
            leading: Icon(Icons.add),
            title: Text('New draft batch'),
          ),
        ),
        for (final b in drafts)
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(_BatchTarget(b.id)),
            child: ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text('Draft from ${_date.format(b.createdAt.toLocal())}'),
              subtitle: Text(
                '${BulkActions.count(b.receiptIds.length)} · '
                '${formatCents(b.totalCents)}',
              ),
            ),
          ),
      ],
    );
  }
}
