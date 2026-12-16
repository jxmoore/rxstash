import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/data/duplicate_matcher.dart';
import 'package:rxstash/features/receipts/list/receipt_list_tile.dart';

/// Tag that marks a receipt as checked and not a duplicate (#56). The
/// detail screen's duplicate banner skips receipts that have it, both as
/// the receipt shown and as a match. A tag (rather than a note or a new
/// column) is visible, filterable, syncs with the receipt and can be
/// removed in the tag field to get the warning back.
const String notDuplicateTag = 'not-duplicate';

/// What the user chose in the duplicate dialog.
sealed class DuplicateChoice {
  const new();
}

/// Keep the new receipt.
final class SaveAnyway extends DuplicateChoice {
  const new();
}

/// Throw the new receipt away and open [receiptId] instead.
final class OpenExisting extends DuplicateChoice {
  const new(this.receiptId);

  final String receiptId;
}

/// Go back to the form.
final class CancelSave extends DuplicateChoice {
  const new();
}

/// Lists [matches] for a receipt being saved and asks what to do (#56).
/// [continueLabel] names the "keep it" button ("Save anyway" by default);
/// [showCancel] adds a Cancel button. Dismissing the dialog cancels.
Future<DuplicateChoice> showDuplicateDialog(
  BuildContext context,
  List<DuplicateMatch> matches, {
  String continueLabel = 'Save anyway',
  bool showCancel = true,
}) async {
  final choice = await showDialog<DuplicateChoice>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.content_copy_outlined),
      title: const Text('Possible duplicate'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                matches.length == 1
                    ? 'This looks like a receipt you already have:'
                    : 'This looks like ${matches.length} receipts you '
                          'already have:',
              ),
              const SizedBox(height: 8),
              for (final m in matches)
                DuplicateMatchTile(
                  match: m,
                  onTap: () =>
                      Navigator.of(context).pop(OpenExisting(m.receipt.id)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (showCancel)
          TextButton(
            onPressed: () => Navigator.of(context).pop(const CancelSave()),
            child: const Text('Cancel'),
          ),
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(OpenExisting(matches.first.receipt.id)),
          child: const Text('Open existing'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(const SaveAnyway()),
          child: Text(continueLabel),
        ),
      ],
    ),
  );
  return choice ?? const CancelSave();
}

/// A possible duplicate: thumbnail, provider, date, amount and why it
/// matched.
class DuplicateMatchTile extends StatelessWidget {
  const new({required this.match, required this.onTap, super.key});

  final DuplicateMatch match;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = match.receipt;
    final theme = Theme.of(context);
    return ListTile(
      key: ValueKey('duplicate-${r.id}'),
      contentPadding: EdgeInsets.zero,
      onTap: onTap,
      leading: ReceiptThumbnail(receipt: r),
      title: Text(
        r.provider.isEmpty ? 'Unknown provider' : r.provider,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${DateFormat.yMMMd().format(r.serviceDate)}\n'
        '${[for (final reason in match.reasons) reason.label].join(' · ')}',
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: true,
      trailing: MoneyText(
        r.amountCents,
        currency: r.currency,
        style: theme.textTheme.titleSmall,
      ),
    );
  }
}
