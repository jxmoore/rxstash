import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_filter.dart';
import 'package:rxstash/domain/receipt.dart';

/// Every tag already used, for the tag field's suggestions.
final StreamProvider<List<String>> knownTagsProvider =
    StreamProvider.autoDispose<List<String>>(
      (ref) => ref.watch(receiptRepositoryProvider).watchAllTags(),
    );

/// Providers used on earlier receipts, most used first, for autocomplete.
final StreamProvider<List<String>> knownProvidersProvider =
    StreamProvider.autoDispose<List<String>>(
      (ref) => ref
          .watch(receiptRepositoryProvider)
          .watchReceipts(const ReceiptFilter())
          .map(distinctProviders),
    );

/// Distinct provider names in [receipts], most used first, then A to Z.
///
/// Names differing only in case or surrounding spaces count as one; the
/// most common spelling wins.
List<String> distinctProviders(List<Receipt> receipts) {
  final spellings = <String, Map<String, int>>{};
  for (final receipt in receipts) {
    final name = receipt.provider.trim();
    if (name.isEmpty) continue;
    final counts = spellings.putIfAbsent(name.toLowerCase(), () => {});
    counts[name] = (counts[name] ?? 0) + 1;
  }
  final entries =
      [
        for (final counts in spellings.values)
          (
            name: counts.entries
                .reduce((a, b) => b.value > a.value ? b : a)
                .key,
            uses: counts.values.fold(0, (a, b) => a + b),
          ),
      ]..sort((a, b) {
        final byUses = b.uses.compareTo(a.uses);
        if (byUses != 0) return byUses;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
  return [for (final e in entries) e.name];
}

/// [known] providers matching [query] (case-insensitive), prefix matches
/// first; nothing for an empty query or an exact match.
List<String> providerSuggestions(
  List<String> known,
  String query, {
  int limit = 6,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  if (known.any((p) => p.toLowerCase() == q)) return const [];
  final prefix = known.where((p) => p.toLowerCase().startsWith(q));
  final rest = known.where(
    (p) => !p.toLowerCase().startsWith(q) && p.toLowerCase().contains(q),
  );
  return [...prefix, ...rest].take(limit).toList();
}
