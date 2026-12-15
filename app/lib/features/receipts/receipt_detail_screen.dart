import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/receipt.dart';

import '../../app/breakpoints.dart';
import '../../app/routes.dart';
import 'detail/receipt_detail_body.dart';
import 'detail/receipt_providers.dart';

/// One receipt: images, fields, tags, notes, status timeline, and the
/// open / share / save actions (#17, #19).
///
/// On wide windows it fills the right pane next to the list, so it shows no
/// back arrow there.
class ReceiptDetailScreen extends ConsumerWidget {
  const new({required this.receiptId, super.key});

  final String receiptId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final receiptAsync = ref.watch(receiptByIdProvider(receiptId));
    final receipt = receiptAsync.value;
    final wide = Breakpoints.isWide(context);

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !wide,
        title: Text(receipt?.provider ?? 'Receipt'),
        actions: [
          if (receipt != null) ...[
            IconButton(
              tooltip: 'Edit',
              onPressed: () => context.go(Routes.receiptEdit(receiptId)),
              icon: const Icon(Icons.edit_outlined),
            ),
            IconButton(
              tooltip: 'Delete',
              onPressed: () => _confirmDelete(context, ref, receipt),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ],
      ),
      body: receiptAsync.when(
        skipLoadingOnReload: true,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stackTrace) => const _Message(
          icon: Icons.error_outline,
          title: 'Couldn’t load this receipt',
          body: 'Something went wrong reading it from this device.',
        ),
        data: (receipt) => receipt == null
            ? _Message(
                icon: Icons.receipt_long_outlined,
                title: 'Receipt not found',
                body: 'It may have been deleted, or it hasn’t synced yet.',
                action: wide
                    ? null
                    : TextButton(
                        onPressed: () => context.go(Routes.receipts),
                        child: const Text('Back to receipts'),
                      ),
              )
            : ReceiptDetailBody(receipt: receipt),
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    Receipt receipt,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this receipt?'),
        content: Text(
          '${receipt.provider}, ${receipt.description}. It will be removed '
          'from your receipts on all your devices.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(receiptRepositoryProvider).softDelete(receipt.id);
    } on Object {
      messenger.showSnackBar(
        const SnackBar(content: Text('Couldn’t delete the receipt.')),
      );
      return;
    }
    messenger.showSnackBar(const SnackBar(content: Text('Receipt deleted')));
    if (context.mounted) context.go(Routes.receipts);
  }
}

class _Message extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  });

  final IconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            Text(title, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(body, textAlign: TextAlign.center),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}
