import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/routes.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/data/batch_repository.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/reimbursement_batch.dart';

import '../receipts/list/receipt_list_tile.dart';
import 'batch_dialogs.dart';
import 'batch_providers.dart';
import 'batch_widgets.dart';
import 'builder/batch_builder_screen.dart';
import 'packet/packet_actions.dart';
import 'packet/packet_service.dart';

/// One reimbursement batch: its receipts, packet PDF and status (#55).
class BatchDetailScreen extends ConsumerWidget {
  const new({required this.batchId, super.key});

  final String batchId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final batch = ref.watch(batchByIdProvider(batchId));
    final receipts = ref.watch(batchReceiptsProvider(batchId));
    return switch ((batch, receipts)) {
      (AsyncValue(:final error?), _) ||
      (_, AsyncValue(:final error?)) => Scaffold(
        appBar: AppBar(title: const Text('Batch')),
        body: Center(child: Text('Couldn’t load the batch: $error')),
      ),
      (AsyncValue(hasValue: true, value: null), _) => Scaffold(
        appBar: AppBar(title: const Text('Batch')),
        body: const EmptyHint(
          icon: Icons.search_off,
          title: 'Batch not found',
          hint: 'It may have been deleted.',
        ),
      ),
      (
        AsyncValue(value: final ReimbursementBatch b),
        AsyncValue(value: final List<Receipt> list),
      ) =>
        _BatchDetail(batch: b, receipts: list),
      _ => Scaffold(
        appBar: AppBar(title: const Text('Batch')),
        body: const Center(child: CircularProgressIndicator()),
      ),
    };
  }
}

class _BatchDetail extends ConsumerStatefulWidget {
  const new({required this.batch, required this.receipts});

  final ReimbursementBatch batch;
  final List<Receipt> receipts;

  @override
  ConsumerState<_BatchDetail> createState() => _BatchDetailState();
}

class _BatchDetailState extends ConsumerState<_BatchDetail> {
  bool _busy = false;

  ReimbursementBatch get _batch => widget.batch;
  BatchRepository get _repo => ref.read(batchRepositoryProvider);

  void _snack(String message, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), action: action));
  }

  /// Runs [action], showing a SnackBar for a [BatchException] or failure.
  Future<bool> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      return true;
    } on BatchException catch (e) {
      if (mounted) _snack(e.message);
      return false;
    } on Object catch (e) {
      if (mounted) _snack('Something went wrong: $e');
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A changed draft makes the saved packet stale.
  Future<void> _dropPacket() async {
    if (_batch.packet != null) await _repo.setPacket(_batch.id, null);
  }

  Future<void> _addReceipts() async {
    final added = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => BatchBuilderScreen(batchId: _batch.id),
      ),
    );
    if (added != null) await _run(_dropPacket);
  }

  Future<void> _removeReceipt(Receipt r) async {
    final id = _batch.id;
    final ok = await _run(() async {
      await _repo.removeReceipts(id, [r.id]);
      await _dropPacket();
    });
    if (!ok || !mounted) return;
    final repo = _repo;
    _snack(
      'Removed ${r.provider.isEmpty ? 'receipt' : r.provider}',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => repo.addReceipts(id, [r.id]),
      ),
    );
  }

  Future<void> _deleteDraft() async {
    final ok = await confirmAction(
      context,
      title: 'Delete this draft?',
      message:
          'Its receipts go back to the unreimbursed pool. The receipts '
          'themselves are not deleted.',
      confirmLabel: 'Delete',
    );
    if (!ok || !mounted) return;
    if (await _run(() => _repo.deleteDraft(_batch.id)) && mounted) {
      _snack('Draft deleted');
      context.go(Routes.reimburse);
    }
  }

  Future<void> _submit() async {
    final input = await showSubmitDialog(context);
    if (input == null || !mounted) return;
    if (await _run(
          () => _repo.submit(
            _batch.id,
            submittedDate: input.submittedDate,
            reference: input.reference,
          ),
        ) &&
        mounted) {
      _snack('Batch submitted');
    }
  }

  Future<void> _markReimbursed() async {
    final input = await showReimburseDialog(
      context,
      batch: _batch,
      receipts: widget.receipts,
    );
    if (input == null || !mounted) return;
    if (await _run(
          () => _repo.markReimbursed(
            _batch.id,
            reimbursedDate: input.reimbursedDate,
            totalCents: input.totalCents,
            receiptAmounts: input.receiptAmounts,
          ),
        ) &&
        mounted) {
      _snack('Batch marked reimbursed');
    }
  }

  Future<void> _revert() async {
    final ok = await confirmAction(
      context,
      title: 'Revert to draft?',
      message:
          'The batch unlocks and its receipts go back to unreimbursed. '
          'The submitted date is cleared.',
      confirmLabel: 'Revert',
    );
    if (!ok || !mounted) return;
    await _run(() => _repo.revertToDraft(_batch.id));
  }

  Future<void> _generate() async {
    final service = ref.read(packetServiceProvider);
    final categories = ref.read(categoryLookupProvider);
    if (await _run(
          () => service.generate(_batch, widget.receipts, categories),
        ) &&
        mounted) {
      _snack('Packet saved');
    }
  }

  @override
  Widget build(BuildContext context) {
    final batch = _batch;
    final receipts = widget.receipts;
    final draft = batch.status == BatchStatus.draft;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(batchTitle(batch)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: BatchStatusChip(status: batch.status),
          ),
          if (draft)
            IconButton(
              key: const ValueKey('batch-delete'),
              tooltip: 'Delete draft',
              onPressed: _busy ? null : _deleteDraft,
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              if (_busy) const LinearProgressIndicator(),
              _SummaryCard(batch: batch, count: receipts.length),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ...switch (batch.status) {
                      BatchStatus.draft => [
                        FilledButton.icon(
                          key: const ValueKey('batch-submit'),
                          onPressed: _busy || receipts.isEmpty ? null : _submit,
                          icon: const Icon(Icons.send_outlined),
                          label: const Text('Submit'),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('batch-add'),
                          onPressed: _busy ? null : _addReceipts,
                          icon: const Icon(Icons.playlist_add),
                          label: const Text('Add receipts'),
                        ),
                      ],
                      BatchStatus.submitted => [
                        FilledButton.icon(
                          key: const ValueKey('batch-reimbursed'),
                          onPressed: _busy ? null : _markReimbursed,
                          icon: const Icon(Icons.price_check),
                          label: const Text('Mark reimbursed'),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('batch-revert'),
                          onPressed: _busy ? null : _revert,
                          icon: const Icon(Icons.undo),
                          label: const Text('Revert to draft'),
                        ),
                      ],
                      BatchStatus.reimbursed => const <Widget>[],
                    },
                  ],
                ),
              ),
              _PacketSection(
                batch: batch,
                canGenerate:
                    !_busy &&
                    receipts.isNotEmpty &&
                    batch.status != BatchStatus.reimbursed,
                onGenerate: _generate,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: BatchTimeline(batch: batch),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  'Receipts (${receipts.length})',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
              if (receipts.isEmpty)
                const EmptyHint(
                  icon: Icons.receipt_long_outlined,
                  title: 'No receipts yet',
                  hint: 'Use “Add receipts” to pick unreimbursed receipts.',
                ),
              for (final r in receipts)
                _BatchReceiptTile(
                  receipt: r,
                  onTap: () => context.go(Routes.receiptDetail(r.id)),
                  onRemove: draft && !_busy ? () => _removeReceipt(r) : null,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const new({required this.batch, required this.count});

  final ReimbursementBatch batch;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final paid = batch.reimbursedCents;
    final lines = <String>[
      receiptCount(count),
      if (batch.reference != null) 'Reference ${batch.reference}',
      if (batch.status == BatchStatus.draft)
        'Draft: the total follows its receipts',
      if (batch.status == BatchStatus.submitted)
        'Locked until it is reimbursed or reverted',
      if (batch.status == BatchStatus.reimbursed && paid != null)
        _paidSummary(paid, batch.totalCents),
    ];
    return Card.filled(
      margin: const EdgeInsets.all(16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text('Total', style: theme.textTheme.labelLarge),
            MoneyText(
              batch.totalCents,
              key: const ValueKey('batch-total'),
              style: theme.textTheme.headlineMedium,
            ),
            for (final line in lines)
              Text(line, style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}

/// `Paid $90.00 of $100.00 claimed ($10.00 less)`.
String _paidSummary(int paid, int claimed) {
  final diff = claimed - paid;
  final tail = diff == 0
      ? ''
      : diff > 0
      ? ' (${formatCents(diff)} less)'
      : ' (${formatCents(-diff)} more)';
  return 'Paid ${formatCents(paid)} of ${formatCents(claimed)} claimed$tail';
}

class _BatchReceiptTile extends StatelessWidget {
  const new({required this.receipt, required this.onTap, this.onRemove});

  final Receipt receipt;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final r = receipt;
    final description = r.description.trim();
    return ListTile(
      key: ValueKey('batch-receipt-${r.id}'),
      onTap: onTap,
      leading: ReceiptThumbnail(receipt: r),
      title: Text(
        r.provider.isEmpty ? 'Unknown provider' : r.provider,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          formatBatchDate(r.serviceDate),
          if (description.isNotEmpty) description,
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          MoneyText(r.amountCents, currency: r.currency),
          if (onRemove != null)
            IconButton(
              key: ValueKey('remove-${r.id}'),
              tooltip: 'Remove from batch',
              onPressed: onRemove,
              icon: const Icon(Icons.remove_circle_outline),
            ),
        ],
      ),
    );
  }
}

/// The packet card: generate it, then open, share, save or print it.
class _PacketSection extends ConsumerStatefulWidget {
  const new({
    required this.batch,
    required this.canGenerate,
    required this.onGenerate,
  });

  final ReimbursementBatch batch;
  final bool canGenerate;
  final Future<void> Function() onGenerate;

  @override
  ConsumerState<_PacketSection> createState() => _PacketSectionState();
}

class _PacketSectionState extends ConsumerState<_PacketSection> {
  late Future<File?> _file = _lookup();

  Future<File?> _lookup() =>
      ref.read(packetServiceProvider).fileOf(widget.batch);

  @override
  void didUpdateWidget(_PacketSection old) {
    super.didUpdateWidget(old);
    if (old.batch.packet != widget.batch.packet ||
        old.batch.updatedAt != widget.batch.updatedAt) {
      _file = _lookup();
    }
  }

  Future<void> _open(File file) async {
    final error = await ref.read(packetActionsProvider).open(file.path);
    if (error != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Couldn’t open: $error')));
    }
  }

  Future<void> _share(File file, BuildContext buttonContext) async {
    final box = buttonContext.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    await ref
        .read(packetActionsProvider)
        .share(
          file.path,
          fileName: packetShareName(widget.batch),
          origin: origin,
        );
  }

  Future<void> _save(File file) async {
    final saved = await ref
        .read(packetActionsProvider)
        .saveCopy(file.path, fileName: packetShareName(widget.batch));
    if (saved && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Copy saved')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final actions = ref.watch(packetActionsProvider);
    final theme = Theme.of(context);
    return FutureBuilder<File?>(
      future: _file,
      builder: (context, snapshot) {
        final file = snapshot.data;
        return Card.outlined(
          margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    const Icon(Icons.picture_as_pdf_outlined),
                    Expanded(
                      child: Text(
                        file == null ? 'PDF packet' : 'PDF packet ready',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                Text(switch ((file, widget.batch.status)) {
                  (null, BatchStatus.reimbursed) =>
                    'No packet was generated for this batch.',
                  (null, _) =>
                    'A cover summary followed by every receipt image, '
                        'ready to upload to your HSA.',
                  _ => packetShareName(widget.batch),
                }, style: theme.textTheme.bodyMedium),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (widget.batch.status != BatchStatus.reimbursed)
                      FilledButton.tonalIcon(
                        key: const ValueKey('packet-generate'),
                        onPressed: widget.canGenerate
                            ? widget.onGenerate
                            : null,
                        icon: const Icon(Icons.refresh),
                        label: Text(
                          file == null ? 'Generate packet' : 'Regenerate',
                        ),
                      ),
                    if (file != null) ...[
                      OutlinedButton.icon(
                        key: const ValueKey('packet-open'),
                        onPressed: () => _open(file),
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Open'),
                      ),
                      if (actions.canShare)
                        Builder(
                          builder: (buttonContext) => OutlinedButton.icon(
                            key: const ValueKey('packet-share'),
                            onPressed: () => _share(file, buttonContext),
                            icon: const Icon(Icons.share_outlined),
                            label: const Text('Share'),
                          ),
                        ),
                      if (actions.canSaveCopy)
                        OutlinedButton.icon(
                          key: const ValueKey('packet-save'),
                          onPressed: () => _save(file),
                          icon: const Icon(Icons.download_outlined),
                          label: const Text('Save copy'),
                        ),
                      OutlinedButton.icon(
                        key: const ValueKey('packet-print'),
                        onPressed: () => ref
                            .read(packetActionsProvider)
                            .print(
                              file.path,
                              name: packetShareName(widget.batch),
                            ),
                        icon: const Icon(Icons.print_outlined),
                        label: const Text('Print'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
