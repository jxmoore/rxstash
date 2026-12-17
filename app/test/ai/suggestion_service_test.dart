import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/ai/heuristic_parser.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestion_service.dart';
import 'package:rxstash/ai/suggestions.dart';

import 'ocr_helpers.dart';

class MapOcrEngine implements OcrEngine {
  new(this.pages);

  final Map<String, OcrResult> pages;
  final List<String> calls = [];

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<OcrResult> recognize(String imagePath) async {
    calls.add(imagePath);
    return pages[imagePath] ?? OcrResult.empty;
  }
}

class FailingOcrEngine implements OcrEngine {
  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<OcrResult> recognize(String imagePath) async =>
      throw StateError('camera on fire');
}

class HangingOcrEngine implements OcrEngine {
  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<OcrResult> recognize(String imagePath) =>
      Completer<OcrResult>().future;
}

class ThrowingSuggester implements Suggester {
  @override
  Future<ReceiptSuggestions> suggest(OcrResult ocr) async =>
      throw Exception('model crashed');
}

class FixedSuggester implements Suggester {
  new(this.result);

  final ReceiptSuggestions result;
  OcrResult? seen;

  @override
  Future<ReceiptSuggestions> suggest(OcrResult ocr) async {
    seen = ocr;
    return result;
  }
}

/// Answers once [release] completes (never, if it doesn't).
class GatedSuggester implements Suggester {
  new(this.result);

  final ReceiptSuggestions result;
  final Completer<void> release = Completer<void>();

  @override
  Future<ReceiptSuggestions> suggest(OcrResult ocr) async {
    await release.future;
    return result;
  }
}

const ReceiptSuggestions llmProvider = ReceiptSuggestions(
  provider: FieldSuggestion(
    value: 'CVS',
    confidence: 0.99,
    source: SuggestionSource.llm,
  ),
  llmModelId: 'tiny-model',
);

final DateTime now = DateTime(2026, 12, 15);

final OcrResult page1 = ocrOf([
  'CVS pharmacy',
  'RX# 6012345   Date Filled: 11/03/2026',
  'ATORVASTATIN 20MG TAB',
]);
final OcrResult page2 = ocrOf([r'Your Copay   $12.50']);

void main() {
  HeuristicSuggester heuristic() => HeuristicSuggester(clock: () => now);

  test('OCRs pages in order, concatenates, and suggests', () async {
    final engine = MapOcrEngine({'a.jpg': page1, 'b.jpg': page2});
    final service = SuggestionService(engine, suggesters: [heuristic()]);
    final s = await service.suggest(['a.jpg', 'b.jpg']);
    expect(engine.calls, ['a.jpg', 'b.jpg']);
    expect(s.provider!.value, 'CVS Pharmacy');
    expect(s.serviceDate!.value, DateTime(2026, 11, 3));
    expect(s.amountCents!.value, 1250);
    expect(s.categoryId!.value, 'pharmacy');
  });

  test('concatenatePages shifts later pages below earlier ones', () {
    final joined = concatenatePages([page1, page2]);
    expect(joined.lines, hasLength(4));
    expect(joined.lines.last.text, contains('Copay'));
    expect(joined.lines.last.top, greaterThan(page1.lines.last.bottom));
    expect(joined.lines.last.top, page2.lines.first.top + page1.imageHeight!);
    expect(concatenatePages([]).isEmpty, isTrue);
    expect(concatenatePages([page1]), same(page1));
  });

  test('a failing OCR engine gives empty suggestions, not an error', () async {
    final service = SuggestionService(FailingOcrEngine());
    expect(await service.suggest(['x.jpg']), isA<ReceiptSuggestions>());
    expect((await service.suggest(['x.jpg'])).isEmpty, isTrue);
  });

  test('a hanging OCR engine times out to empty suggestions', () async {
    final service = SuggestionService(
      HangingOcrEngine(),
      timeout: const Duration(milliseconds: 50),
    );
    expect((await service.suggest(['x.jpg'])).isEmpty, isTrue);
  });

  test('no images or no text gives empty suggestions', () async {
    final service = SuggestionService(MapOcrEngine({}));
    expect((await service.suggest([])).isEmpty, isTrue);
    expect((await service.suggest(['blank.jpg'])).isEmpty, isTrue);
  });

  test('a failing suggester does not spoil the others', () async {
    final engine = MapOcrEngine({'a.jpg': page1});
    final service = SuggestionService(
      engine,
      suggesters: [heuristic(), ThrowingSuggester()],
    );
    final s = await service.suggest(['a.jpg']);
    expect(s.provider!.value, 'CVS Pharmacy');
  });

  test('only failing suggesters gives empty suggestions', () async {
    final service = SuggestionService(
      MapOcrEngine({'a.jpg': page1}),
      suggesters: [ThrowingSuggester()],
    );
    expect((await service.suggest(['a.jpg'])).isEmpty, isTrue);
  });

  test('extra suggesters are merged, higher confidence winning', () async {
    final llm = FixedSuggester(
      const ReceiptSuggestions(
        provider: FieldSuggestion(
          value: 'CVS',
          confidence: 0.99,
          source: SuggestionSource.llm,
        ),
        amountCents: FieldSuggestion(
          value: 999,
          confidence: 0.1,
          source: SuggestionSource.llm,
        ),
      ),
    );
    final service = SuggestionService(
      MapOcrEngine({'a.jpg': page1, 'b.jpg': page2}),
      suggesters: [heuristic(), llm],
    );
    final s = await service.suggest(['a.jpg', 'b.jpg']);
    expect(llm.seen!.lines, hasLength(4));
    expect(s.provider!.value, 'CVS');
    expect(s.provider!.source, SuggestionSource.llm);
    expect(s.amountCents!.value, 1250);
  });

  test('suggestionServiceProvider uses ocrEngineProvider', () async {
    final container = ProviderContainer(
      overrides: [
        ocrEngineProvider.overrideWithValue(MapOcrEngine({'a.jpg': page1})),
      ],
    );
    addTearDown(container.dispose);
    final s = await container.read(suggestionServiceProvider).suggest([
      'a.jpg',
    ]);
    expect(s.provider!.value, 'CVS Pharmacy');
  });

  test('unavailable OCR gives empty suggestions', () async {
    final container = ProviderContainer(
      overrides: [
        ocrEngineProvider.overrideWithValue(const UnavailableOcrEngine()),
      ],
    );
    addTearDown(container.dispose);
    final s = await container.read(suggestionServiceProvider).suggest([
      'a.jpg',
    ]);
    expect(s.isEmpty, isTrue);
  });

  group('suggestProgressively', () {
    test('emits the fast result first, then the merged slow one', () async {
      final slow = GatedSuggester(llmProvider);
      final service = SuggestionService(
        MapOcrEngine({'a.jpg': page1, 'b.jpg': page2}),
        suggesters: [heuristic()],
        slowSuggesters: [slow],
      );
      expect(service.hasSlowSuggesters, isTrue);
      final seen = <ReceiptSuggestions>[];
      final done = Completer<void>();
      service
          .suggestProgressively(['a.jpg', 'b.jpg'])
          .listen(seen.add, onDone: done.complete);

      await pumpEventQueue();
      expect(seen, hasLength(1));
      expect(seen.first.provider!.value, 'CVS Pharmacy');
      expect(seen.first.provider!.source, SuggestionSource.heuristic);
      expect(seen.first.llmModelId, isNull);
      expect(done.isCompleted, isFalse);

      slow.release.complete();
      await done.future;
      expect(seen, hasLength(2));
      expect(seen.last.provider!.value, 'CVS');
      expect(seen.last.provider!.source, SuggestionSource.llm);
      expect(seen.last.llmModelId, 'tiny-model');
      // Fields the slow pass didn't touch keep the fast values.
      expect(seen.last.amountCents!.value, 1250);
    });

    test('a slow suggester that times out leaves only the fast result', () {
      final service = SuggestionService(
        MapOcrEngine({'a.jpg': page1}),
        suggesters: [heuristic()],
        slowSuggesters: [GatedSuggester(llmProvider)],
        slowTimeout: const Duration(milliseconds: 50),
      );
      expect(
        service.suggestProgressively(['a.jpg']),
        emitsInOrder([
          isA<ReceiptSuggestions>().having(
            (s) => s.provider?.value,
            'provider',
            'CVS Pharmacy',
          ),
          emitsDone,
        ]),
      );
    });

    test('a slow pass that finds nothing adds no second emission', () {
      final service = SuggestionService(
        MapOcrEngine({'a.jpg': page1}),
        suggesters: [heuristic()],
        slowSuggesters: [FixedSuggester(ReceiptSuggestions.empty)],
      );
      expect(
        service.suggestProgressively(['a.jpg']),
        emitsInOrder([isA<ReceiptSuggestions>(), emitsDone]),
      );
    });

    test('only the slow pass finding something emits once', () {
      final service = SuggestionService(
        MapOcrEngine({'a.jpg': page1}),
        suggesters: [FixedSuggester(ReceiptSuggestions.empty)],
        slowSuggesters: [FixedSuggester(llmProvider)],
      );
      expect(
        service.suggestProgressively(['a.jpg']),
        emitsInOrder([
          isA<ReceiptSuggestions>().having(
            (s) => s.llmModelId,
            'llmModelId',
            'tiny-model',
          ),
          emitsDone,
        ]),
      );
    });

    test('nothing found emits nothing', () {
      final blank = SuggestionService(
        MapOcrEngine({}),
        suggesters: [heuristic()],
        slowSuggesters: [FixedSuggester(llmProvider)],
      );
      expect(blank.suggestProgressively(['blank.jpg']), emitsDone);
      final nothing = SuggestionService(
        MapOcrEngine({
          'a.jpg': ocrOf(['zzz']),
        }),
        suggesters: [FixedSuggester(ReceiptSuggestions.empty)],
        slowSuggesters: [FixedSuggester(ReceiptSuggestions.empty)],
      );
      expect(nothing.suggestProgressively(['a.jpg']), emitsDone);
      expect(blank.suggestProgressively([]), emitsDone);
    });

    test('a disabled service emits nothing and runs no OCR', () {
      final service = SuggestionService.disabled();
      expect(service.isEnabled, isFalse);
      expect(service.suggestProgressively(['a.jpg']), emitsDone);
    });
  });
}
