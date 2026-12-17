// Runs the receipt-suggestion eval (#42, #45). See README.md.
//
// lib/ai depends on Flutter (Riverpod), so this runs under `flutter test`
// rather than `dart run`:
//
//   flutter test tool/eval/run_eval.dart \
//     --dart-define=EVAL_SUGGESTER=heuristic \
//     --dart-define=EVAL_CASES=test/ai/fixtures
//
//   flutter test tool/eval/run_eval.dart \
//     --dart-define=EVAL_SUGGESTER=heuristic,llm,merged \
//     --dart-define=EVAL_MODEL=C:\models\qwen2.5-1.5b-instruct-q4_k_m.gguf
//
// Options (all optional, also read from environment variables):
//   EVAL_SUGGESTER  comma-separated: heuristic (default), llm, merged
//   EVAL_MODEL      GGUF file for llm/merged (Windows: runs llama.cpp)
//   EVAL_CASES      folder of cases (default eval_data/receipts)
//   EVAL_RESULTS    where the summary JSON goes (default eval_data/results)
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/ai/llm/llamadart_runtime.dart';
import 'package:rxstash/ai/llm/llm_models.dart';
import 'package:rxstash/ai/llm/llm_runtime_host.dart';

import 'eval.dart';
import 'llama_cpp_host.dart';

String _option(String name, String fallback) {
  final defined = switch (name) {
    'EVAL_SUGGESTER' => const String.fromEnvironment('EVAL_SUGGESTER'),
    'EVAL_MODEL' => const String.fromEnvironment('EVAL_MODEL'),
    'EVAL_CASES' => const String.fromEnvironment('EVAL_CASES'),
    'EVAL_RESULTS' => const String.fromEnvironment('EVAL_RESULTS'),
    'EVAL_THREADS' => const String.fromEnvironment('EVAL_THREADS'),
    _ => '',
  };
  if (defined.isNotEmpty) return defined;
  final env = Platform.environment[name];
  return env == null || env.isEmpty ? fallback : env;
}

/// The catalog id for [path]'s file name, or the file name itself.
String _modelId(String path) {
  final file = p.basename(path).toLowerCase();
  for (final m in llmModels) {
    if (m.fileName.toLowerCase() == file) return m.id;
  }
  return p.basenameWithoutExtension(path);
}

void main() {
  test('receipt suggestion eval', () async {
    final names = _option(
      'EVAL_SUGGESTER',
      'heuristic',
    ).split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    final modelPath = _option('EVAL_MODEL', '');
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

    LlmRuntimeHost? host;
    int? threads;
    if (modelPath.isNotEmpty) {
      prepareLlamaCppForFlutterTest();
      threads = int.tryParse(_option('EVAL_THREADS', ''));
      host = LlmRuntimeHost(
        loader: LlamadartRuntimeLoader(threads: threads),
        modelPath: modelPath,
        idleTimeout: const Duration(hours: 1),
      );
      final watch = Stopwatch()..start();
      await host.warmUp();
      stdout.writeln(
        'Loaded $modelPath in ${watch.elapsedMilliseconds} ms '
        '(${threads ?? LlamadartRuntimeLoader.defaultThreads} threads).',
      );
    }
    try {
      final suggesters = EvalSuggesters(
        llmRuntime: host,
        modelId: modelPath.isEmpty ? 'local' : _modelId(modelPath),
      );
      for (final name in names) {
        final report = await runEval(
          cases,
          suggesters.byName(name),
          suggesterName: name,
        );
        final file = writeReport(report, resultsDir);
        stdout
          ..writeln()
          ..writeln(report.format())
          ..writeln('Summary written to ${file.path}');
      }
    } finally {
      await host?.dispose();
    }
  }, timeout: Timeout.none);
}
