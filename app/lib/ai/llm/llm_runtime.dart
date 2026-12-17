import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/ai/llm/llamadart_runtime.dart';

/// A loaded local language model (#43).
///
/// Implementations run inference off the UI isolate.
abstract interface class LlmRuntime {
  /// Generates a reply to [user] (with [system] instructions) constrained
  /// to JSON matching [jsonSchema], and returns the raw JSON text.
  ///
  /// Throws on failure; callers apply their own timeouts.
  Future<String> generateJson({
    required String system,
    required String user,
    required Map<String, Object?> jsonSchema,
    int maxTokens = 256,
  });

  /// Frees the model's memory. The runtime can't be used afterwards.
  Future<void> dispose();
}

/// Loads a GGUF model file into an [LlmRuntime].
abstract interface class LlmRuntimeLoader {
  /// Whether this platform can run local models at all.
  bool get isSupported;

  Future<LlmRuntime> load(String modelPath);
}

/// A loader for platforms (and tests) with no local LLM.
class UnsupportedLlmRuntimeLoader implements LlmRuntimeLoader {
  const new();

  @override
  bool get isSupported => false;

  @override
  Future<LlmRuntime> load(String modelPath) =>
      Future.error(UnsupportedError('No local LLM on this platform'));
}

/// The app's loader: llama.cpp (through llamadart) on Android and Windows
/// (#43), [UnsupportedLlmRuntimeLoader] elsewhere (including Linux CI).
final Provider<LlmRuntimeLoader> llmRuntimeLoaderProvider =
    Provider<LlmRuntimeLoader>((ref) {
      const llama = LlamadartRuntimeLoader();
      return llama.isSupported ? llama : const UnsupportedLlmRuntimeLoader();
    });
