import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/ai/ai_settings.dart';
import 'package:rxstash/ai/heuristic_parser.dart';
import 'package:rxstash/ai/llm/llm_health.dart';
import 'package:rxstash/ai/llm/llm_suggester.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestions.dart';

/// Runs on-device OCR over a receipt's pages and turns the text into merged
/// field suggestions. Never throws: any failure yields
/// [ReceiptSuggestions.empty] (or whatever the healthy suggesters produced).
///
/// `suggesters` are fast (the rule-based parser); `slowSuggesters` (the
/// local LLM) get their own, usually longer, [slowTimeout]. When a slow
/// suggester fails or times out, the fast results stand.
class SuggestionService {
  new(
    this._ocr, {
    List<Suggester> suggesters = const [HeuristicSuggester()],
    List<Suggester> slowSuggesters = const [],
    this.timeout = defaultTimeout,
    this.slowTimeout = defaultSlowTimeout,
  }) : _suggesters = List.unmodifiable(suggesters),
       _slowSuggesters = List.unmodifiable(slowSuggesters);

  /// A service that suggests nothing (AI turned off).
  factory disabled() =>
      SuggestionService(const UnavailableOcrEngine(), suggesters: const []);

  static const Duration defaultTimeout = Duration(seconds: 20);
  static const Duration defaultSlowTimeout = Duration(seconds: 15);

  /// Limit for the local LLM on this platform. A phone CPU needs several
  /// seconds to load a 1 GB model and tens of seconds for a long receipt's
  /// prompt; a desktop is a few times faster. Tune from the on-device
  /// benchmark (`lib/ai/llm/llm_debug_main.dart`).
  static Duration get llmTimeout => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => const Duration(seconds: 45),
    _ => const Duration(seconds: 30),
  };

  final OcrEngine _ocr;
  final List<Suggester> _suggesters;
  final List<Suggester> _slowSuggesters;

  /// Limit for the OCR stage (all pages), and separately for each fast
  /// suggester.
  final Duration timeout;

  /// Limit for each slow suggester.
  final Duration slowTimeout;

  bool get isEnabled => _suggesters.isNotEmpty || _slowSuggesters.isNotEmpty;

  /// Whether a slow suggester (the local LLM) will run.
  bool get hasSlowSuggesters => _slowSuggesters.isNotEmpty;

  /// OCRs [imagePaths] (pages in order), then runs every suggester and
  /// returns the merged result once all are done.
  Future<ReceiptSuggestions> suggest(List<String> imagePaths) async {
    var last = ReceiptSuggestions.empty;
    await for (final s in suggestProgressively(imagePaths)) {
      last = s;
    }
    return last;
  }

  /// OCRs [imagePaths] once, then emits the fast suggesters' merged result,
  /// and again (merged with them) once the slow suggesters finish, if they
  /// added anything. Emits nothing when there is nothing to suggest.
  Stream<ReceiptSuggestions> suggestProgressively(
    List<String> imagePaths,
  ) async* {
    if (imagePaths.isEmpty || !isEnabled) return;
    final OcrResult ocr;
    try {
      ocr = await _recognizeAll(imagePaths).timeout(timeout);
    } on Object catch (e) {
      debugPrint('SuggestionService: OCR failed: $e');
      return;
    }
    yield* suggestFromOcrProgressively(ocr);
  }

  /// Runs every suggester on [ocr] and merges their results.
  Future<ReceiptSuggestions> suggestFromOcr(OcrResult ocr) async {
    var last = ReceiptSuggestions.empty;
    await for (final s in suggestFromOcrProgressively(ocr)) {
      last = s;
    }
    return last;
  }

  /// Like [suggestProgressively], from OCR text already read.
  Stream<ReceiptSuggestions> suggestFromOcrProgressively(OcrResult ocr) async* {
    if (ocr.isEmpty || !isEnabled) return;
    // Start the slow ones at once, so they run while the fast ones do.
    final slow = _slowSuggesters.isEmpty
        ? null
        : Future.wait([
            for (final s in _slowSuggesters) _safeSuggest(s, ocr, slowTimeout),
          ]);
    final fast = _merge(
      await Future.wait([
        for (final s in _suggesters) _safeSuggest(s, ocr, timeout),
      ]),
    );
    if (!fast.isEmpty) yield fast;
    if (slow == null) return;
    final slowResults = await slow;
    if (slowResults.every((r) => r.isEmpty)) return;
    yield _merge([fast, ...slowResults]);
  }

  static ReceiptSuggestions _merge(List<ReceiptSuggestions> results) =>
      results.fold<ReceiptSuggestions>(
        ReceiptSuggestions.empty,
        (merged, r) => merged.merge(r),
      );

  Future<ReceiptSuggestions> _safeSuggest(
    Suggester s,
    OcrResult ocr,
    Duration limit,
  ) async {
    try {
      return await s.suggest(ocr).timeout(limit);
    } on Object catch (e) {
      debugPrint('SuggestionService: ${s.runtimeType} failed: $e');
      return ReceiptSuggestions.empty;
    }
  }

  Future<OcrResult> _recognizeAll(List<String> paths) async {
    final pages = <OcrResult>[];
    for (final path in paths) {
      pages.add(await _ocr.recognize(path));
    }
    return concatenatePages(pages);
  }
}

/// Joins pages into one result: lines keep page order, and each page's boxes
/// are shifted down below the previous page so "below"/"same row" still work.
OcrResult concatenatePages(List<OcrResult> pages) {
  if (pages.isEmpty) return OcrResult.empty;
  if (pages.length == 1) return pages.single;
  final lines = <OcrLine>[];
  var offset = 0.0;
  var maxWidth = 0;
  for (final page in pages) {
    for (final l in page.lines) {
      lines.add(
        OcrLine(
          text: l.text,
          left: l.left,
          top: l.top + offset,
          width: l.width,
          height: l.height,
          confidence: l.confidence,
        ),
      );
    }
    final linesBottom = page.lines.fold<double>(
      0,
      (m, l) => math.max(m, l.bottom),
    );
    offset += math.max(page.imageHeight?.toDouble() ?? 0, linesBottom);
    maxWidth = math.max(maxWidth, page.imageWidth ?? 0);
  }
  return OcrResult(
    lines: lines,
    imageWidth: maxWidth == 0 ? null : maxWidth,
    imageHeight: offset == 0 ? null : offset.ceil(),
  );
}

/// The app's [SuggestionService], built from the AI settings (#47): off
/// suggests nothing; otherwise OCR and the rule-based parser, plus the
/// local LLM when [llmSuggesterProvider] offers one and it hasn't been too
/// slow ([llmHealthProvider]).
///
/// While the settings load, the heuristics-only service is used.
final Provider<SuggestionService> suggestionServiceProvider =
    Provider<SuggestionService>((ref) {
      final mode =
          ref.watch(aiSettingsProvider).value?.mode ?? AiMode.heuristics;
      if (mode == AiMode.off) return SuggestionService.disabled();
      // After repeated slow runs the LLM is skipped for this session.
      final fellBack = ref.watch(llmHealthProvider.select((h) => h.fellBack));
      final llm = mode == AiMode.llm && !fellBack
          ? ref.watch(llmSuggesterProvider)
          : null;
      return SuggestionService(
        ref.watch(ocrEngineProvider),
        slowSuggesters: [?llm],
        slowTimeout: SuggestionService.llmTimeout,
      );
    });
