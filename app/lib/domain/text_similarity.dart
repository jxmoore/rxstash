import 'dart:math' as math;

final RegExp _punctuation = RegExp(r'[^\p{L}\p{N}\s]', unicode: true);
final RegExp _spaces = RegExp(r'\s+');

/// [name] lowercased, with punctuation removed and whitespace collapsed,
/// so `"Walgreens #1234"` and `"walgreens 1234"` compare equal.
String normalizeName(String name) => name
    .toLowerCase()
    .replaceAll(_punctuation, '')
    .replaceAll(_spaces, ' ')
    .trim();

/// Levenshtein edit distance between [a] and [b] (by UTF-16 code unit).
int levenshtein(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var previous = List<int>.generate(b.length + 1, (j) => j);
  var current = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    current[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      current[j] = math.min(
        math.min(current[j - 1] + 1, previous[j] + 1),
        previous[j - 1] + cost,
      );
    }
    final swap = previous;
    previous = current;
    current = swap;
  }
  return previous[b.length];
}

/// Similarity of two names in [0, 1]: 1 − normalized Levenshtein distance
/// of their [normalizeName] forms. Two blank names score 0.
double nameSimilarity(String a, String b) {
  final x = normalizeName(a);
  final y = normalizeName(b);
  if (x.isEmpty || y.isEmpty) return 0;
  final longest = math.max(x.length, y.length);
  return 1 - levenshtein(x, y) / longest;
}
