import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/ai/ai_settings.dart';
import 'package:rxstash/ai/llm/llm_runtime.dart';
import 'package:rxstash/ai/llm/llm_runtime_host.dart';
import 'package:rxstash/ai/llm/model_manager.dart';
import 'package:rxstash/ai/llm/receipt_prompt.dart';
import 'package:rxstash/ai/ocr.dart';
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
    return parseReceiptReply(reply, ocr, modelId: modelId, now: clock?.call());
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
  return LlmSuggester(runtime: host, modelId: model.id);
});
