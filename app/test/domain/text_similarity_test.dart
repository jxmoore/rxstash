import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/domain/text_similarity.dart';

void main() {
  test('normalizeName lowercases, strips punctuation, collapses spaces', () {
    expect(normalizeName('  Walgreens #1234 '), 'walgreens 1234');
    expect(normalizeName("Dr. O'Brien,  DDS"), 'dr obrien dds');
    expect(normalizeName('Café-Ünï'), 'caféünï');
  });

  test('levenshtein', () {
    expect(levenshtein('', ''), 0);
    expect(levenshtein('abc', ''), 3);
    expect(levenshtein('', 'ab'), 2);
    expect(levenshtein('kitten', 'sitting'), 3);
    expect(levenshtein('flaw', 'lawn'), 2);
    expect(levenshtein('same', 'same'), 0);
  });

  test('nameSimilarity', () {
    expect(nameSimilarity('Walgreens', 'WALGREENS.'), 1);
    expect(nameSimilarity('Walgreens', 'Walgreen'), closeTo(8 / 9, 1e-9));
    expect(nameSimilarity('CVS', 'Walgreens'), lessThan(0.3));
    expect(nameSimilarity('', ''), 0);
    expect(nameSimilarity('!!', 'x'), 0);
  });
}
