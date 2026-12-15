/// Rules for turning typed text into receipt tags.
library;

/// Longest tag kept; longer input is cut to this length.
const int maxTagLength = 40;

/// Normalizes one typed tag: trims it, drops leading `#`, collapses inner
/// whitespace to single spaces and lowercases it, so "  #Kids  Dental "
/// becomes "kids dental". Returns null if nothing is left.
String? normalizeTag(String raw) {
  var tag = raw.trim();
  while (tag.startsWith('#')) {
    tag = tag.substring(1);
  }
  tag = tag.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
  if (tag.isEmpty) return null;
  if (tag.length > maxTagLength) {
    tag = tag.substring(0, maxTagLength).trimRight();
  }
  return tag;
}

/// Returns [current] plus every tag in [raw] (split on commas and line
/// breaks), normalized, skipping empties and tags already present.
List<String> addTags(List<String> current, String raw) {
  final result = [...current];
  for (final part in raw.split(RegExp('[,\n]'))) {
    final tag = normalizeTag(part);
    if (tag != null && !result.contains(tag)) result.add(tag);
  }
  return result;
}

/// Splits text typed in the tag field at its last comma: the part before
/// holds finished tags, the part after is still being typed.
///
/// `"kids, dental, or"` -> `("kids, dental", "or")`. Without a comma the
/// finished part is empty.
(String finished, String pending) splitTagInput(String text) {
  final comma = text.lastIndexOf(',');
  if (comma < 0) return ('', text);
  return (text.substring(0, comma), text.substring(comma + 1).trimLeft());
}

/// Suggestions for the tag field: [known] tags containing [query]
/// (case-insensitive) that aren't in [current], prefix matches first.
List<String> tagSuggestions(
  Iterable<String> known,
  String query, {
  List<String> current = const [],
  int limit = 8,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  final matches = [
    for (final tag in known)
      if (!current.contains(tag) && tag.toLowerCase().contains(q)) tag,
  ];
  final prefix = matches.where((t) => t.toLowerCase().startsWith(q));
  final rest = matches.where((t) => !t.toLowerCase().startsWith(q));
  return [...prefix, ...rest].take(limit).toList();
}
