import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/capture/capture_source.dart';
import 'package:rxstash/features/receipts/duplicates/duplicate_banner.dart';
import 'package:rxstash/features/receipts/pages/page_strip.dart';
import 'package:rxstash/features/receipts/pages/receipt_pages.dart';

import '../status/status_sheet.dart';
import 'attachment_actions.dart';
import 'attachment_viewer.dart';
import 'file_actions.dart';
import 'status_timeline.dart';

/// Scrollable content of the receipt detail screen (#17).
class ReceiptDetailBody extends ConsumerStatefulWidget {
  const new({required this.receipt, super.key});

  final Receipt receipt;

  @override
  ConsumerState<ReceiptDetailBody> createState() => _ReceiptDetailBodyState();
}

class _ReceiptDetailBodyState extends ConsumerState<ReceiptDetailBody> {
  /// File name of the page shown; the first page if null or gone.
  String? _selectedFile;

  /// Pages are being added, removed or reordered.
  bool _busy = false;

  int get _selected {
    final i = widget.receipt.attachments.indexWhere(
      (a) => a.file == _selectedFile,
    );
    return i < 0 ? 0 : i;
  }

  void _select(int index) =>
      setState(() => _selectedFile = widget.receipt.attachments[index].file);

  Future<void> _run(Future<void> Function(ReceiptPages pages) action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action(await ReceiptPages.of(ref));
    } on Object catch (e) {
      debugPrint('Page change failed: $e');
      if (mounted) showPagesMessage(context, 'Couldn’t change the pages.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final files = await pickPages(context, ref.read(captureSourceProvider));
    if (files.isNotEmpty && mounted) await _addFiles(files);
  }

  Future<void> _addFiles(List<CapturedFile> files) => _run((pages) async {
    final added = await pages.addToReceipt(widget.receipt.id, files);
    if (!mounted) return;
    setState(() => _selectedFile = added.first.file);
    showPagesMessage(
      context,
      added.length == 1 ? 'Page added' : '${added.length} pages added',
    );
  });

  Future<void> _remove(Attachment attachment) async {
    final number =
        widget.receipt.attachments.indexWhere(
          (a) => a.file == attachment.file,
        ) +
        1;
    if (!await confirmRemovePage(context, number: number, saved: true)) {
      return;
    }
    if (!mounted) return;
    await _run(
      (pages) => pages.removeFromReceipt(widget.receipt.id, attachment),
    );
  }

  Future<void> _reorder(List<Attachment> ordered) => _run(
    (pages) => pages.repository.reorderAttachments(widget.receipt.id, [
      for (final a in ordered) a.file,
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final receipt = widget.receipt;
    final theme = Theme.of(context);
    final attachments = receipt.attachments;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DuplicateBanner(receipt: receipt),
                if (attachments.isEmpty) ...[
                  const _NoAttachments(),
                  const SizedBox(height: 12),
                  _strip(receipt),
                ] else
                  _attachments(context, receipt),
                const SizedBox(height: 24),
                Text(receipt.description, style: theme.textTheme.titleLarge),
                const SizedBox(height: 4),
                MoneyText(
                  receipt.amountCents,
                  currency: receipt.currency,
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 16),
                _Field(label: 'Provider', value: receipt.provider),
                _Field(
                  label: 'Date of service',
                  value: DateFormat.yMMMd().format(receipt.serviceDate),
                ),
                _Field(
                  label: 'Category',
                  value: ref
                      .watch(categoryLookupProvider)
                      .labelOf(receipt.category),
                ),
                _Field(
                  label: 'Payment method',
                  value: receipt.paymentMethod.label,
                ),
                if (receipt.tags.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text('Tags', style: theme.textTheme.labelLarge),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final tag in receipt.tags) Chip(label: Text(tag)),
                    ],
                  ),
                ],
                if (receipt.notes.trim().isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('Notes', style: theme.textTheme.labelLarge),
                  const SizedBox(height: 4),
                  SelectableText(
                    receipt.notes,
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Status: ${receipt.status.label}',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () => showStatusSheet(context, receipt),
                      icon: const Icon(Icons.swap_horiz),
                      label: const Text('Change status'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                StatusTimeline(receipt: receipt),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _attachments(BuildContext context, Receipt receipt) {
    final storeAsync = ref.watch(imageStoreProvider);
    return storeAsync.when(
      loading: () => const SizedBox(
        height: 120,
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (error, stackTrace) =>
          const _NoAttachments(message: 'Attachments couldn’t be loaded.'),
      data: (store) {
        final resolved = <ResolvedAttachment>[
          for (final a in receipt.attachments)
            (attachment: a, file: store.fileFor(receipt.id, a)),
        ];
        final index = _selected;
        final selected = resolved[index];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AttachmentViewer(
              // A new viewer when the attachments change, opened at the
              // selected page.
              key: ValueKey(receipt.attachments.map((a) => a.file).join('/')),
              attachments: resolved,
              index: index,
              onPageChanged: _select,
              onOpenPdf: (item) =>
                  openAttachment(context, ref.read(fileActionsProvider), item),
            ),
            const SizedBox(height: 12),
            _strip(receipt, selectedIndex: index),
            const SizedBox(height: 12),
            AttachmentActions(receipt: receipt, item: selected),
          ],
        );
      },
    );
  }

  Widget _strip(Receipt receipt, {int? selectedIndex}) => PageStrip(
    receiptId: receipt.id,
    attachments: receipt.attachments,
    selectedIndex: selectedIndex,
    enabled: !_busy,
    onSelect: _select,
    onAdd: _add,
    onDrop: _addFiles,
    onRemove: _remove,
    onReorder: _reorder,
  );
}

class _Field extends StatelessWidget {
  const new({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Text(value, style: theme.textTheme.bodyLarge)),
        ],
      ),
    );
  }
}

class _NoAttachments extends StatelessWidget {
  const new({this.message = 'No images or files attached.'});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      height: 120,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.image_not_supported_outlined, color: colors.outline),
          const SizedBox(height: 8),
          Text(message),
        ],
      ),
    );
  }
}
