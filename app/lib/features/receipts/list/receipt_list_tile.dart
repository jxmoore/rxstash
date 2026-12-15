import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';

/// One row of the receipt list: thumbnail, provider, description, date,
/// amount and status. Unreimbursed amounts are emphasized.
class ReceiptListTile extends StatelessWidget {
  const new({
    required this.receipt,
    required this.onTap,
    this.selected = false,
    super.key,
  });

  final Receipt receipt;
  final VoidCallback onTap;

  /// Highlights the row (the receipt open in the detail pane).
  final bool selected;

  static final DateFormat _dateFormat = DateFormat.yMMMd();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final unreimbursed = receipt.status == ReimbursementStatus.unreimbursed;
    final amountStyle = theme.textTheme.titleMedium!.copyWith(
      fontWeight: unreimbursed ? FontWeight.w700 : FontWeight.w400,
      color: unreimbursed ? scheme.primary : scheme.onSurfaceVariant,
    );
    final description = receipt.description.trim();
    final date = _dateFormat.format(receipt.serviceDate);

    return ListTile(
      selected: selected,
      selectedTileColor: scheme.secondaryContainer,
      selectedColor: scheme.onSecondaryContainer,
      onTap: onTap,
      leading: ReceiptThumbnail(receipt: receipt),
      title: Text(
        receipt.provider.isEmpty ? 'Unknown provider' : receipt.provider,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        description.isEmpty ? date : '$description\n$date',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 4,
        children: [
          MoneyText(
            receipt.amountCents,
            currency: receipt.currency,
            style: amountStyle,
          ),
          StatusChip(status: receipt.status),
        ],
      ),
    );
  }
}

/// Small colored label for a [ReimbursementStatus].
class StatusChip extends StatelessWidget {
  const new({required this.status, super.key});

  final ReimbursementStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) = switch (status) {
      ReimbursementStatus.unreimbursed => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      ReimbursementStatus.submitted => (
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
      ),
      ReimbursementStatus.reimbursed => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      ReimbursementStatus.paidWithHsa => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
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

/// Thumbnail of the receipt's first attachment, or its category icon.
class ReceiptThumbnail extends ConsumerWidget {
  const new({required this.receipt, super.key});

  static const double size = 48;

  final Receipt receipt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final store = ref.watch(imageStoreProvider).value;
    final first = receipt.attachments.firstOrNull;
    final thumb = store != null && first != null
        ? store.thumbnailFor(receipt.id, first)
        : null;

    final fallback = ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(
        child: Icon(
          categoryIcon(receipt.category),
          color: scheme.onSurfaceVariant,
        ),
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox.square(
        dimension: size,
        child: thumb == null
            ? fallback
            : Image.file(
                thumb,
                fit: BoxFit.cover,
                cacheWidth: (size * 3).round(),
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}

/// Icon for a [ReceiptCategory].
IconData categoryIcon(ReceiptCategory category) => switch (category) {
  ReceiptCategory.medical => Icons.medical_services_outlined,
  ReceiptCategory.dental => Icons.health_and_safety_outlined,
  ReceiptCategory.vision => Icons.visibility_outlined,
  ReceiptCategory.pharmacy => Icons.local_pharmacy_outlined,
  ReceiptCategory.otc => Icons.medication_outlined,
  ReceiptCategory.mentalHealth => Icons.psychology_outlined,
  ReceiptCategory.other => Icons.receipt_long_outlined,
};
