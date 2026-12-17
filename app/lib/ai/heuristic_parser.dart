import 'dart:math' as math;

import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestions.dart';

/// Rule-based [Suggester]: regexes, label positions and keyword lists over
/// the OCR text. Pure Dart, fast, and conservative with its confidences.
class HeuristicSuggester implements Suggester {
  const new({this.clock});

  /// "Now", for rejecting future dates; defaults to [DateTime.now].
  final DateTime Function()? clock;

  @override
  Future<ReceiptSuggestions> suggest(OcrResult ocr) async =>
      parseReceipt(ocr, now: clock?.call());
}

/// Runs every field heuristic over [ocr].
ReceiptSuggestions parseReceipt(OcrResult ocr, {DateTime? now}) {
  if (ocr.isEmpty) return ReceiptSuggestions.empty;
  final provider = suggestProvider(ocr);
  final category = suggestCategory(ocr, provider: provider?.value);
  return ReceiptSuggestions(
    serviceDate: suggestServiceDate(ocr, now: now),
    provider: provider,
    description: suggestDescription(ocr, categoryId: category?.value),
    amountCents: suggestAmount(ocr),
    categoryId: category,
  );
}

const SuggestionSource _src = SuggestionSource.heuristic;

// ---------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------

/// Uppercases and repairs the common OCR swap of `0` for `O` inside words,
/// for label matching only.
String _norm(String s) => s.toUpperCase().replaceAllMapped(
  RegExp(r'(?<=[A-Z])0(?!\d)|(?<![\dA-Z])0(?=[A-Z]{2})'),
  (_) => 'O',
);

bool _sameRow(OcrLine a, OcrLine b) {
  final overlap = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
  final minH = math.min(a.height, b.height);
  return minH > 0 && overlap >= minH * 0.5;
}

/// Indexes of lines on the same row as line [i] and to its right, nearest
/// first.
List<int> _rightOf(OcrResult ocr, int i) {
  final me = ocr.lines[i];
  final out = <int>[
    for (var j = 0; j < ocr.lines.length; j++)
      if (j != i &&
          _sameRow(me, ocr.lines[j]) &&
          ocr.lines[j].left >= me.right - me.height * 0.5)
        j,
  ]..sort((a, b) => ocr.lines[a].left.compareTo(ocr.lines[b].left));
  return out;
}

/// Indexes of lines on the same row as line [i] and to its left, nearest
/// first.
List<int> _leftOf(OcrResult ocr, int i) {
  final me = ocr.lines[i];
  final out = <int>[
    for (var j = 0; j < ocr.lines.length; j++)
      if (j != i &&
          _sameRow(me, ocr.lines[j]) &&
          ocr.lines[j].right <= me.left + me.height * 0.5)
        j,
  ]..sort((a, b) => ocr.lines[b].right.compareTo(ocr.lines[a].right));
  return out;
}

String _cap(String s, int max) {
  final t = s.trim();
  if (t.length <= max) return t;
  final cut = t.substring(0, max);
  final space = cut.lastIndexOf(' ');
  return (space > max ~/ 2 ? cut.substring(0, space) : cut).trim();
}

const Set<String> _keepUpper = {
  'CVS', 'DDS', 'DMD', 'MD', 'OD', 'PC', 'LLC', 'PA', 'II', 'III', 'LCSW', //
  'LPC', 'LMFT', 'RX', 'USA', 'NP', 'PT', 'OTC', 'HSA', 'FSA', 'SPF', 'CT',
  'MG', 'MCG', 'ML', 'ER', 'XL', 'DR', 'HCL',
};

/// Title-cases ALL-CAPS OCR text, keeping known acronyms; leaves mixed-case
/// text alone.
String _tidy(String s) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (t.contains(RegExp('[a-z]'))) return t;
  return t
      .split(' ')
      .map((w) {
        final letters = w.replaceAll(RegExp('[^A-Z]'), '');
        if (RegExp(r'^\d').hasMatch(w)) return w.toLowerCase();
        if (_keepUpper.contains(letters) || letters.length <= 1) {
          return w == 'DR' || w == 'DR.' ? 'Dr.' : w;
        }
        return w[0] + w.substring(1).toLowerCase();
      })
      .join(' ');
}

// ---------------------------------------------------------------------------
// Dates
// ---------------------------------------------------------------------------

/// A date found in some text, with its position.
class DateMatch {
  const new(this.date, this.start, this.end);

  final DateTime date;
  final int start;
  final int end;

  @override
  String toString() => 'DateMatch($date @$start)';
}

const String _monthAlt =
    'JAN(?:UARY)?|FEB(?:RUARY)?|MAR(?:CH)?|APR(?:IL)?|MAY|JUNE?|JULY?|'
    'AUG(?:UST)?|SEP(?:T(?:EMBER)?)?|OCT(?:OBER)?|NOV(?:EMBER)?|DEC(?:EMBER)?';

final RegExp _isoDate = RegExp(
  r'(?<![\d/.-])(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})(?![\d]|[-/.]\d)',
);
final RegExp _numericDate = RegExp(
  r'(?<![\d/.-])(\d{1,2})\s?[-/.]\s?(\d{1,2})\s?[-/.]\s?(\d{4}|\d{2})'
  r'(?![\d]|[-/.]\d)',
);
final RegExp _monthFirstDate = RegExp(
  '\\b($_monthAlt)\\b\\.?[\\s-]*(\\d{1,2})(?:ST|ND|RD|TH)?\\b,?[\\s,-]+'
  r'(\d{4}|\d{2})(?!\d)',
  caseSensitive: false,
);
final RegExp _dayFirstDate = RegExp(
  r'(?<!\d)(\d{1,2})[\s-]*'
  '($_monthAlt)\\b\\.?[\\s,-]*(\\d{4}|\\d{2})(?!\\d)',
  caseSensitive: false,
);

int _month(String name) {
  const names = [
    'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', //
    'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
  ];
  return names.indexOf(name.substring(0, 3).toUpperCase()) + 1;
}

int _year(String y) => y.length == 2 ? 2000 + int.parse(y) : int.parse(y);

DateTime? _date(int y, int m, int d) {
  if (m < 1 || m > 12 || d < 1) return null;
  final daysInMonth = DateTime(y, m + 1, 0).day;
  if (d > daysInMonth) return null;
  return DateTime(y, m, d);
}

/// Every date in [text] in the supported formats: `11/03/2026`, `11-03-26`,
/// `2026-11-03`, `Nov 3, 2026`, `03 NOV 2026`, `NOV 03 26`. Numeric dates
/// are read as US month/day unless the first part can only be a day.
List<DateMatch> findDates(String text) {
  final found = <DateMatch>[];
  void add(DateTime? d, Match m) {
    if (d == null) return;
    final overlaps = found.any((f) => m.start < f.end && f.start < m.end);
    if (!overlaps) found.add(DateMatch(d, m.start, m.end));
  }

  for (final m in _isoDate.allMatches(text)) {
    add(_date(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!)), m);
  }
  for (final m in _monthFirstDate.allMatches(text)) {
    add(_date(_year(m[3]!), _month(m[1]!), int.parse(m[2]!)), m);
  }
  for (final m in _dayFirstDate.allMatches(text)) {
    add(_date(_year(m[3]!), _month(m[2]!), int.parse(m[1]!)), m);
  }
  for (final m in _numericDate.allMatches(text)) {
    final a = int.parse(m[1]!);
    final b = int.parse(m[2]!);
    final y = _year(m[3]!);
    add(a > 12 && b <= 12 ? _date(y, b, a) : _date(y, a, b), m);
  }
  return found..sort((a, b) => a.start.compareTo(b.start));
}

final RegExp _serviceDateLabel = RegExp(
  r'SERVICE|\bDOS\b|VISIT|FILLED|FILL DATE|DISPENSED|APPOINTMENT|\bAPPT\b|'
  'EXAM DATE|TREATMENT|PROCEDURE DATE|DATE OF SERV',
);
final RegExp _genericDateLabel = RegExp(
  r'DATE|PURCHASE|TRANSACTION|\bORDER\b|INVOICE|RECEIPT|SOLD',
);
final RegExp _badDateLabel = RegExp(
  r'BIRTH|\bDOB\b|D\.O\.B|\bEXP|DISCARD|USE BY|USE BEFORE|\bDUE\b|PRINT|'
  'ISSUED|SINCE|REFILL BY|BEFORE|STATEMENT|PROCESSED|RECEIVED|EFFECTIVE',
);

/// Suggests the date of service: prefers dates labelled DATE / SERVICE /
/// VISIT / FILLED, ignores birth, expiry and due dates where possible, and
/// rejects future dates and implausible years.
FieldSuggestion<DateTime>? suggestServiceDate(OcrResult ocr, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final latest = DateTime(today.year, today.month, today.day);
  final earliest = DateTime(math.max(2000, today.year - 15));

  FieldSuggestion<DateTime>? best;
  var distinct = <DateTime>{};
  for (var i = 0; i < ocr.lines.length; i++) {
    final line = ocr.lines[i];
    final dates = findDates(line.text);
    var prevEnd = 0;
    for (final dm in dates) {
      final ownLabel = _norm(line.text.substring(prevEnd, dm.start));
      prevEnd = dm.end;
      if (dm.date.isAfter(latest) || dm.date.isBefore(earliest)) continue;
      distinct.add(dm.date);

      final rowLabel = [
        ownLabel,
        for (final j in _leftOf(ocr, i).take(1)) _norm(ocr.lines[j].text),
      ].join(' ');
      final above = i > 0 && findDates(ocr.lines[i - 1].text).isEmpty
          ? _norm(ocr.lines[i - 1].text)
          : '';

      double conf;
      if (_badDateLabel.hasMatch(rowLabel)) {
        conf = 0.2;
      } else if (_serviceDateLabel.hasMatch(rowLabel)) {
        conf = 0.85;
      } else if (_badDateLabel.hasMatch(above) && ownLabel.trim().isEmpty) {
        conf = 0.2;
      } else if (_serviceDateLabel.hasMatch(above) && rowLabel.trim().isEmpty) {
        conf = 0.8;
      } else if (_genericDateLabel.hasMatch(rowLabel)) {
        conf = 0.7;
      } else if (_genericDateLabel.hasMatch(above) && rowLabel.trim().isEmpty) {
        conf = 0.65;
      } else {
        conf = 0.5;
      }
      if (best == null || conf > best.confidence) {
        best = FieldSuggestion(
          value: dm.date,
          confidence: conf,
          source: _src,
          evidence: line,
        );
      }
    }
  }
  if (best == null) return null;
  distinct = distinct..remove(best.value);
  if (best.confidence <= 0.5 && distinct.isNotEmpty) {
    return FieldSuggestion(
      value: best.value,
      confidence: 0.4,
      source: _src,
      evidence: best.evidence,
    );
  }
  return best;
}

// ---------------------------------------------------------------------------
// Money
// ---------------------------------------------------------------------------

/// An amount found in some text, in exact integer cents.
class MoneyMatch {
  const new(
    this.cents,
    this.start,
    this.end, {
    this.negative = false,
    this.wholeDollars = false,
  });

  final int cents;
  final int start;
  final int end;

  /// Shown as a credit: `-5.00`, `(5.00)` or `5.00-`.
  final bool negative;

  /// Written without cents, like `$25`.
  final bool wholeDollars;

  @override
  String toString() => 'MoneyMatch($cents${negative ? ' neg' : ''})';
}

final RegExp _moneyRe = RegExp(
  r'(?<![\w.,/])([-(]\s?)?(?:\$|(?<![A-Za-z])S)?\s?(-\s?)?'
  r'(\d{1,3}(?:,\d{3})+|\d{1,7})\s?([.,])\s?(\d{2})'
  r'(?![\d%]|[.,/-]\d)(\s?[-)])?',
);
final RegExp _wholeDollarRe = RegExp(
  r'\$\s?(\d{1,3}(?:,\d{3})+|\d{1,6})(?![\d.,])',
);

/// Every money amount in [text]. Tolerates OCR noise such as `S23.47`,
/// `23,47` and `23 .47`; never uses floating point.
List<MoneyMatch> findAmounts(String text) {
  final out = <MoneyMatch>[];
  for (final m in _moneyRe.allMatches(text)) {
    final whole = int.parse(m[3]!.replaceAll(',', ''));
    final cents = whole * 100 + int.parse(m[5]!);
    final neg =
        m[1] != null || m[2] != null || (m[6]?.trim().isNotEmpty ?? false);
    out.add(MoneyMatch(cents, m.start, m.end, negative: neg));
  }
  for (final m in _wholeDollarRe.allMatches(text)) {
    if (out.any((o) => m.start < o.end && o.start < m.end)) continue;
    final whole = int.parse(m[1]!.replaceAll(',', ''));
    out.add(MoneyMatch(whole * 100, m.start, m.end, wholeDollars: true));
  }
  return out..sort((a, b) => a.start.compareTo(b.start));
}

/// Parses the first amount in [text] into cents (`$1,234.56` → 123456), or
/// null when there is none. Negative amounts come back negative.
int? parseMoneyCents(String text) {
  final all = findAmounts(text);
  if (all.isEmpty) return null;
  final m = all.first;
  return m.negative ? -m.cents : m.cents;
}

class _AmountLabel {
  const new(this.pattern, this.priority, this.confidence);

  final RegExp pattern;
  final int priority;
  final double confidence;
}

final List<_AmountLabel> _amountLabels = [
  _AmountLabel(
    RegExp(
      r'PATIENT\s*RESP|YOUR\s*RESPONSIBILITY|YOUR\s*(TOTAL\s*)?COST|'
      r'(AMOUNT\s*)?YOU\s*OWE|PATIENT\s*(BALANCE|PORTION|SHARE|PAYS?\b|OWES)|'
      r'MEMBER\s*RESPONSIBILITY',
    ),
    6,
    0.9,
  ),
  _AmountLabel(
    RegExp(r'AMOUNT\s*DUE|AMT\s*DUE|TOTAL\s*DUE|PLEASE\s*PAY|PAY\s*THIS'),
    5,
    0.85,
  ),
  _AmountLabel(RegExp(r'BALANCE\s*DUE|BAL\s*DUE'), 4, 0.85),
  _AmountLabel(
    RegExp(r'YOU\s*PAID|PATIENT\s*PAID|YOUR\s*CO-?PAY|\bCO-?PAY\b'),
    3,
    0.8,
  ),
  _AmountLabel(RegExp(r'\bTOTAL\b|\bTOTAL:|\bTTL\b'), 2, 0.8),
  _AmountLabel(
    RegExp(r'AMOUNT\s*PAID|AMT\s*PAID|\bPAID\b|\bPAYMENT\b'),
    1,
    0.7,
  ),
];

final RegExp _amountExclude = RegExp(
  r'SUB\s*-?\s*TOTAL|\bTAX|SAVINGS|\bSAVED?\b|YOU\s*SAVE|DISCOUNT|COUPON|'
  r'CHANGE|CASH\s*BACK|BILLED|CHARGES?\b|PLAN\s*PAID|PLAN\s*DISC|INSURANCE|'
  r'\bINS\b|ALLOWED|ADJUST|REWARD|POINTS|\bITEMS?\b|PREVIOUS|PRIOR|RETAIL|'
  r'REGULAR\s*PRICE|LIST\s*PRICE|DEDUCTIBLE|NOT\s*COVERED|CREDIT\s*BAL|'
  r'YTD|YEAR\s*TO\s*DATE|\bQTY\b|@',
);

final RegExp _tenderLine = RegExp(
  r'VISA|MASTERCARD|\bMC\b|AMEX|DISCOVER|DEBIT|CREDIT|CASH|TENDER|\bCARD\b|'
  r'AUTH|APPROV|HSA\s*CARD|FSA\s*CARD',
);

class _Cand {
  const new(this.priority, this.confidence, this.cents, this.line);

  final int priority;
  final double confidence;
  final int cents;
  final OcrLine line;
}

const int _maxPlausibleCents = 10000000; // $100,000

bool _plausible(MoneyMatch m) =>
    !m.negative && m.cents > 0 && m.cents < _maxPlausibleCents;

/// Suggests the amount the patient paid or owes: prefers the value next to
/// PATIENT RESPONSIBILITY, AMOUNT DUE, BALANCE DUE, YOU PAID, TOTAL, AMOUNT
/// PAID (in that order), never SUBTOTAL, TAX or SAVINGS lines; falls back to
/// the largest plausible amount with low confidence.
FieldSuggestion<int>? suggestAmount(OcrResult ocr) {
  final cands = <_Cand>[];
  for (var i = 0; i < ocr.lines.length; i++) {
    final line = ocr.lines[i];
    final norm = _norm(line.text);
    if (_amountExclude.hasMatch(norm)) continue;
    for (final label in _amountLabels) {
      final lm = label.pattern.firstMatch(norm);
      if (lm == null) continue;
      final value = _valueForLabel(ocr, i, lm.end);
      if (value != null) {
        final (m, conf) = value;
        cands.add(
          _Cand(
            label.priority,
            label.confidence - conf - (m.wholeDollars ? 0.1 : 0),
            m.cents,
            line,
          ),
        );
      }
      break; // Highest-priority label on the line only.
    }
  }

  if (cands.isNotEmpty) {
    final top = cands.map((c) => c.priority).reduce(math.max);
    final best = cands
        .where((c) => c.priority == top)
        .reduce((a, b) => b.cents > a.cents ? b : a);
    final agreeing = cands.where((c) => c.cents == best.cents).length;
    final conf = math.min(0.95, best.confidence + (agreeing > 1 ? 0.05 : 0));
    return FieldSuggestion(
      value: best.cents,
      confidence: conf,
      source: _src,
      evidence: best.line,
    );
  }

  // Fallback: the largest plausible amount not on an excluded line.
  MoneyMatch? largest;
  OcrLine? largestLine;
  for (final line in ocr.lines) {
    if (_amountExclude.hasMatch(_norm(line.text))) continue;
    for (final m in findAmounts(line.text).where(_plausible)) {
      if (largest == null || m.cents > largest.cents) {
        largest = m;
        largestLine = line;
      }
    }
  }
  if (largest == null) return null;
  return FieldSuggestion(
    value: largest.cents,
    confidence: largest.wholeDollars ? 0.2 : 0.3,
    source: _src,
    evidence: largestLine,
  );
}

/// The amount belonging to a label that ends at [labelEnd] in line [i], with
/// a confidence penalty for less direct layouts.
(MoneyMatch, double)? _valueForLabel(OcrResult ocr, int i, int labelEnd) {
  final text = ocr.lines[i].text;
  final sameLine = findAmounts(text)
      .where((m) => m.start >= labelEnd - 1 && _plausible(m))
      .toList();
  if (sameLine.isNotEmpty) return (sameLine.last, 0);

  for (final j in _rightOf(ocr, i)) {
    final norm = _norm(ocr.lines[j].text);
    if (_amountExclude.hasMatch(norm)) break;
    final ms = findAmounts(ocr.lines[j].text).where(_plausible).toList();
    if (ms.isNotEmpty) return (ms.first, 0);
  }

  // Label above value.
  if (i + 1 < ocr.lines.length) {
    final next = ocr.lines[i + 1];
    final nextNorm = _norm(next.text);
    final letters = nextNorm.replaceAll(RegExp('[^A-Z]'), '').length;
    if (letters <= 2 && !_amountExclude.hasMatch(nextNorm)) {
      final ms = findAmounts(next.text).where(_plausible).toList();
      if (ms.length == 1) return (ms.single, 0.1);
    }
  }
  return null;
}

// ---------------------------------------------------------------------------
// Provider
// ---------------------------------------------------------------------------

class _KnownProvider {
  const new(this.name, this.pattern, {this.category, this.topOnly = false});

  final String name;
  final RegExp pattern;
  final String? category;

  /// Common words ("Target") only count near the top of the receipt.
  final bool topOnly;
}

final List<_KnownProvider> _knownProviders = [
  _KnownProvider('Walgreens', RegExp('WALGREEN'), category: 'pharmacy'),
  _KnownProvider('CVS Pharmacy', RegExp(r'\bCVS\b'), category: 'pharmacy'),
  _KnownProvider('Rite Aid', RegExp(r'RITE\s?AID'), category: 'pharmacy'),
  _KnownProvider(
    'Amazon Pharmacy',
    RegExp(r'AMAZON\s*PHARMACY|PILLPACK'),
    category: 'pharmacy',
  ),
  _KnownProvider('Walmart', RegExp(r'WAL[\s-]?MART')),
  _KnownProvider('Costco', RegExp('COSTCO')),
  _KnownProvider('Kroger', RegExp('KROGER')),
  _KnownProvider('Target', RegExp(r'^\W*TARGET\b'), topOnly: true),
  _KnownProvider(
    'LabCorp',
    RegExp(r'LAB\s?CORP|LABORATORY\s+CORPORATION'),
    category: 'medical',
  ),
  _KnownProvider(
    'Quest Diagnostics',
    RegExp(r'QUEST\s+DIAGNOSTICS'),
    category: 'medical',
  ),
  _KnownProvider(
    'LensCrafters',
    RegExp(r'LENS\s?CRAFTERS'),
    category: 'vision',
  ),
  _KnownProvider('Warby Parker', RegExp(r'WARBY\s+PARKER'), category: 'vision'),
  _KnownProvider(
    '1-800 Contacts',
    RegExp(r'1[\s-]?800[\s-]?CONTACTS'),
    category: 'vision',
  ),
];

final RegExp _providerSuffix = RegExp(
  r"^((?:[A-Za-z][\w&'.-]*\s+){1,5}?)"
  r'(DENTAL(?:\s+(?:CARE|GROUP|ASSOCIATES|OFFICE|CENTER|STUDIO))?|DENTISTRY|'
  r'ORTHODONTICS|EYE\s*CARE|EYECARE|OPTICAL|OPTOMETRY|VISION\s+CENTER|'
  r'MEDICAL\s+(?:GROUP|CENTER|ASSOCIATES|CLINIC)|CLINIC|HOSPITAL|PHARMACY|'
  r'URGENT\s+CARE|HEALTH(?:\s+(?:CENTER|SYSTEM|PARTNERS))?|PEDIATRICS|'
  r'FAMILY\s+(?:MEDICINE|PRACTICE)|COUNSELING(?:\s+(?:CENTER|SERVICES))?|'
  r'THERAPY(?:\s+(?:CENTER|SERVICES|ASSOCIATES))?|PHYSICAL\s+THERAPY|'
  'LABORATOR(?:Y|IES))'
  r'(?:\s*,?\s*(?:LLC|PC|P\.C\.|PA|INC\.?|PLLC|DDS|MD))?\s*$',
  caseSensitive: false,
);
final RegExp _doctorLine = RegExp(
  r"^\s*(DR\.?|DOCTOR)\s+[A-Z][\w.'-]*(\s+[A-Z][\w.'-]*){0,3}"
  r'(\s*,\s*(DDS|DMD|MD|OD|DO|PHD|LCSW|LPC|NP|PA-C))?\s*$',
  caseSensitive: false,
);
final RegExp _providerLabel = RegExp(
  r'^\s*(?:RENDERING\s+|SERVICE\s+|BILLING\s+)?'
  '(?:PROVIDER|PHYSICIAN|DOCTOR|FACILITY|PHARMACY|PRACTICE|CLINICIAN)'
  r'(?:\s+NAME)?\s*[:#-]\s*(.{3,})$',
  caseSensitive: false,
);

/// A street number or state + ZIP: an address even if it names a clinic.
final RegExp _streetOrZip = RegExp(
  r'^\s*\d+\s+\w+|\b[A-Z]{2}\s+\d{5}(-\d{4})?\b',
);
final RegExp _addressLike = RegExp(
  r'^\s*\d+\s+\w+|\b(ST|STREET|AVE|AVENUE|RD|ROAD|BLVD|DRIVE|LN|LANE|'
  r'HWY|SUITE|STE|PKWY|WAY|PO BOX|P\.O\.)\b\.?|\b[A-Z]{2}\s+\d{5}(-\d{4})?\b',
);
final RegExp _phoneLike = RegExp(
  r'\(?\d{3}\)?[\s.-]\d{3}[\s.-]\d{4}|\bTEL\b|\bPHONE\b|\bFAX\b',
);
final RegExp _urlLike = RegExp(r'WWW\.|HTTPS?:|\.COM\b|\.ORG\b|\.NET\b|@');
final RegExp _notAName = RegExp(
  'RECEIPT|INVOICE|STATEMENT|EXPLANATION|BENEFITS|NOT A BILL|WELCOME|'
  r'THANK|CUSTOMER|COPY|STORE\s*#|STORE\s+\d|PATIENT|MEMBER|\bNAME\b|'
  r'\bPAGE\b|ACCOUNT|CLAIM|\bID\b|\bGROUP\s*#|DATE|TIME|REGISTER|CASHIER|'
  r'\bRX\b|PRESCRIPTION|\bQTY\b|\bITEM|\bTOTAL\b',
);

/// Suggests the provider (pharmacy, clinic, doctor): a known chain, a
/// "Provider:" label, a "... Dental" / "... Clinic" / "Dr. ..." line near the
/// top, else the most prominent plain line near the top.
FieldSuggestion<String>? suggestProvider(OcrResult ocr) {
  final n = ocr.lines.length;
  if (n == 0) return null;
  final topCount = math.max(6, (n * 0.3).ceil());

  // 1. Known chains.
  for (var i = 0; i < n; i++) {
    final norm = _norm(ocr.lines[i].text);
    for (final k in _knownProviders) {
      if (k.topOnly && i >= 5) continue;
      if (!k.pattern.hasMatch(norm)) continue;
      var name = k.name;
      if (name == 'Walmart' &&
          RegExp(r'PHARMACY|\bRX\b').hasMatch(_norm(ocr.text))) {
        name = 'Walmart Pharmacy';
      }
      return FieldSuggestion(
        value: name,
        confidence: i < topCount ? 0.9 : 0.75,
        source: _src,
        evidence: ocr.lines[i],
      );
    }
  }

  // 2. Explicit "Provider: ..." labels.
  for (var i = 0; i < n; i++) {
    final m = _providerLabel.firstMatch(ocr.lines[i].text);
    if (m == null) continue;
    final value = m[1]!.trim();
    if (value.replaceAll(RegExp('[^A-Za-z]'), '').length < 3) continue;
    return FieldSuggestion(
      value: _cap(_tidy(value), 60),
      confidence: 0.8,
      source: _src,
      evidence: ocr.lines[i],
    );
  }

  // 3. "... Dental", "... Clinic", "Dr. ..." near the top.
  final halfway = math.max(8, (n / 2).ceil());
  for (var i = 0; i < math.min(n, halfway); i++) {
    final text = _stripDecor(ocr.lines[i].text);
    final norm = _norm(text);
    if (_streetOrZip.hasMatch(norm) ||
        _phoneLike.hasMatch(norm) ||
        _urlLike.hasMatch(norm)) {
      continue;
    }
    if (_providerSuffix.hasMatch(text) || _doctorLine.hasMatch(text)) {
      return FieldSuggestion(
        value: _cap(_tidy(text), 60),
        confidence: i < topCount ? 0.7 : 0.6,
        source: _src,
        evidence: ocr.lines[i],
      );
    }
  }

  // 4. The most prominent plain line near the top.
  int? pick;
  for (var i = 0; i < math.min(n, 6); i++) {
    final text = ocr.lines[i].text.trim();
    final norm = _norm(text);
    final letters = norm.replaceAll(RegExp('[^A-Z]'), '').length;
    if (letters < 3 || letters < text.length * 0.5) continue;
    if (_addressLike.hasMatch(norm) ||
        _phoneLike.hasMatch(norm) ||
        _urlLike.hasMatch(norm) ||
        _notAName.hasMatch(norm) ||
        findDates(text).isNotEmpty ||
        findAmounts(text).isNotEmpty) {
      continue;
    }
    if (pick == null || ocr.lines[i].height > ocr.lines[pick].height * 1.2) {
      pick = i;
    }
  }
  if (pick == null) return null;
  return FieldSuggestion(
    value: _cap(_tidy(ocr.lines[pick].text), 60),
    confidence: 0.4,
    source: _src,
    evidence: ocr.lines[pick],
  );
}

// ---------------------------------------------------------------------------
// Category
// ---------------------------------------------------------------------------

final Map<String, List<(RegExp, double)>> _categoryKeywords = {
  'pharmacy': [
    (RegExp(r'\bRX\b|\bRX\s*#|\bRX\s*NO|\bRX:'), 2),
    (RegExp('PRESCRI'), 2),
    (RegExp(r'PHARMACIST|\bNDC\b|\bDAW\b|REFILLS?\b'), 1.5),
    (RegExp(r'TAKE\s+\d+|BY\s+MOUTH|\bTABLETS?\b|\bCAPSULES?\b'), 1),
    (RegExp('PHARMACY'), 1),
  ],
  'dental': [
    (RegExp('DENTAL|DENTIST'), 2),
    (RegExp(r'\bDDS\b|\bDMD\b'), 2),
    (RegExp('CLEANING|PROPHY|FLUORIDE|BITEWING|PERIODON|ORTHODON'), 1.5),
    (RegExp(r'\bD\d{4}\b|\bCROWN\b|ROOT\s+CANAL|\bORAL\b|HYGIEN'), 1),
  ],
  'vision': [
    (RegExp(r'VISION|OPTICAL|OPTOMETR|OPHTHALM|EYE\s*CARE|EYE\s*EXAM'), 2),
    (RegExp(r'\bLENS|EYEGLASS|GLASSES|\bFRAMES?\b|CONTACTS\b'), 1.5),
    (RegExp(r'\bOD\b|PROGRESSIVE|ANTI-?\s?GLARE|REFRACTION'), 1),
  ],
  'mental_health': [
    (RegExp(r'PSYCH|COUNSEL|\bLCSW\b|\bLPC\b|\bLMFT\b|MENTAL\s+HEALTH'), 2),
    (RegExp(r'BEHAVIORAL\s+HEALTH|\b9083[47]\b|\b90791\b|\b90832\b'), 2),
    (RegExp('THERAP'), 1.5),
  ],
  'otc': [
    (
      RegExp(
        'IBUPROFEN|ACETAMINOPHEN|ADVIL|TYLENOL|ALEVE|NAPROXEN|MOTRIN|'
        'LORATADINE|CETIRIZINE|ZYRTEC|CLARITIN|ALLEGRA|FEXOFENADINE',
      ),
      1.5,
    ),
    (
      RegExp(
        r'BANDAGE|BAND-AID|BANDAID|SUNSCREEN|\bSPF\b|THERMOMETER|'
        r'FIRST\s*AID|NEOSPORIN|ANTIBIOTIC\s+OINT|ANTACID|COUGH|COLD\s*&?\s*FLU|'
        r'PAIN\s+RELIEF|ALLERGY|NASAL\s+SPRAY|HEATING\s+PAD|CONDOMS?|'
        r'CONTACT\s+SOLUTION|SALINE|ICE\s+PACK|GAUZE',
      ),
      1.5,
    ),
    (RegExp('HSA|FSA|ELIGIBLE'), 0.5),
  ],
  'medical': [
    (RegExp(r'CLINIC|OFFICE\s+VISIT|URGENT\s+CARE|HOSPITAL|PHYSICIAN'), 1.5),
    (RegExp(r'\bLAB\b|LABORATORY|BLOOD|\bPANEL\b|X-?RAY|DIAGNOSTIC'), 1.5),
    (RegExp(r'PHYSICAL\s+THERAPY|OCCUPATIONAL\s+THERAPY|CHIROPRACT'), 2),
    (RegExp(r'MEDICAL|PRIMARY\s+CARE|PEDIATRIC|VACCIN|IMMUNIZ|\b99\d{3}\b'), 1),
    (RegExp('CO-?PAY'), 0.5),
  ],
};

/// Suggests a category id (see [defaultCategoryIds]) from keywords, plus a
/// hint from a known provider.
FieldSuggestion<String>? suggestCategory(OcrResult ocr, {String? provider}) {
  var text = _norm(ocr.text);
  // Physical/occupational therapy is medical, not mental health.
  final ptHits = RegExp(r'(PHYSICAL|OCCUPATIONAL)\s+THERAP').allMatches(text);
  final scores = <String, double>{};
  OcrLine? evidence;
  double evidenceWeight = 0;
  if (ptHits.isNotEmpty) {
    scores['medical'] = 2.0 * ptHits.length;
    text = text.replaceAll(RegExp(r'(PHYSICAL|OCCUPATIONAL)\s+THERAP\w*'), ' ');
  }

  for (final entry in _categoryKeywords.entries) {
    for (final (re, weight) in entry.value) {
      // Count each keyword group once per line, so a long receipt that
      // repeats a word does not drown everything else.
      for (final line in ocr.lines) {
        final norm = _norm(line.text);
        if (entry.key == 'mental_health' &&
            RegExp(r'(PHYSICAL|OCCUPATIONAL)\s+THERAP').hasMatch(norm)) {
          continue;
        }
        if (re.hasMatch(norm)) {
          scores[entry.key] = (scores[entry.key] ?? 0) + weight;
          if (weight > evidenceWeight) {
            evidenceWeight = weight;
            evidence = line;
          }
        }
      }
    }
  }

  if (provider != null) {
    for (final k in _knownProviders) {
      if (k.name == provider && k.category != null) {
        scores[k.category!] = (scores[k.category!] ?? 0) + 1.5;
      }
    }
  }

  if (scores.isEmpty) return null;
  final ranked = scores.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final top = ranked.first;
  if (top.value < 1) return null;
  final runnerUp = ranked.length > 1 ? ranked[1].value : 0.0;
  final margin = top.value - runnerUp;
  var conf =
      0.45 + math.min(0.3, top.value * 0.05) + math.min(0.15, margin * 0.05);
  if (margin < 1) conf -= 0.15;
  conf = conf.clamp(0.2, 0.9);
  return FieldSuggestion(
    value: top.key,
    confidence: double.parse(conf.toStringAsFixed(2)),
    source: _src,
    evidence: evidence,
  );
}

// ---------------------------------------------------------------------------
// Description
// ---------------------------------------------------------------------------

const int maxDescriptionLength = 60;

final RegExp _descLabel = RegExp(
  r'^\s*(?:ITEM\s+)?(?:DESCRIPTION|SERVICE(?:\s+DESCRIPTION)?|PROCEDURE|'
  r'DRUG(?:\s+NAME)?|MEDICATION|PRODUCT|TREATMENT)\s*[:#-]\s*(.*)$',
  caseSensitive: false,
);
final RegExp _drugLine = RegExp(
  r"^\s*(?:RX:?\s*)?([A-Za-z][A-Za-z/'-]+(?:\s+[A-Za-z][A-Za-z/'-]+){0,3})"
  r'\s*(\d+(?:\.\d+)?)\s?(MG|MCG|ML|G|%|MEQ|UNITS?|IU)\b(.*)$',
  caseSensitive: false,
);
final RegExp _serviceWords = RegExp(
  r'\bEXAMS?\b|EXAMINATION|CLEANING|PROPHYLAXIS|OFFICE\s+VISIT|\bVISIT\b|CONSULT|X-?RAYS?|'
  r'RADIOGRAPH|FLUORIDE|FILLING|\bCROWN\b|ROOT\s+CANAL|EXTRACTION|'
  r'PSYCHOTHERAPY|THERAPY|SESSION|COUNSELING|\bLAB\b|BLOOD|PANEL|VACCINE|'
  r'IMMUNIZATION|EYEGLASSES|GLASSES|\bFRAMES?\b|LENSES|CONTACT\s+LENS|'
  r'EVALUATION|SCREENING|ULTRASOUND|\bMRI\b|PHYSICAL|\bTESTS?\b',
);
final RegExp _descNoise = RegExp(
  r'EXPLANATION|BENEFITS|STATEMENT|INVOICE|RECEIPT|THANK|DATE\b|PATIENT|'
  r'PROVIDER|CLAIM|MEMBER|TOTAL|BALANCE|\bDUE\b|PAID|RESPONSIB|INSURANCE|'
  r'PLAN|BILLED|ALLOWED|\bDOB\b|NEXT\s+APPOINTMENT|WWW|\.COM|RETURN',
);

/// Trims decoration such as `~ NAME ~` or `*** NAME ***` around a line.
String _stripDecor(String s) =>
    s.trim().replaceAll(RegExp(r'^[^\w$(]+|[^\w.)]+$'), '').trim();

/// Repairs `0` read for `O` inside words, keeping the word's case.
String _fixZeros(String s) => s.replaceAllMapped(
  RegExp(r'(?<=[A-Za-z])0(?!\d)|(?<![\dA-Za-z])0(?=[A-Za-z]{2})'),
  (m) => m.start > 0 && RegExp('[a-z]').hasMatch(s[m.start - 1]) ? 'o' : 'O',
);

String _cleanDesc(String s) {
  var t = s.trimRight();
  final amounts = findAmounts(t);
  // A single letter right after the last price is a tax flag (" 9.99 F");
  // elsewhere a trailing letter belongs to the name ("Vitamin D").
  if (amounts.isNotEmpty &&
      RegExp(r'^\s+[A-Z]$').hasMatch(t.substring(amounts.last.end))) {
    t = t.substring(0, amounts.last.end);
  }
  for (final m in amounts.reversed) {
    t = t.replaceRange(m.start, m.end, ' ');
  }
  for (final d in findDates(t).reversed) {
    t = t.replaceRange(d.start, d.end, ' ');
  }
  return _fixZeros(
        t.replaceAll(RegExp(r'\bD\d{4}\b|\b\d{5}\b|\b\d{6,}\b'), ' '),
      )
      .replaceAll(RegExp(r'[|*#$]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'^[-:,.\s]+|[-:,.\s]+$'), '');
}

int _letters(String s) => s.replaceAll(RegExp('[^A-Za-z]'), '').length;

FieldSuggestion<String> _desc(String value, double conf, OcrLine? line) =>
    FieldSuggestion(
      value: _cap(_tidy(value), maxDescriptionLength),
      confidence: conf,
      source: _src,
      evidence: line,
    );

/// Suggests a short description (at most [maxDescriptionLength] chars): the
/// drug name on Rx labels, the item names on store receipts, or the service
/// line on medical bills.
FieldSuggestion<String>? suggestDescription(
  OcrResult ocr, {
  String? categoryId,
}) {
  final lines = ocr.lines;

  // 1. Labelled descriptions.
  for (var i = 0; i < lines.length; i++) {
    final m = _descLabel.firstMatch(lines[i].text);
    if (m == null) continue;
    var value = _cleanDesc(m[1]!);
    if (_letters(value) < 3 && i + 1 < lines.length) {
      value = _cleanDesc(lines[i + 1].text);
    }
    if (_letters(value) >= 3) return _desc(value, 0.65, lines[i]);
  }

  // 2. Drug name on a prescription label.
  if (categoryId == 'pharmacy' || categoryId == null) {
    for (final line in lines) {
      final m = _drugLine.firstMatch(line.text);
      if (m == null) continue;
      if (_descNoise.hasMatch(_norm(line.text))) continue;
      final rest = m[4]!
          .replaceAll(
            RegExp(r'\b(QTY|QUANTITY)\b.*$', caseSensitive: false),
            '',
          )
          .trim();
      final form = RegExp(
        '^(TABS?|TABLETS?|CAPS?|CAPSULES?|ER|XL|DR|HCL|SUSP|SOLN|CREAM|'
        r'OINT|INHALER)\b',
        caseSensitive: false,
      ).firstMatch(rest);
      final value =
          '${m[1]} ${m[2]}${m[3]}${form == null ? '' : ' ${form[0]}'}';
      return _desc(value, categoryId == 'pharmacy' ? 0.7 : 0.4, line);
    }
  }

  // 3. Item names on a store receipt.
  if (categoryId == 'otc' || categoryId == 'pharmacy') {
    final items = <String>[];
    OcrLine? first;
    for (var i = 0; i < lines.length; i++) {
      final text = _itemText(ocr, i);
      if (text == null) continue;
      if (items.any((it) => it.toUpperCase() == text.toUpperCase())) continue;
      items.add(text);
      first ??= lines[i];
      if (items.length == 2) break;
    }
    if (items.isNotEmpty) {
      return _desc(items.join(', '), categoryId == 'otc' ? 0.45 : 0.35, first);
    }
  }

  // 4. Service lines on bills and invoices.
  final services = <String>[];
  OcrLine? first;
  for (final line in lines) {
    final norm = _norm(line.text);
    if (!_serviceWords.hasMatch(norm) || _descNoise.hasMatch(norm)) continue;
    final value = _cleanDesc(line.text);
    if (_letters(value) < 4) continue;
    if (services.any((s) => s.toUpperCase() == value.toUpperCase())) continue;
    services.add(value);
    first ??= line;
    if (services.length == 2) break;
  }
  if (services.isNotEmpty) {
    var joined = services.join(', ');
    if (joined.length > maxDescriptionLength) joined = services.first;
    return _desc(joined, 0.5, first);
  }
  return null;
}

/// The item name on a priced receipt line (text before the price), or null
/// when line [i] is a total, tender, header or otherwise not an item.
String? _itemText(OcrResult ocr, int i) {
  final line = ocr.lines[i];
  final norm = _norm(line.text);
  if (_amountExclude.hasMatch(norm) ||
      _tenderLine.hasMatch(norm) ||
      _amountLabels.any((l) => l.pattern.hasMatch(norm)) ||
      _descNoise.hasMatch(norm)) {
    return null;
  }
  var name = line.text;
  final amounts = findAmounts(line.text);
  if (amounts.isNotEmpty) {
    name = line.text.substring(0, amounts.first.start);
  } else {
    // Price in its own box to the right.
    final right = _rightOf(ocr, i);
    final priced = right.any(
      (j) =>
          findAmounts(ocr.lines[j].text).isNotEmpty &&
          _letters(ocr.lines[j].text) <= 2,
    );
    if (!priced) return null;
  }
  final cleaned = _cleanDesc(name.replaceAll(RegExp(r'^\s*\d{6,}\s*'), ''));
  if (_letters(cleaned) < 3) return null;
  return cleaned;
}
