import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/category_icons.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';

/// One row of the receipt list: thumbnail, provider, description, date,
/// amount and status. Unreimbursed amounts are emphasized.
///
/// For multi-select (#34), [checked] non-null shows a checkbox in place of
/// the thumbnail; [checkboxOnHover] shows one while the mouse is over the
/// thumbnail (desktop).
class ReceiptListTile extends StatelessWidget {
  const new({
    required this.receipt,
    required this.onTap,
    this.selected = false,
    this.checked,
    this.checkboxOnHover = false,
    this.onCheckedChanged,
    this.onLongPress,
    super.key,
  });

  final Receipt receipt;
  final VoidCallback onTap;

  /// Highlights the row (the receipt open in the detail pane, or checked).
  final bool selected;

  /// Whether the row is checked; null hides the checkbox.
  final bool? checked;
  final bool checkboxOnHover;
  final VoidCallback? onCheckedChanged;
  final VoidCallback? onLongPress;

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
      onLongPress: onLongPress,
      leading: _SelectableThumbnail(
        receipt: receipt,
        checked: checked,
        checkboxOnHover: checkboxOnHover,
        onChanged: onCheckedChanged,
      ),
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

/// The thumbnail, or a checkbox when selecting.
class _SelectableThumbnail extends StatefulWidget {
  const new({
    required this.receipt,
    required this.checked,
    required this.checkboxOnHover,
    required this.onChanged,
  });

  final Receipt receipt;
  final bool? checked;
  final bool checkboxOnHover;
  final VoidCallback? onChanged;

  @override
  State<_SelectableThumbnail> createState() => _SelectableThumbnailState();
}

class _SelectableThumbnailState extends State<_SelectableThumbnail> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final showBox =
        widget.checked != null || (widget.checkboxOnHover && _hovering);
    final child = showBox
        ? SizedBox.square(
            dimension: ReceiptThumbnail.size,
            child: Center(
              child: Checkbox(
                key: ValueKey('select-${widget.receipt.id}'),
                value: widget.checked ?? false,
                onChanged: widget.onChanged == null
                    ? null
                    : (_) => widget.onChanged!(),
              ),
            ),
          )
        : ReceiptThumbnail(receipt: widget.receipt);
    if (!widget.checkboxOnHover) return child;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: child,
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
          categoryDefIcon(
            ref.watch(categoryLookupProvider).byId(receipt.category),
          ),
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
