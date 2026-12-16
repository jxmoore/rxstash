import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/routes.dart';
import 'package:rxstash/data/duplicate_matcher.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/receipts/duplicates/duplicate_dialog.dart';

/// Receipts that may duplicate a saved receipt, for the detail banner.
/// Receipts tagged [notDuplicateTag] are never flagged nor listed.
/// Computed when the receipt is shown (and again when it changes).
final FutureProviderFamily<List<DuplicateMatch>, Receipt>
detailDuplicatesProvider = FutureProvider.autoDispose
    .family<List<DuplicateMatch>, Receipt>((ref, receipt) async {
      if (receipt.tags.contains(notDuplicateTag)) return const [];
      final matches = await ref
          .watch(receiptRepositoryProvider)
          .findDuplicateCandidates(receipt);
      return [
        for (final m in matches)
          if (!m.receipt.tags.contains(notDuplicateTag)) m,
      ];
    }, retry: (_, _) => null);

/// "Possible duplicate" banner on the receipt detail screen (#56): links
/// to the matches and offers "Not a duplicate", which tags the receipt
/// [notDuplicateTag].
class DuplicateBanner extends ConsumerWidget {
  const new({required this.receipt, super.key});

  final Receipt receipt;

  Future<void> _dismiss(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(receiptRepositoryProvider)
          .save(receipt.copyWith(tags: [...receipt.tags, notDuplicateTag]));
    } on Object {
      messenger.showSnackBar(
        const SnackBar(content: Text('Couldn’t update the receipt.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final matches =
        ref.watch(detailDuplicatesProvider(receipt)).value ??
        const <DuplicateMatch>[];
    if (matches.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        key: const Key('duplicate-banner'),
        color: colors.tertiaryContainer,
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.content_copy_outlined,
                    color: colors.onTertiaryContainer,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      matches.length == 1
                          ? 'Possible duplicate'
                          : 'Possible duplicate of ${matches.length} '
                                'receipts',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: colors.onTertiaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
              for (final m in matches)
                DuplicateMatchTile(
                  match: m,
                  onTap: () => context.go(Routes.receiptDetail(m.receipt.id)),
                ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => _dismiss(context, ref),
                  child: const Text('Not a duplicate'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
