import 'dart:convert';
import 'dart:math' as math;

import 'package:rxstash/ai/heuristic_parser.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestions.dart';

/// Prompt, output schema and reply parsing for the local LLM (#45).

/// Instructions for the model. Short on purpose: every prompt token costs
/// time on a phone CPU.
const String receiptSystemPrompt = '''
You read OCR text from US medical receipts, pharmacy labels, invoices and insurance EOBs for an HSA expense log, and reply with JSON.
- serviceDate: when the care was given or the purchase made (YYYY-MM-DD). Prefer date of service, visit date or date filled; never a statement, print, due, refill or discard date.
- provider: who gave the care or sold the item (pharmacy, clinic, practice, store), not the insurer or the patient.
- description: what was bought or done, at most 8 words.
- amount: what the patient paid or owes, in dollars: patient responsibility, copay, balance due, amount paid. Not total charges, plan paid or insurance adjustments.
- category: medical, dental, vision, pharmacy (prescriptions), otc (over-the-counter items), mental_health or other.
Copy values from the text. Use null when a value is not there.''';

/// Longest provider name the grammar allows (and the parser keeps).
const int maxProviderLength = 60;

/// Longest description the grammar allows (and the parser keeps).
const int maxDescriptionLength = 80;

/// The JSON the model must produce. llamadart turns it into a llama.cpp
/// grammar, so the reply always has exactly these keys in this order; the
/// length limits also bound how many tokens a reply can take.
final Map<String, Object?> receiptJsonSchema = {
  'type': 'object',
  'properties': {
    'serviceDate': {
      'anyOf': [
        {'type': 'string', 'format': 'date'},
        {'type': 'null'},
      ],
    },
    'provider': {
      'anyOf': [
        {'type': 'string', 'maxLength': maxProviderLength},
        {'type': 'null'},
      ],
    },
    'description': {
      'anyOf': [
        {'type': 'string', 'maxLength': maxDescriptionLength},
        {'type': 'null'},
      ],
    },
    'amount': {
      'anyOf': [
        {'type': 'number'},
        {'type': 'null'},
      ],
    },
    'category': {
      'enum': [...defaultCategoryIds, null],
    },
  },
  'required': ['serviceDate', 'provider', 'description', 'amount', 'category'],
  'additionalProperties': false,
};

/// Most characters of receipt text put in the prompt (about 600 tokens).
const int defaultPromptCharBudget = 2000;

/// Rows always kept from the top (provider, address, dates).
const int _headRows = 14;

/// Longest row kept; longer rows (OCR junk, fine print) are cut.
const int _maxRowLength = 120;

/// Rows worth keeping in a long receipt: totals, what the patient owes,
/// dates of service.
final RegExp _keyRow = RegExp(
  r'TOTAL|BALANCE|\bDUE\b|RESPONSIB|\bPAID\b|PAYMENT|CO-?PAY|COINS|'
  r'DEDUCTIBLE|AMOUNT|\bAMT\b|SERVICE|VISIT|FILLED|\bDOS\b|PATIENT',
  caseSensitive: false,
);

/// The receipt text for the prompt: one row per printed line (OCR lines on
/// the same row joined), whitespace collapsed. When it's over [charBudget],
/// keeps the top rows, rows that look like totals or service dates (with
/// their neighbors), and as many rows from the bottom as fit, marking gaps
/// with `...`.
String receiptPromptText(
  OcrResult ocr, {
  int charBudget = defaultPromptCharBudget,
}) {
  final rows = _rows(ocr);
  final total = rows.fold<int>(0, (n, r) => n + r.length + 1);
  if (total <= charBudget) return rows.join('\n');

  final keep = <int>{};
  var used = 0;
  bool take(int i) {
    if (i < 0 || i >= rows.length || keep.contains(i)) return true;
    final cost = rows[i].length + 1;
    if (used + cost > charBudget) return false;
    keep.add(i);
    used += cost;
    return true;
  }

  for (var i = 0; i < math.min(_headRows, rows.length); i++) {
    if (!take(i)) break;
  }
  for (var i = rows.length - 1; i >= 0; i--) {
    if (_keyRow.hasMatch(rows[i])) {
      take(i);
      take(i + 1);
    }
  }
  for (var i = rows.length - 1; i >= 0; i--) {
    if (!take(i)) break;
  }

  final out = <String>[];
  var last = -1;
  for (final i in keep.toList()..sort()) {
    if (i != last + 1) out.add('...');
    out.add(rows[i]);
    last = i;
  }
  if (last != rows.length - 1) out.add('...');
  return out.join('\n');
}

List<String> _rows(OcrResult ocr) {
  final rows = <String>[];
  OcrLine? rowStart;
  final current = <String>[];
  void flush() {
    if (current.isEmpty) return;
    var row = current.join('  ');
    if (row.length > _maxRowLength) row = row.substring(0, _maxRowLength);
    rows.add(row);
    current.clear();
  }

  for (final line in ocr.lines) {
    final text = line.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) continue;
    final start = rowStart;
    if (start == null || !_sameRow(start, line)) {
      flush();
      rowStart = line;
    }
    current.add(text);
  }
  flush();
  return rows;
}

bool _sameRow(OcrLine a, OcrLine b) {
  final ca = a.top + a.height / 2;
  final cb = b.top + b.height / 2;
  final h = (a.height + b.height) / 2;
  return b.left > a.left && (ca - cb).abs() <= h / 2;
}

/// The user message: the receipt text, delimited.
String receiptUserPrompt(
  OcrResult ocr, {
  int charBudget = defaultPromptCharBudget,
}) =>
    'Receipt text (OCR, may have errors):\n"""\n'
    '${receiptPromptText(ocr, charBudget: charBudget)}\n"""';

// ---------------------------------------------------------------------------
// Parsing
// ---------------------------------------------------------------------------

/// Confidence for a value found verbatim in the OCR text.
const double groundedConfidence = 0.8;

/// Confidence for a value the model produced that isn't in the text.
const double ungroundedConfidence = 0.3;

/// Default confidence for judgement fields (category).
const double defaultLlmConfidence = 0.75;

/// Largest amount accepted, like the rule-based parser ($100,000).
const int maxAmountCents = 10000000;

/// Turns the model's [reply] into suggestions, checking each value against
/// [ocr]: impossible dates, negative or huge amounts and unknown categories
/// are dropped, and amounts, dates and providers that don't appear in the
/// text (the model made them up) get a low confidence.
///
/// Throws [FormatException] when [reply] isn't a JSON object.
ReceiptSuggestions parseReceiptReply(
  String reply,
  OcrResult ocr, {
  required String modelId,
  DateTime? now,
}) {
  final json = _decodeObject(reply);
  final today = now ?? DateTime.now();
  return ReceiptSuggestions(
    serviceDate: _serviceDate(json['serviceDate'], ocr, today),
    provider: _provider(json['provider'], ocr),
    description: _description(json['description'], ocr),
    amountCents: _amount(json['amount'], ocr),
    categoryId: _category(json['category']),
    llmModelId: modelId,
  );
}

Map<String, Object?> _decodeObject(String reply) {
  var text = reply.trim();
  // Tolerate a code fence or chatter around the object.
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start < 0 || end < start) {
    throw FormatException('No JSON object in the model reply', reply);
  }
  text = text.substring(start, end + 1);
  final decoded = jsonDecode(text);
  if (decoded is! Map) {
    throw FormatException('Model reply is not a JSON object', reply);
  }
  return decoded.cast<String, Object?>();
}

const SuggestionSource _src = SuggestionSource.llm;

final RegExp _isoDay = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

FieldSuggestion<DateTime>? _serviceDate(
  Object? value,
  OcrResult ocr,
  DateTime now,
) {
  if (value is! String) return null;
  final m = _isoDay.firstMatch(value.trim());
  if (m == null) return null;
  final y = int.parse(m[1]!);
  final mo = int.parse(m[2]!);
  final d = int.parse(m[3]!);
  if (y < 2000 || mo < 1 || mo > 12 || d < 1) return null;
  final date = DateTime(y, mo, d);
  // DateTime rolls Feb 30 over into March: reject it.
  if (date.month != mo || date.day != d) return null;
  final today = DateTime(now.year, now.month, now.day);
  if (date.isAfter(today.add(const Duration(days: 1)))) return null;

  for (final line in ocr.lines) {
    for (final found in findDates(line.text)) {
      if (found.date == date) {
        return FieldSuggestion(
          value: date,
          confidence: groundedConfidence,
          source: _src,
          evidence: line,
        );
      }
    }
  }
  return FieldSuggestion(
    value: date,
    confidence: ungroundedConfidence,
    source: _src,
  );
}

FieldSuggestion<int>? _amount(Object? value, OcrResult ocr) {
  if (value is! num || !value.isFinite) return null;
  // Via tenths of a cent, so 1234.565 (stored as 1234.56499...) rounds up.
  final mills = (value * 1000).round();
  final cents = (mills + 5) ~/ 10;
  if (cents <= 0 || cents > maxAmountCents) return null;
  for (final line in ocr.lines) {
    for (final found in findAmounts(line.text)) {
      if (found.cents == cents) {
        return FieldSuggestion(
          value: cents,
          confidence: groundedConfidence,
          source: _src,
          evidence: line,
        );
      }
    }
  }
  return FieldSuggestion(
    value: cents,
    confidence: ungroundedConfidence,
    source: _src,
  );
}

/// Placeholders small models write instead of null.
const Set<String> _nullish = {
  'null',
  'none',
  'n/a',
  'na',
  'unknown',
  'not found',
  'not available',
  '',
};

String? _cleanText(Object? value, int maxLength) {
  if (value is! String) return null;
  var s = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (_nullish.contains(s.toLowerCase())) return null;
  if (s.length > maxLength) s = s.substring(0, maxLength).trim();
  return s.isEmpty ? null : s;
}

String _letters(String s) =>
    s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

Set<String> _words(String s) => {
  for (final w in s.toLowerCase().split(RegExp('[^a-z0-9]+')))
    if (w.length > 1) w,
};

/// Share of [value]'s words that appear in [text]'s words (0..1).
double _wordOverlap(String value, Set<String> text) {
  final want = _words(value);
  if (want.isEmpty) return 0;
  return want.where(text.contains).length / want.length;
}

FieldSuggestion<String>? _provider(Object? value, OcrResult ocr) {
  final name = _cleanText(value, maxProviderLength);
  if (name == null) return null;
  final key = _letters(name);
  if (key.length < 2) return null;
  // OCR often drops or adds spaces ("QUICKCARE" vs "Quick Care").
  final text = _letters(ocr.text);
  final double conf;
  if (text.contains(key)) {
    conf = 0.75;
  } else if (_wordOverlap(name, _words(ocr.text)) >= 0.5) {
    conf = 0.6;
  } else {
    conf = 0.35;
  }
  return FieldSuggestion(value: name, confidence: conf, source: _src);
}

FieldSuggestion<String>? _description(Object? value, OcrResult ocr) {
  final desc = _cleanText(value, maxDescriptionLength);
  if (desc == null) return null;
  // A summary, so paraphrase is fine; but one with nothing from the text
  // is likely invented.
  final overlap = _wordOverlap(desc, _words(ocr.text));
  return FieldSuggestion(
    value: desc,
    confidence: overlap >= 0.3 ? 0.7 : 0.45,
    source: _src,
  );
}

FieldSuggestion<String>? _category(Object? value) {
  if (value is! String) return null;
  final id = value.trim().toLowerCase();
  if (!defaultCategoryIds.contains(id)) return null;
  return FieldSuggestion(
    value: id,
    confidence: defaultLlmConfidence,
    source: _src,
  );
}
