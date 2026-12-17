import 'package:rxstash/ai/ocr.dart';

/// Where a suggestion came from.
enum SuggestionSource { heuristic, llm }

/// Default category ids a suggester may produce.
const List<String> defaultCategoryIds = [
  'medical',
  'dental',
  'vision',
  'pharmacy',
  'otc',
  'mental_health',
  'other',
];

/// A suggested value for one receipt field.
class FieldSuggestion<T> {
  const new({
    required this.value,
    required this.confidence,
    required this.source,
    this.evidence,
  }) : assert(confidence >= 0 && confidence <= 1, 'confidence must be in 0..1');

  final T value;

  /// 0..1; how sure the suggester is.
  final double confidence;

  final SuggestionSource source;

  /// The OCR line the value came from, when there is one.
  final OcrLine? evidence;

  /// Whether this suggestion should replace [other] when merging: higher
  /// confidence wins, and on a tie an LLM suggestion beats a heuristic one.
  bool beats(FieldSuggestion<T>? other) {
    if (other == null) return true;
    if (confidence != other.confidence) return confidence > other.confidence;
    return source == SuggestionSource.llm &&
        other.source != SuggestionSource.llm;
  }

  FieldSuggestion<T> _scaled(double factor) => FieldSuggestion(
    value: value,
    confidence: (confidence * factor).clamp(0, 1),
    source: source,
    evidence: evidence,
  );

  @override
  String toString() =>
      'FieldSuggestion($value, ${confidence.toStringAsFixed(2)}, '
      '${source.name})';
}

/// Suggested values for a receipt's fields; any field may be missing.
class ReceiptSuggestions {
  const new({
    this.serviceDate,
    this.provider,
    this.description,
    this.amountCents,
    this.categoryId,
    this.llmModelId,
  });

  static const ReceiptSuggestions empty = ReceiptSuggestions();

  /// Date only (local midnight).
  final FieldSuggestion<DateTime>? serviceDate;
  final FieldSuggestion<String>? provider;
  final FieldSuggestion<String>? description;
  final FieldSuggestion<int>? amountCents;

  /// One of [defaultCategoryIds] (or a user-defined category id).
  final FieldSuggestion<String>? categoryId;

  /// The local model's id when an LLM suggester contributed.
  final String? llmModelId;

  bool get isEmpty =>
      serviceDate == null &&
      provider == null &&
      description == null &&
      amountCents == null &&
      categoryId == null;

  /// Field by field, keeps the higher-confidence suggestion; on a tie an
  /// `llm` suggestion wins, otherwise this one is kept.
  ReceiptSuggestions merge(ReceiptSuggestions other) => ReceiptSuggestions(
    serviceDate: _pick(serviceDate, other.serviceDate),
    provider: _pick(provider, other.provider),
    description: _pick(description, other.description),
    amountCents: _pick(amountCents, other.amountCents),
    categoryId: _pick(categoryId, other.categoryId),
    llmModelId: llmModelId ?? other.llmModelId,
  );

  /// Every field's confidence multiplied by [factor] (0..1).
  ReceiptSuggestions scaled(double factor) => ReceiptSuggestions(
    serviceDate: serviceDate?._scaled(factor),
    provider: provider?._scaled(factor),
    description: description?._scaled(factor),
    amountCents: amountCents?._scaled(factor),
    categoryId: categoryId?._scaled(factor),
    llmModelId: llmModelId,
  );

  static FieldSuggestion<T>? _pick<T>(
    FieldSuggestion<T>? a,
    FieldSuggestion<T>? b,
  ) {
    if (b == null) return a;
    if (a == null) return b;
    return b.beats(a) ? b : a;
  }

  @override
  String toString() =>
      'ReceiptSuggestions(serviceDate: $serviceDate, provider: $provider, '
      'description: $description, amountCents: $amountCents, '
      'categoryId: $categoryId)';
}

/// Turns OCR text into field suggestions (heuristics in #41, local LLM #45).
abstract interface class Suggester {
  Future<ReceiptSuggestions> suggest(OcrResult ocr);
}
