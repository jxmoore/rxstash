import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/ai/llm/llm_models.dart';
import 'package:rxstash/features/settings/app_settings_store.dart';

/// How much on-device AI the app uses to pre-fill new receipts (#47).
enum AiMode {
  /// No OCR, no suggestions: the form starts empty.
  off,

  /// OCR plus the rule-based parser. Fast, no download.
  heuristics,

  /// OCR, the parser, and the local LLM once its model is downloaded.
  llm;

  String get label => switch (this) {
    AiMode.off => 'Off',
    AiMode.heuristics => 'Text recognition only',
    AiMode.llm => 'Text recognition + local AI model',
  };
}

/// AI settings, kept under `ai` in `settings.json`.
@immutable
class AiSettings {
  const new({this.mode = AiMode.heuristics, this.modelId = defaultLlmModelId});

  factory fromJson(Map<String, Object?> json) {
    final mode = AiMode.values.asNameMap()[json['mode']];
    final modelId = json['modelId'];
    return AiSettings(
      mode: mode ?? AiMode.heuristics,
      modelId: modelId is String && llmModelById(modelId) != null
          ? modelId
          : defaultLlmModelId,
    );
  }

  final AiMode mode;

  /// The [LlmModelSpec.id] used when [mode] is [AiMode.llm].
  final String modelId;

  LlmModelSpec get model => llmModelById(modelId) ?? defaultLlmModel;

  AiSettings copyWith({AiMode? mode, String? modelId}) =>
      AiSettings(mode: mode ?? this.mode, modelId: modelId ?? this.modelId);

  Map<String, Object?> toJson() => {'mode': mode.name, 'modelId': modelId};

  @override
  bool operator ==(Object other) =>
      other is AiSettings && other.mode == mode && other.modelId == modelId;

  @override
  int get hashCode => Object.hash(mode, modelId);
}

/// AI settings, loaded from [appSettingsStoreProvider].
class AiSettingsNotifier extends AsyncNotifier<AiSettings> {
  @override
  Future<AiSettings> build() async {
    final store = await ref.watch(appSettingsStoreProvider.future);
    return await store.readAi();
  }

  Future<void> _pending = Future<void>.value();

  /// Applies [apply] to the current settings, then saves and publishes the
  /// result. Changes run one at a time, each on top of the previous one.
  Future<void> change(AiSettings Function(AiSettings current) apply) {
    final run = _pending.then((_) async {
      final store = await ref.read(appSettingsStoreProvider.future);
      final current = state.value ?? await future;
      final next = apply(current);
      state = AsyncData(next);
      await store.writeAi(next);
    });
    _pending = run.catchError((Object _) {});
    return run;
  }
}

final AsyncNotifierProvider<AiSettingsNotifier, AiSettings> aiSettingsProvider =
    AsyncNotifierProvider<AiSettingsNotifier, AiSettings>(
      AiSettingsNotifier.new,
    );
