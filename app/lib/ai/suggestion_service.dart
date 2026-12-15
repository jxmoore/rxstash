import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/ai/heuristic_parser.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestions.dart';

/// Runs on-device OCR over a receipt's pages and turns the text into merged
/// field suggestions. Never throws: any failure yields
/// [ReceiptSuggestions.empty] (or whatever the healthy suggesters produced).
class SuggestionService {
  new(
    this._ocr, {
    List<Suggester> suggesters = const [HeuristicSuggester()],
    this.timeout = defaultTimeout,
  }) : _suggesters = List.unmodifiable(suggesters);

  static const Duration defaultTimeout = Duration(seconds: 20);

  final OcrEngine _ocr;
  final List<Suggester> _suggesters;

  /// Limit for the OCR stage (all pages), and separately for each suggester.
  final Duration timeout;

  /// OCRs [imagePaths] (pages in order), then runs every suggester.
  Future<ReceiptSuggestions> suggest(List<String> imagePaths) async {
    if (imagePaths.isEmpty) return ReceiptSuggestions.empty;
    final OcrResult ocr;
    try {
      ocr = await _recognizeAll(imagePaths).timeout(timeout);
    } on Object catch (e) {
      debugPrint('SuggestionService: OCR failed: $e');
      return ReceiptSuggestions.empty;
    }
    return await suggestFromOcr(ocr);
  }

  /// Runs every suggester on [ocr] and merges their results.
  Future<ReceiptSuggestions> suggestFromOcr(OcrResult ocr) async {
    if (ocr.isEmpty || _suggesters.isEmpty) return ReceiptSuggestions.empty;
    final results = await Future.wait([
      for (final s in _suggesters) _safeSuggest(s, ocr),
    ]);
    return results.fold<ReceiptSuggestions>(
      ReceiptSuggestions.empty,
      (merged, r) => merged.merge(r),
    );
  }

  Future<ReceiptSuggestions> _safeSuggest(Suggester s, OcrResult ocr) async {
    try {
      return await s.suggest(ocr).timeout(timeout);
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

/// The app's [SuggestionService] (heuristics; the local LLM joins in #45).
final Provider<SuggestionService> suggestionServiceProvider =
    Provider<SuggestionService>(
      (ref) => SuggestionService(ref.watch(ocrEngineProvider)),
    );
