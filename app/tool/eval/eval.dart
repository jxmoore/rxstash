// Evaluation harness for receipt suggesters (#42). See README.md.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:rxstash/ai/heuristic_parser.dart';
import 'package:rxstash/ai/llm/llm_runtime.dart';
import 'package:rxstash/ai/llm/llm_suggester.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/ocr_json.dart';
import 'package:rxstash/ai/suggestion_service.dart';
import 'package:rxstash/ai/suggestions.dart';

/// Fields the harness scores, in report order.
const List<String> evalFields = [
  'serviceDate',
  'provider',
  'description',
  'amountCents',
  'categoryId',
];

/// The values a case should produce; null fields are not scored.
class ExpectedFields {
  const new({
    this.serviceDate,
    this.provider,
    this.description,
    this.amountCents,
    this.categoryId,
  });

  factory fromJson(Map<String, Object?> json) => ExpectedFields(
    serviceDate: json['serviceDate'] == null
        ? null
        : DateTime.parse(json['serviceDate']! as String),
    provider: json['provider'] as String?,
    description: json['description'] as String?,
    amountCents: (json['amountCents'] as num?)?.toInt(),
    categoryId: json['categoryId'] as String?,
  );

  final DateTime? serviceDate;
  final String? provider;
  final String? description;
  final int? amountCents;
  final String? categoryId;
}

/// One receipt: cached OCR plus what the suggester should find.
class EvalCase {
  const new({required this.name, required this.ocr, required this.expected});

  final String name;
  final OcrResult ocr;
  final ExpectedFields expected;
}

/// Loads every `<name>.ocr.json` in [dir] with its `<name>.expected.json`
/// (cases without an expected file are skipped), sorted by name.
List<EvalCase> loadCases(Directory dir) {
  if (!dir.existsSync()) return const [];
  final cases = <EvalCase>[];
  final ocrFiles =
      dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.ocr.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final f in ocrFiles) {
    final base = p.basename(f.path);
    final name = base.substring(0, base.length - '.ocr.json'.length);
    final expectedFile = File(p.join(dir.path, '$name.expected.json'));
    if (!expectedFile.existsSync()) continue;
    cases.add(
      EvalCase(
        name: name,
        ocr: decodeOcrResult(f.readAsStringSync()),
        expected: ExpectedFields.fromJson(
          (jsonDecode(expectedFile.readAsStringSync()) as Map)
              .cast<String, Object?>(),
        ),
      ),
    );
  }
  return cases;
}

/// Names [EvalSuggesters.byName] accepts.
const List<String> suggesterNames = ['heuristic', 'llm', 'merged'];

/// The suggester called [name] (`heuristic`; `llm` and `merged` need
/// [llmRuntime], see [EvalSuggesters]).
Suggester suggesterByName(
  String name, {
  DateTime Function()? clock,
  LlmRuntime? llmRuntime,
  String modelId = 'local',
}) => EvalSuggesters(
  clock: clock,
  llmRuntime: llmRuntime,
  modelId: modelId,
).byName(name);

/// Builds the suggesters an eval run names:
///
/// * `heuristic`: the rule-based parser.
/// * `llm`: the local model alone ([LlmSuggester] on [llmRuntime]).
/// * `merged`: what the app shows, the parser's result merged with the
///   model's as `SuggestionService` does (the parser's result stands when
///   the model fails).
///
/// `llm` and `merged` from one instance share the model's answer for each
/// case, so the model runs once per case even when both are scored.
class EvalSuggesters {
  new({this.clock, this.llmRuntime, this.modelId = 'local'});

  final DateTime Function()? clock;
  final LlmRuntime? llmRuntime;
  final String modelId;

  late final MemoSuggester _llm = MemoSuggester(
    LlmSuggester(
      runtime:
          llmRuntime ??
          (throw ArgumentError(
            'The llm and merged suggesters need a model; set EVAL_MODEL.',
          )),
      modelId: modelId,
      clock: clock,
    ),
  );

  Suggester byName(String name) => switch (name) {
    'heuristic' => HeuristicSuggester(clock: clock),
    'llm' => _llm,
    'merged' => MergedSuggester(HeuristicSuggester(clock: clock), _llm),
    _ => throw ArgumentError.value(name, 'suggester', 'unknown suggester'),
  };
}

/// A suggester that reports how long its work on a case took, when that
/// isn't simply the time `suggest` took (for example a cached answer).
abstract interface class ReportsLatency {
  Duration? latencyOf(OcrResult ocr);
}

/// Runs [inner] once per [OcrResult] and replays the answer (or error)
/// after that, remembering how long the first run took.
class MemoSuggester implements Suggester, ReportsLatency {
  new(this.inner);

  final Suggester inner;
  final Map<OcrResult, Future<ReceiptSuggestions>> _results = Map.identity();
  final Map<OcrResult, Duration> _latency = Map.identity();

  @override
  Future<ReceiptSuggestions> suggest(OcrResult ocr) =>
      _results.putIfAbsent(ocr, () async {
        final watch = Stopwatch()..start();
        try {
          return await inner.suggest(ocr);
        } finally {
          _latency[ocr] = watch.elapsed;
        }
      });

  @override
  Duration? latencyOf(OcrResult ocr) => _latency[ocr];
}

/// `fast` merged with [slow] exactly as the app's `SuggestionService`
/// does, without its timeouts (latency is reported instead).
class MergedSuggester implements Suggester, ReportsLatency {
  new(Suggester fast, this.slow)
    : _service = SuggestionService(
        const UnavailableOcrEngine(),
        suggesters: [fast],
        slowSuggesters: [slow],
        timeout: const Duration(hours: 1),
        slowTimeout: const Duration(hours: 1),
      );

  final Suggester slow;
  final SuggestionService _service;

  @override
  Future<ReceiptSuggestions> suggest(OcrResult ocr) =>
      _service.suggestFromOcr(ocr);

  @override
  Duration? latencyOf(OcrResult ocr) =>
      slow is ReportsLatency ? (slow as ReportsLatency).latencyOf(ocr) : null;
}

const Set<String> _stopWords = {'and', 'the', 'of', 'a', 'an', 'for', 'with'};

Set<String> _tokens(String s) => {
  for (final t in s.toLowerCase().split(RegExp('[^a-z0-9]+')))
    if (t.isNotEmpty && !_stopWords.contains(t)) _singular(t),
};

String _singular(String t) =>
    t.length > 3 && t.endsWith('s') ? t.substring(0, t.length - 1) : t;

/// Share of [expected]'s words found in [actual] (0..1).
double descriptionOverlap(String expected, String? actual) {
  final want = _tokens(expected);
  if (want.isEmpty) return 1;
  final got = _tokens(actual ?? '');
  return want.where(got.contains).length / want.length;
}

/// Description counts as correct at this overlap or above.
const double descriptionThreshold = 0.5;

/// Case-insensitive equality, or either one containing the other.
bool providerMatches(String expected, String? actual) {
  if (actual == null) return false;
  final e = expected.toLowerCase().trim();
  final a = actual.toLowerCase().trim();
  return a.isNotEmpty && (e == a || e.contains(a) || a.contains(e));
}

String _day(DateTime d) => d.toIso8601String().substring(0, 10);

/// Correct/total counts for one field.
class FieldScore {
  int correct = 0;
  int total = 0;

  double get accuracy => total == 0 ? 0 : correct / total;

  Map<String, Object?> toJson() => {
    'correct': correct,
    'total': total,
    'accuracy': double.parse(accuracy.toStringAsFixed(3)),
  };
}

/// What the suggester produced for one case, and what it missed.
class CaseResult {
  const new({
    required this.name,
    required this.suggestions,
    required this.misses,
    this.latency = Duration.zero,
    this.error,
  });

  final String name;
  final ReceiptSuggestions suggestions;

  /// How long the suggester took on this case.
  final Duration latency;

  /// What the suggester threw, if it failed (then [suggestions] is empty).
  final String? error;

  /// Field → "expected X, got Y".
  final Map<String, String> misses;

  Map<String, Object?> toJson() => {
    'name': name,
    'latencyMs': latency.inMilliseconds,
    'error': ?error,
    'suggested': {
      'serviceDate': suggestions.serviceDate == null
          ? null
          : _day(suggestions.serviceDate!.value),
      'provider': suggestions.provider?.value,
      'description': suggestions.description?.value,
      'amountCents': suggestions.amountCents?.value,
      'categoryId': suggestions.categoryId?.value,
    },
    'misses': misses,
  };
}

/// The outcome of one eval run.
class EvalReport {
  new({required this.suggester, required this.cases, required this.fields});

  final String suggester;
  final List<CaseResult> cases;
  final Map<String, FieldScore> fields;

  /// Per-case latencies, sorted, in milliseconds.
  List<int> get _latenciesMs =>
      [for (final c in cases) c.latency.inMilliseconds]..sort();

  double get meanLatencyMs {
    final l = _latenciesMs;
    return l.isEmpty ? 0 : l.reduce((a, b) => a + b) / l.length;
  }

  /// Nearest-rank percentile ([q] in 0..1) of the per-case latencies.
  int latencyPercentileMs(double q) {
    final l = _latenciesMs;
    if (l.isEmpty) return 0;
    final rank = (q * l.length).ceil().clamp(1, l.length);
    return l[rank - 1];
  }

  int get errorCount => cases.where((c) => c.error != null).length;

  Map<String, Object?> toJson() => {
    'suggester': suggester,
    'caseCount': cases.length,
    'errors': errorCount,
    'latencyMs': {
      'mean': meanLatencyMs.round(),
      'p90': latencyPercentileMs(0.9),
      'max': latencyPercentileMs(1),
    },
    'fields': {for (final e in fields.entries) e.key: e.value.toJson()},
    'cases': [for (final c in cases) c.toJson()],
  };

  /// Human-readable summary: per-field accuracy, then per-case misses.
  String format() {
    final b = StringBuffer()
      ..writeln('Suggester: $suggester, ${cases.length} cases')
      ..writeln();
    for (final f in evalFields) {
      final s = fields[f]!;
      final pct = (s.accuracy * 100).toStringAsFixed(0);
      b.writeln('  ${f.padRight(12)} ${s.correct}/${s.total}  ($pct%)');
    }
    b
      ..writeln()
      ..writeln(
        'Latency per receipt: mean ${meanLatencyMs.round()} ms, '
        'p90 ${latencyPercentileMs(0.9)} ms, '
        'max ${latencyPercentileMs(1)} ms',
      );
    final failed = cases.where((c) => c.error != null).toList();
    if (failed.isNotEmpty) {
      b.writeln('Errors (${failed.length}):');
      for (final c in failed) {
        b.writeln('  ${c.name}: ${c.error}');
      }
    }
    final missed = cases.where((c) => c.misses.isNotEmpty).toList();
    b.writeln();
    if (missed.isEmpty) {
      b.writeln('No misses.');
    } else {
      b.writeln('Misses:');
      for (final c in missed) {
        b.writeln('  ${c.name}');
        for (final m in c.misses.entries) {
          b.writeln('    ${m.key}: ${m.value}');
        }
      }
    }
    return b.toString();
  }
}

/// Runs [suggester] on every case and scores each field.
Future<EvalReport> runEval(
  List<EvalCase> cases,
  Suggester suggester, {
  String suggesterName = 'heuristic',
}) async {
  final fields = {for (final f in evalFields) f: FieldScore()};
  final results = <CaseResult>[];
  for (final c in cases) {
    final watch = Stopwatch()..start();
    var s = ReceiptSuggestions.empty;
    String? error;
    try {
      s = await suggester.suggest(c.ocr);
    } on Object catch (e) {
      error = '$e';
    }
    final latency = suggester is ReportsLatency
        ? (suggester as ReportsLatency).latencyOf(c.ocr) ?? watch.elapsed
        : watch.elapsed;
    final misses = <String, String>{};
    void score(String field, bool ok, Object? want, Object? got) {
      fields[field]!.total++;
      if (ok) {
        fields[field]!.correct++;
      } else {
        misses[field] = 'expected $want, got $got';
      }
    }

    final e = c.expected;
    if (e.serviceDate != null) {
      final got = s.serviceDate?.value;
      score(
        'serviceDate',
        got != null && _day(got) == _day(e.serviceDate!),
        _day(e.serviceDate!),
        got == null ? null : _day(got),
      );
    }
    if (e.provider != null) {
      final got = s.provider?.value;
      score('provider', providerMatches(e.provider!, got), e.provider, got);
    }
    if (e.description != null) {
      final got = s.description?.value;
      final overlap = descriptionOverlap(e.description!, got);
      score(
        'description',
        overlap >= descriptionThreshold,
        '"${e.description}"',
        '"$got" (overlap ${overlap.toStringAsFixed(2)})',
      );
    }
    if (e.amountCents != null) {
      final got = s.amountCents?.value;
      score('amountCents', got == e.amountCents, e.amountCents, got);
    }
    if (e.categoryId != null) {
      final got = s.categoryId?.value;
      score('categoryId', got == e.categoryId, e.categoryId, got);
    }
    results.add(
      CaseResult(
        name: c.name,
        suggestions: s,
        misses: misses,
        latency: latency,
        error: error,
      ),
    );
  }
  return EvalReport(suggester: suggesterName, cases: results, fields: fields);
}

/// Writes [report] to `<dir>/<timestamp>.json` and returns the file.
File writeReport(EvalReport report, Directory dir, {DateTime? now}) {
  dir.createSync(recursive: true);
  final stamp = (now ?? DateTime.now()).toIso8601String().replaceAll(
    RegExp('[:.]'),
    '-',
  );
  final file = File(p.join(dir.path, '$stamp.json'))
    ..writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(report.toJson())}\n',
    );
  return file;
}
