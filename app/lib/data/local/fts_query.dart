/// Splits free text into words the same way the FTS5 `unicode61`
/// tokenizer does (anything that is not a letter or digit separates words).
final RegExp _separators = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// Turns what the user typed into a safe FTS5 MATCH expression.
///
/// Every word becomes a quoted prefix term (`"amox"*`) and all words must
/// match, so `amox walg` finds "Amoxicillin" at "Walgreens". FTS syntax in
/// the input (quotes, `OR`, `NEAR`, `*`, `:`) is treated as plain text.
///
/// Returns null when [input] has no searchable words.
String? buildFtsMatchQuery(String input) {
  final words = input
      .split(_separators)
      .where((w) => w.isNotEmpty)
      .map((w) => '"$w"*');
  if (words.isEmpty) return null;
  return words.join(' ');
}
