import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/features/receipts/edit/tag_normalization.dart';

void main() {
  group('normalizeTag', () {
    test('trims, lowercases and collapses spaces', () {
      expect(normalizeTag('  Kids   Dental '), 'kids dental');
    });

    test('drops leading #', () {
      expect(normalizeTag('##Rx'), 'rx');
    });

    test('empty or blank is null', () {
      expect(normalizeTag(''), isNull);
      expect(normalizeTag('   '), isNull);
      expect(normalizeTag('#'), isNull);
    });

    test('cuts long tags', () {
      expect(normalizeTag('a' * 100), 'a' * maxTagLength);
    });
  });

  group('addTags', () {
    test('splits on commas and skips duplicates and blanks', () {
      expect(addTags(['kids'], 'Kids, 2026,, prescription ,2026'), [
        'kids',
        '2026',
        'prescription',
      ]);
    });

    test('does not change the input list', () {
      final current = ['a'];
      addTags(current, 'b');
      expect(current, ['a']);
    });
  });

  group('splitTagInput', () {
    test('without a comma everything is pending', () {
      expect(splitTagInput('kid'), ('', 'kid'));
    });

    test('splits at the last comma', () {
      expect(splitTagInput('kids, dental, or'), ('kids, dental', 'or'));
      expect(splitTagInput('kids,'), ('kids', ''));
    });
  });

  group('tagSuggestions', () {
    const known = ['2026', 'dental', 'kids', 'prescription', 'rx refill'];

    test('nothing for an empty query', () {
      expect(tagSuggestions(known, ' '), isEmpty);
    });

    test('prefix matches first, then contains, minus current tags', () {
      expect(tagSuggestions(known, 'r'), ['rx refill', 'prescription']);
      expect(tagSuggestions(known, 'r', current: ['rx refill']), [
        'prescription',
      ]);
    });
  });
}
