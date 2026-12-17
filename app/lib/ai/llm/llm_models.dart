import 'package:flutter/foundation.dart';

/// A downloadable GGUF model the local LLM can run (#44, #45).
///
/// Weights are fetched once from [url] into app storage, and the download
/// is only accepted if its SHA-256 matches [sha256]. URLs pin a repository
/// revision, so the file can't change under us.
@immutable
class LlmModelSpec {
  const new({
    required this.id,
    required this.displayName,
    required this.fileName,
    required this.url,
    required this.sizeBytes,
    required this.sha256,
    required this.license,
  });

  /// Stable id, stored in settings.
  final String id;
  final String displayName;

  /// Name of the file in the model folder.
  final String fileName;
  final String url;
  final int sizeBytes;

  /// Lowercase hex SHA-256 of the whole file.
  final String sha256;
  final String license;

  @override
  String toString() => 'LlmModelSpec($id)';
}

/// Models the app can use. The first is the default.
const List<LlmModelSpec> llmModels = [
  LlmModelSpec(
    id: 'qwen2.5-1.5b-instruct-q4_k_m',
    displayName: 'Qwen2.5 1.5B Instruct',
    fileName: 'qwen2.5-1.5b-instruct-q4_k_m.gguf',
    url:
        'https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/'
        '91cad51170dc346986eccefdc2dd33a9da36ead9/'
        'qwen2.5-1.5b-instruct-q4_k_m.gguf',
    sizeBytes: 1117320736,
    sha256: '6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e',
    license: 'Apache 2.0',
  ),
  LlmModelSpec(
    id: 'gemma-3-1b-it-q4_k_m',
    displayName: 'Gemma 3 1B',
    fileName: 'gemma-3-1b-it-Q4_K_M.gguf',
    url:
        'https://huggingface.co/unsloth/gemma-3-1b-it-GGUF/resolve/'
        'f0b45be0aac41bd6a100a4b5734cad5f67255bfb/gemma-3-1b-it-Q4_K_M.gguf',
    sizeBytes: 806058272,
    sha256: '8270790f3ab69fdfe860b7b64008d9a19986d8df7e407bb018184caa08798ebd',
    license: 'Gemma Terms of Use',
  ),
  LlmModelSpec(
    id: 'llama-3.2-1b-instruct-q4_k_m',
    displayName: 'Llama 3.2 1B Instruct',
    fileName: 'Llama-3.2-1B-Instruct-Q4_K_M.gguf',
    url:
        'https://huggingface.co/bartowski/Llama-3.2-1B-Instruct-GGUF/resolve/'
        '067b946cf014b7c697f3654f621d577a3e3afd1c/'
        'Llama-3.2-1B-Instruct-Q4_K_M.gguf',
    sizeBytes: 807694464,
    sha256: '6f85a640a97cf2bf5b8e764087b1e83da0fdb51d7c9fab7d0fece9385611df83',
    license: 'Llama 3.2 Community License',
  ),
  LlmModelSpec(
    id: 'qwen3-1.7b-q4_k_m',
    displayName: 'Qwen3 1.7B',
    fileName: 'Qwen3-1.7B-Q4_K_M.gguf',
    url:
        'https://huggingface.co/unsloth/Qwen3-1.7B-GGUF/resolve/'
        'd7f544eead698dbd1f15126ef60b45a1e1933222/Qwen3-1.7B-Q4_K_M.gguf',
    sizeBytes: 1107409472,
    sha256: 'b139949c5bd74937ad8ed8c8cf3d9ffb1e99c866c823204dc42c0d91fa181897',
    license: 'Apache 2.0',
  ),
];

/// Chosen in #45 from the eval; see tool/eval/README.md.
const String defaultLlmModelId = 'qwen2.5-1.5b-instruct-q4_k_m';

LlmModelSpec get defaultLlmModel => llmModelById(defaultLlmModelId)!;

LlmModelSpec? llmModelById(String id) {
  for (final m in llmModels) {
    if (m.id == id) return m;
  }
  return null;
}
