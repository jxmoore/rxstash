import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/receipt.dart';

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
  int _selected = 0;

  @override
  Widget build(BuildContext context) {
    final receipt = widget.receipt;
    final theme = Theme.of(context);
    final attachments = receipt.attachments;
    if (_selected >= attachments.length) _selected = 0;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (attachments.isEmpty)
                  const _NoAttachments()
                else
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
        final selected = resolved[_selected];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AttachmentViewer(
              // A new viewer when the attachments change, so its page
              // matches the reset selection.
              key: ValueKey(receipt.attachments.map((a) => a.file).join('/')),
              attachments: resolved,
              onPageChanged: (i) => setState(() => _selected = i),
              onOpenPdf: (item) =>
                  openAttachment(context, ref.read(fileActionsProvider), item),
            ),
            const SizedBox(height: 12),
            AttachmentActions(receipt: receipt, item: selected),
          ],
        );
      },
    );
  }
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
