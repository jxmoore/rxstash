import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestions.dart';

FieldSuggestion<T> h<T>(T v, double c) => FieldSuggestion(
  value: v,
  confidence: c,
  source: SuggestionSource.heuristic,
);

FieldSuggestion<T> l<T>(T v, double c) =>
    FieldSuggestion(value: v, confidence: c, source: SuggestionSource.llm);

void main() {
  test('empty is empty', () {
    expect(ReceiptSuggestions.empty.isEmpty, isTrue);
    expect(ReceiptSuggestions(provider: h('CVS', 0.5)).isEmpty, isFalse);
  });

  test('merge keeps the higher-confidence value per field', () {
    final a = ReceiptSuggestions(
      provider: h('CVS', 0.9),
      amountCents: h(1250, 0.4),
      description: h('Atorvastatin', 0.7),
    );
    final b = ReceiptSuggestions(
      provider: l('CVS Pharmacy', 0.6),
      amountCents: l(1300, 0.8),
      categoryId: l('pharmacy', 0.5),
    );
    final m = a.merge(b);
    expect(m.provider!.value, 'CVS');
    expect(m.amountCents!.value, 1300);
    expect(m.amountCents!.source, SuggestionSource.llm);
    expect(m.description!.value, 'Atorvastatin');
    expect(m.categoryId!.value, 'pharmacy');
    expect(m.serviceDate, isNull);
  });

  test('llm wins ties, in either merge direction', () {
    final heur = ReceiptSuggestions(provider: h('A', 0.7));
    final llm = ReceiptSuggestions(provider: l('B', 0.7));
    expect(heur.merge(llm).provider!.value, 'B');
    expect(llm.merge(heur).provider!.value, 'B');
  });

  test('same-source tie keeps the receiver', () {
    final a = ReceiptSuggestions(amountCents: h(1, 0.5));
    final b = ReceiptSuggestions(amountCents: h(2, 0.5));
    expect(a.merge(b).amountCents!.value, 1);
  });

  test('merging with empty is identity', () {
    final a = ReceiptSuggestions(
      serviceDate: h(DateTime(2026, 11, 3), 0.8),
      categoryId: h('dental', 0.6),
    );
    final m = a.merge(ReceiptSuggestions.empty);
    expect(m.serviceDate!.value, DateTime(2026, 11, 3));
    expect(m.categoryId!.value, 'dental');
    expect(ReceiptSuggestions.empty.merge(a).categoryId!.value, 'dental');
  });

  test('evidence is kept', () {
    const line = OcrLine(
      text: 'TOTAL 5.00',
      left: 0,
      top: 0,
      width: 1,
      height: 1,
    );
    const s = FieldSuggestion(
      value: 500,
      confidence: 0.8,
      source: SuggestionSource.heuristic,
      evidence: line,
    );
    expect(s.evidence, same(line));
    expect(s.beats(null), isTrue);
  });

  test('default category ids', () {
    expect(defaultCategoryIds, [
      'medical',
      'dental',
      'vision',
      'pharmacy',
      'otc',
      'mental_health',
      'other',
    ]);
  });

  test('scaled multiplies every confidence and keeps the values', () {
    const s = ReceiptSuggestions(
      provider: FieldSuggestion(
        value: 'CVS',
        confidence: 0.8,
        source: SuggestionSource.llm,
      ),
      amountCents: FieldSuggestion(
        value: 500,
        confidence: 0.6,
        source: SuggestionSource.llm,
      ),
      llmModelId: 'm',
    );
    final half = s.scaled(0.5);
    expect(half.provider?.value, 'CVS');
    expect(half.provider?.confidence, closeTo(0.4, 1e-9));
    expect(half.amountCents?.confidence, closeTo(0.3, 1e-9));
    expect(half.llmModelId, 'm');
    expect(half.serviceDate, isNull);
  });
}
