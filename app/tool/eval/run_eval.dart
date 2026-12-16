// Runs the receipt-suggestion eval (#42). See README.md.
//
// lib/ai depends on Flutter (Riverpod), so this runs under `flutter test`
// rather than `dart run`:
//
//   flutter test tool/eval/run_eval.dart \
//     --dart-define=EVAL_SUGGESTER=heuristic \
//     --dart-define=EVAL_CASES=test/ai/fixtures
//
// Options (all optional, also read from environment variables):
//   EVAL_SUGGESTER  heuristic (default)
//   EVAL_CASES      folder of cases (default eval_data/receipts)
//   EVAL_RESULTS    where the summary JSON goes (default eval_data/results)
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'eval.dart';

String _option(String name, String fallback) {
  final defined = switch (name) {
    'EVAL_SUGGESTER' => const String.fromEnvironment('EVAL_SUGGESTER'),
    'EVAL_CASES' => const String.fromEnvironment('EVAL_CASES'),
    'EVAL_RESULTS' => const String.fromEnvironment('EVAL_RESULTS'),
    _ => '',
  };
  if (defined.isNotEmpty) return defined;
  final env = Platform.environment[name];
  return env == null || env.isEmpty ? fallback : env;
}

void main() {
  test('receipt suggestion eval', () async {
    final suggesterName = _option('EVAL_SUGGESTER', 'heuristic');
    final casesDir = Directory(_option('EVAL_CASES', 'eval_data/receipts'));
    final resultsDir = Directory(_option('EVAL_RESULTS', 'eval_data/results'));

    final cases = loadCases(casesDir);
    if (cases.isEmpty) {
      stdout.writeln(
        'No cases with .ocr.json and .expected.json in ${casesDir.path}. '
        'See tool/eval/README.md.',
      );
      return;
    }
    final report = await runEval(
      cases,
      suggesterByName(suggesterName),
      suggesterName: suggesterName,
    );
    final file = writeReport(report, resultsDir);
    stdout
      ..writeln()
      ..writeln(report.format())
      ..writeln('Summary written to ${file.path}');
  });
}
