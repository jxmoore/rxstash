import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/ai/heuristic_parser.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestions.dart';

import '../../tool/eval/eval.dart';
import '../test_temp.dart';
import 'llm/fake_llm.dart';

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
    // The model ones need a model.
    expect(() => suggesterByName('llm'), throwsArgumentError);
    expect(
      suggesterByName('merged', llmRuntime: FakeLlmRuntime()),
      isA<MergedSuggester>(),
    );
  });

  test('llm and merged share one model run per case', () async {
    final cases = loadCases(fixtures);
    // A model that gets every amount right and nothing else.
    final amounts = {
      for (final c in cases) c.ocr.text: c.expected.amountCents! / 100,
    };
    final runtime = FakeLlmRuntime(
      delay: const Duration(milliseconds: 5),
      reply: (user) {
        final amount = amounts.entries
            .firstWhere((e) => user.contains(e.key.split('\n').first))
            .value;
        return jsonEncode({'amount': amount});
      },
    );
    final suggesters = EvalSuggesters(
      llmRuntime: runtime,
      modelId: 'fake',
      clock: () => DateTime(2026, 12, 15),
    );

    final llm = await runEval(cases, suggesters.byName('llm'));
    final merged = await runEval(cases, suggesters.byName('merged'));

    expect(runtime.users, hasLength(cases.length));
    expect(llm.fields['amountCents']!.correct, cases.length);
    expect(llm.fields['provider']!.correct, 0);
    expect(llm.cases.first.suggestions.llmModelId, 'fake');
    // Merged keeps the heuristics' other fields.
    expect(merged.fields['provider']!.correct, greaterThanOrEqualTo(5));
    expect(merged.fields['amountCents']!.correct, cases.length);
    // Merged reports the model's time, not the cached replay's.
    for (var i = 0; i < cases.length; i++) {
      expect(merged.cases[i].latency, llm.cases[i].latency);
      expect(
        llm.cases[i].latency,
        greaterThanOrEqualTo(const Duration(milliseconds: 5)),
      );
    }
    expect(llm.meanLatencyMs, greaterThanOrEqualTo(5));
    expect(llm.format(), contains('Latency per receipt: mean'));
    expect(llm.toJson()['latencyMs'], containsPair('p90', isA<int>()));
  });

  test('a failing model is reported per case, not fatal', () async {
    final cases = loadCases(fixtures);
    final runtime = FakeLlmRuntime(reply: (_) => 'not json');
    final suggesters = EvalSuggesters(llmRuntime: runtime);
    final llm = await runEval(cases, suggesters.byName('llm'));
    expect(llm.errorCount, cases.length);
    expect(llm.cases.first.error, contains('FormatException'));
    expect(llm.format(), contains('Errors (6)'));
    // Merged falls back to the heuristics, like the app.
    final merged = await runEval(cases, suggesters.byName('merged'));
    expect(merged.errorCount, 0);
    expect(merged.fields['amountCents']!.correct, greaterThanOrEqualTo(5));
  });

  test('latency percentiles use nearest rank', () {
    final report = EvalReport(
      suggester: 'x',
      fields: const {},
      cases: [
        for (final ms in [30, 10, 20, 40, 50, 60, 70, 80, 90, 100])
          CaseResult(
            name: '$ms',
            suggestions: ReceiptSuggestions.empty,
            misses: const {},
            latency: Duration(milliseconds: ms),
          ),
      ],
    );
    expect(report.meanLatencyMs, 55);
    expect(report.latencyPercentileMs(0.9), 90);
    expect(report.latencyPercentileMs(0.5), 50);
    expect(report.latencyPercentileMs(1), 100);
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
