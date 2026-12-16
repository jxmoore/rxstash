// Evaluation harness for receipt suggesters (#42). See README.md.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:rxstash/ai/heuristic_parser.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/ocr_json.dart';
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

/// The suggester called [name] (`heuristic`; `llm` arrives in #45).
Suggester suggesterByName(String name, {DateTime Function()? clock}) =>
    switch (name) {
      'heuristic' => HeuristicSuggester(clock: clock),
      _ => throw ArgumentError.value(name, 'suggester', 'unknown suggester'),
    };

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
  });

  final String name;
  final ReceiptSuggestions suggestions;

  /// Field → "expected X, got Y".
  final Map<String, String> misses;

  Map<String, Object?> toJson() => {
    'name': name,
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

  Map<String, Object?> toJson() => {
    'suggester': suggester,
    'caseCount': cases.length,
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
    final s = await suggester.suggest(c.ocr);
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
    results.add(CaseResult(name: c.name, suggestions: s, misses: misses));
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
