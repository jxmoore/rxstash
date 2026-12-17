import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:llamadart/llamadart.dart';
import 'package:rxstash/ai/llm/llm_runtime.dart';

/// Loads GGUF models with llama.cpp through `llamadart` (#43).
///
/// llamadart runs llama.cpp in its own worker isolate, so loading and
/// generation never block the UI isolate. Inference runs on the CPU on
/// both platforms (Vulkan on Android is experimental, and the build only
/// bundles the CPU backend; see `hooks.user_defines` in `pubspec.yaml`).
class LlamadartRuntimeLoader implements LlmRuntimeLoader {
  const new({this.contextSize = defaultContextSize, this.threads});

  /// Receipts are short and the prompt is truncated to fit (see
  /// `receipt_prompt.dart`), so a small context keeps memory and load time
  /// down.
  static const int defaultContextSize = 2048;

  final int contextSize;

  /// CPU threads; null picks [defaultThreads].
  final int? threads;

  /// Roughly the number of physical (or, on phones, performance) cores:
  /// half the logical processors, between 2 and 8. More threads than that
  /// usually makes llama.cpp slower, not faster.
  static int get defaultThreads =>
      (Platform.numberOfProcessors ~/ 2).clamp(2, 8);

  @override
  bool get isSupported => !kIsWeb && (Platform.isAndroid || Platform.isWindows);

  @override
  Future<LlmRuntime> load(String modelPath) async {
    if (!File(modelPath).existsSync()) {
      throw FileSystemException('Model file not found', modelPath);
    }
    final t = threads ?? defaultThreads;
    final engine = await LlamaEngine.load(
      LlamaModel(ModelSource.path(modelPath)),
      params: ModelParams(
        contextSize: contextSize,
        device: ComputeDevice.cpu,
        numberOfThreads: t,
        numberOfThreadsBatch: t,
      ),
    );
    return LlamadartRuntime(engine);
  }
}

/// A model loaded in llama.cpp.
class LlamadartRuntime implements LlmRuntime {
  new(this._engine);

  final LlamaEngine _engine;

  @override
  Future<String> generateJson({
    required String system,
    required String user,
    required Map<String, Object?> jsonSchema,
    int maxTokens = 256,
  }) async {
    // Converts the schema to a llama.cpp grammar, so the model can only
    // produce JSON of this shape.
    final output = LlamaStructuredOutput<Map<String, dynamic>>.jsonSchema(
      schema: Map<String, dynamic>.of(jsonSchema),
      decoder: (json) => json,
    );
    final text = await _engine
        .create(
          [
            LlamaChatMessage.fromText(role: LlamaChatRole.system, text: system),
            LlamaChatMessage.fromText(role: LlamaChatRole.user, text: user),
          ],
          params: GenerationParams(
            maxTokens: math.max(1, maxTokens),
            // Greedy: the same receipt always gives the same answer.
            temp: 0,
            topK: 1,
            // A repetition penalty fights JSON's repeated quotes and keys.
            penalty: 1,
            seed: 0,
          ),
          // Qwen3 would otherwise think first; the grammar forbids that.
          enableThinking: false,
          responseFormat: output.responseFormat,
        )
        .text();
    return text.trim();
  }

  @override
  Future<void> dispose() => _engine.dispose();
}
