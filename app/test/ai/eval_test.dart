import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/ai/heuristic_parser.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestions.dart';

import '../../tool/eval/eval.dart';
import '../test_temp.dart';

void main() {
  final fixtures = Directory('test/ai/fixtures');

  test('loads all six synthetic fixtures', () {
    final cases = loadCases(fixtures);
    expect(cases.map((c) => c.name), [
      'cvs_rx_label',
      'dentist_invoice',
      'eob',
      'noisy_receipt',
      'optical_store',
      'walgreens_otc',
    ]);
    expect(cases.every((c) => c.ocr.lines.isNotEmpty), isTrue);
  });

  test('heuristic suggester scores well on the fixtures', () async {
    final report = await runEval(
      loadCases(fixtures),
      HeuristicSuggester(clock: () => DateTime(2026, 12, 15)),
    );
    final f = report.fields;
    expect(f['amountCents']!.total, 6);
    expect(f['amountCents']!.correct, greaterThanOrEqualTo(5));
    expect(f['serviceDate']!.correct, greaterThanOrEqualTo(5));
    expect(f['provider']!.correct, greaterThanOrEqualTo(5));
    expect(f['categoryId']!.correct, greaterThanOrEqualTo(5));
    expect(f['description']!.correct, greaterThanOrEqualTo(4));
    expect(report.format(), contains('amountCents'));
  });

  test('writes a summary JSON and reports misses', () async {
    final dir = tempDir('eval_results');
    addTearDown(() => deleteTempDir(dir));
    final cases = loadCases(fixtures);
    final report = await runEval(cases, _Wrong(), suggesterName: 'wrong');
    expect(report.cases.every((c) => c.misses.isNotEmpty), isTrue);
    expect(report.format(), contains('Misses:'));
    final file = writeReport(report, dir, now: DateTime(2026, 12, 15, 9));
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    expect(json['suggester'], 'wrong');
    expect(json['caseCount'], 6);
    final fields = json['fields']! as Map<String, Object?>;
    expect((fields['amountCents']! as Map)['correct'], 0);
  });

  test('cases without expected values are skipped; missing dir is empty', () {
    final dir = tempDir('eval_cases');
    addTearDown(() => deleteTempDir(dir));
    File('${dir.path}/lonely.ocr.json').writeAsStringSync('{"lines": []}');
    expect(loadCases(dir), isEmpty);
    expect(loadCases(Directory('${dir.path}/nope')), isEmpty);
  });

  test('suggesterByName', () {
    expect(suggesterByName('heuristic'), isA<HeuristicSuggester>());
    expect(() => suggesterByName('nope'), throwsArgumentError);
  });

  test('provider matching', () {
    expect(providerMatches('CVS Pharmacy', 'cvs pharmacy'), isTrue);
    expect(providerMatches('CVS Pharmacy', 'CVS'), isTrue);
    expect(providerMatches('Walgreens', 'Walgreens #123'), isTrue);
    expect(providerMatches('Walgreens', 'CVS'), isFalse);
    expect(providerMatches('Walgreens', null), isFalse);
    expect(providerMatches('Walgreens', ''), isFalse);
  });

  test('description overlap', () {
    expect(
      descriptionOverlap('Office visit and lab work', 'Office visit'),
      0.5,
    );
    expect(descriptionOverlap('Frames and lenses', 'Frame, lens, lenses'), 1);
    expect(descriptionOverlap('Cleaning', null), 0);
    expect(descriptionOverlap('', 'x'), 1);
  });
}

class _Wrong extends HeuristicSuggester {
  @override
  Future<ReceiptSuggestions> suggest(OcrResult ocr) async =>
      const ReceiptSuggestions(
        amountCents: FieldSuggestion(
          value: 1,
          confidence: 1,
          source: SuggestionSource.heuristic,
        ),
      );
}
