import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/ai/ai_settings.dart';
import 'package:rxstash/ai/llm/device_memory.dart';
import 'package:rxstash/ai/llm/llm_health.dart';
import 'package:rxstash/ai/llm/llm_models.dart';
import 'package:rxstash/ai/llm/llm_runtime.dart';
import 'package:rxstash/ai/llm/llm_runtime_host.dart';
import 'package:rxstash/ai/llm/model_manager.dart';
import 'package:rxstash/ai/llm/receipt_prompt.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestion_service.dart';
import 'package:rxstash/ai/suggestions.dart';

/// Asks the local LLM to fill in the receipt fields (#45).
///
/// Sends the OCR text with [receiptSystemPrompt], constrains the reply to
/// [receiptJsonSchema], and checks each value against the text
/// ([parseReceiptReply]). Throws when the model fails or replies with
/// something unusable; `SuggestionService` then keeps the heuristic result.
class LlmSuggester implements Suggester {
  const new({
    required this.runtime,
    required this.modelId,
    this.maxTokens = defaultMaxTokens,
    this.clock,
  });

  /// How far the model is trusted against the rule-based parser. The eval
  /// (tool/eval/README.md) showed the parser is better at amounts and
  /// categories, so the model's values mostly fill fields the parser left
  /// empty or only guessed (parser guesses are 0.2-0.4).
  static const double llmTrust = 0.5;

  /// A reply is ~60-100 tokens; the schema's length limits keep it under
  /// this.
  static const int defaultMaxTokens = 200;

  final LlmRuntime runtime;

  /// The `LlmModelSpec.id` of the loaded model, recorded on the result.
  final String modelId;
  final int maxTokens;

  /// "Now", for rejecting future dates; defaults to [DateTime.now].
  final DateTime Function()? clock;

  @override
  Future<ReceiptSuggestions> suggest(OcrResult ocr) async {
    if (ocr.isEmpty) return ReceiptSuggestions.empty;
    final reply = await runtime.generateJson(
      system: receiptSystemPrompt,
      user: receiptUserPrompt(ocr),
      jsonSchema: receiptJsonSchema,
      maxTokens: maxTokens,
    );
    return parseReceiptReply(
      reply,
      ocr,
      modelId: modelId,
      now: clock?.call(),
    ).scaled(llmTrust);
  }
}

/// The local-LLM [Suggester] when it may run (AI mode is `llm`, the
/// selected model is downloaded, and the platform supports it), otherwise
/// null.
///
/// Owns an [LlmRuntimeHost] for the model file, which keeps the model
/// loaded between receipts; it's disposed (freeing the model) when any of
/// those conditions change.
final Provider<Suggester?> llmSuggesterProvider = Provider<Suggester?>((ref) {
  final settings = ref.watch(aiSettingsProvider).value;
  if (settings == null || settings.mode != AiMode.llm) return null;
  final loader = ref.watch(llmRuntimeLoaderProvider);
  if (!loader.isSupported) return null;
  final model = settings.model;
  // Only the path matters: progress updates and repeated "ready" events
  // must not reload the model.
  final path = ref.watch(
    modelStatusProvider(model).select(
      (s) => switch (s.value) {
        ModelReady(:final path) => path,
        _ => null,
      },
    ),
  );
  if (path == null) return null;
  final host = LlmRuntimeHost(loader: loader, modelPath: path);
  ref.onDispose(() => unawaited(host.dispose()));
  return MonitoredLlmSuggester(
    LlmSuggester(runtime: host, modelId: model.id),
    model: model,
    memory: ref.watch(deviceMemoryProvider),
    health: ref.read(llmHealthProvider.notifier),
    isLoaded: () => host.isLoaded,
  );
});

/// Wraps the LLM suggester: skips it when the model isn't loaded and the
/// device lacks the memory for it, and reports every run's duration (and
/// time-outs) to [LlmHealthNotifier] so the app can fall back to
/// heuristics when the model is too slow (#47).
class MonitoredLlmSuggester implements Suggester {
  new(
    this._inner, {
    required this.model,
    required this.memory,
    required this.health,
    required this.isLoaded,
    Duration? timeout,
  }) : timeout = timeout ?? _defaultTimeout();

  final Suggester _inner;

  /// The wrapped suggester.
  Suggester get inner => _inner;

  final LlmModelSpec model;
  final DeviceMemory memory;
  final LlmHealthNotifier health;
  final bool Function() isLoaded;

  /// Just under `SuggestionService.llmTimeout`, so a time-out is recorded
  /// here before the service gives up on the result.
  final Duration timeout;

  static Duration _defaultTimeout() =>
      SuggestionService.llmTimeout - const Duration(seconds: 1);

  @override
  Future<ReceiptSuggestions> suggest(OcrResult ocr) async {
    if (!isLoaded() && !await memory.hasMemoryFor(model)) {
      return ReceiptSuggestions.empty;
    }
    final watch = Stopwatch()..start();
    try {
      final result = await _inner.suggest(ocr).timeout(timeout);
      health.record(watch.elapsed);
      return result;
    } on TimeoutException {
      health.record(watch.elapsed, timedOut: true);
      rethrow;
    }
  }
}
