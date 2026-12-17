import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/ai/suggestions.dart';

/// The local-LLM [Suggester] when it may run (AI mode is `llm`, the model
/// is downloaded, and the platform supports it), otherwise null.
///
/// #43/#45 replace this placeholder with the llama.cpp suggester.
final Provider<Suggester?> llmSuggesterProvider = Provider<Suggester?>(
  (ref) => null,
);
