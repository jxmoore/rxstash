import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/ai/ai_settings.dart';
import 'package:rxstash/ai/llm/llm_models.dart';
import 'package:rxstash/ai/llm/llm_runtime.dart';
import 'package:rxstash/ai/llm/llm_runtime_host.dart';
import 'package:rxstash/ai/llm/llm_suggester.dart';
import 'package:rxstash/ai/llm/model_manager.dart';
import 'package:rxstash/ai/llm/receipt_prompt.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestion_service.dart';
import 'package:rxstash/ai/suggestions.dart';

import '../ocr_helpers.dart';
import 'fake_llm.dart';

final OcrResult _receipt = ocrOf([
  'Walgreens',
  '11/29/2026 3:45 PM',
  'IBUPROFEN 200MG 100CT  9.99',
  'TOTAL  9.99',
]);

String _goodReply(String _) => jsonEncode({
  'serviceDate': '2026-11-29',
  'provider': 'Walgreens',
  'description': 'Ibuprofen 200mg',
  'amount': 9.99,
  'category': 'otc',
});

class _FixedAiSettings extends AiSettingsNotifier {
  new(this._settings);

  final AiSettings _settings;

  @override
  Future<AiSettings> build() async => _settings;
}

class _FakeModelManager implements ModelManager {
  final Map<String, StreamController<ModelStatus>> _controllers = {};

  StreamController<ModelStatus> controllerFor(LlmModelSpec model) =>
      _controllers.putIfAbsent(model.id, StreamController.broadcast);

  void emit(LlmModelSpec model, ModelStatus status) =>
      controllerFor(model).add(status);

  @override
  Stream<ModelStatus> watch(LlmModelSpec model) => controllerFor(model).stream;

  @override
  Future<ModelStatus> status(LlmModelSpec model) async => const ModelMissing();

  @override
  Future<void> download(LlmModelSpec model) async {}

  @override
  Future<void> cancel(LlmModelSpec model) async {}

  @override
  Future<void> delete(LlmModelSpec model) async {}
}

void main() {
  group('LlmSuggester', () {
    test('sends the prompt and schema, returns llm suggestions', () async {
      final runtime = FakeLlmRuntime(reply: _goodReply);
      final suggester = LlmSuggester(
        runtime: runtime,
        modelId: 'qwen',
        clock: () => DateTime(2026, 12),
      );

      final s = await suggester.suggest(_receipt);

      expect(runtime.systems.single, receiptSystemPrompt);
      expect(runtime.users.single, receiptUserPrompt(_receipt));
      expect(runtime.lastSchema, same(receiptJsonSchema));
      expect(runtime.lastMaxTokens, LlmSuggester.defaultMaxTokens);
      expect(s.llmModelId, 'qwen');
      expect(s.serviceDate!.value, DateTime(2026, 11, 29));
      expect(s.amountCents!.value, 999);
      expect(s.amountCents!.source, SuggestionSource.llm);
      expect(s.categoryId!.value, 'otc');
      expect(s.provider!.value, 'Walgreens');
    });

    test('skips the model for empty OCR', () async {
      final runtime = FakeLlmRuntime(reply: _goodReply);
      final s = await LlmSuggester(
        runtime: runtime,
        modelId: 'm',
      ).suggest(OcrResult.empty);
      expect(s.isEmpty, isTrue);
      expect(runtime.users, isEmpty);
    });

    test('throws on garbage, so the service keeps the heuristics', () async {
      final llm = LlmSuggester(
        runtime: FakeLlmRuntime(reply: (_) => 'no json here'),
        modelId: 'm',
      );
      await expectLater(llm.suggest(_receipt), throwsFormatException);

      final service = SuggestionService(
        const UnavailableOcrEngine(),
        slowSuggesters: [llm],
      );
      final merged = await service.suggestFromOcr(_receipt);
      expect(merged.amountCents!.source, SuggestionSource.heuristic);
      expect(merged.llmModelId, isNull);
    });

    test('merges with the heuristics in the service', () async {
      final service = SuggestionService(
        const UnavailableOcrEngine(),
        slowSuggesters: [
          LlmSuggester(
            runtime: FakeLlmRuntime(reply: _goodReply),
            modelId: 'qwen',
            clock: () => DateTime(2026, 12),
          ),
        ],
      );
      final results = await service
          .suggestFromOcrProgressively(_receipt)
          .toList();
      expect(results, hasLength(2));
      expect(results.first.llmModelId, isNull);
      expect(results.last.llmModelId, 'qwen');
      expect(results.last.categoryId!.value, 'otc');
    });
  });

  group('llmSuggesterProvider', () {
    late _FakeModelManager manager;
    late FakeLlmRuntimeLoader loader;

    ProviderContainer containerFor(AiSettings settings) {
      final c = ProviderContainer(
        overrides: [
          aiSettingsProvider.overrideWith(() => _FixedAiSettings(settings)),
          modelManagerProvider.overrideWithValue(manager),
          llmRuntimeLoaderProvider.overrideWithValue(loader),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    Future<Suggester?> settle(ProviderContainer c) async {
      c.listen(llmSuggesterProvider, (_, _) {});
      await c.read(aiSettingsProvider.future);
      await Future<void>.delayed(Duration.zero);
      final s = c.read(llmSuggesterProvider);
      return s;
    }

    setUp(() {
      manager = _FakeModelManager();
      loader = FakeLlmRuntimeLoader();
    });

    const llm = AiSettings(mode: AiMode.llm);

    test('null unless the mode is llm', () async {
      for (final mode in [AiMode.off, AiMode.heuristics]) {
        final c = containerFor(AiSettings(mode: mode));
        await settle(c);
        manager.emit(
          defaultLlmModel,
          const ModelReady(path: 'm.gguf', sizeBytes: 1),
        );
        await Future<void>.delayed(Duration.zero);
        expect(c.read(llmSuggesterProvider), isNull, reason: mode.name);
      }
    });

    test('null until the selected model is ready', () async {
      final c = containerFor(llm);
      expect(await settle(c), isNull);

      manager.emit(
        defaultLlmModel,
        const ModelDownloading(receivedBytes: 1, totalBytes: 2),
      );
      await Future<void>.delayed(Duration.zero);
      expect(c.read(llmSuggesterProvider), isNull);

      // Another model being ready doesn't count.
      final other = llmModels.firstWhere((m) => m.id != defaultLlmModelId);
      manager.emit(other, const ModelReady(path: 'o.gguf', sizeBytes: 1));
      await Future<void>.delayed(Duration.zero);
      expect(c.read(llmSuggesterProvider), isNull);

      manager.emit(
        defaultLlmModel,
        const ModelReady(path: 'm.gguf', sizeBytes: 1),
      );
      await Future<void>.delayed(Duration.zero);
      final s = c.read(llmSuggesterProvider);
      expect(s, isA<MonitoredLlmSuggester>());
      final suggester = (s! as MonitoredLlmSuggester).inner as LlmSuggester;
      expect(suggester.modelId, defaultLlmModelId);
      final host = suggester.runtime as LlmRuntimeHost;
      expect(host.modelPath, 'm.gguf');
      expect(host.loader, same(loader));
    });

    test('null when the platform has no runtime', () async {
      loader = FakeLlmRuntimeLoader(isSupported: false);
      final c = containerFor(llm);
      await settle(c);
      manager.emit(
        defaultLlmModel,
        const ModelReady(path: 'm.gguf', sizeBytes: 1),
      );
      await Future<void>.delayed(Duration.zero);
      expect(c.read(llmSuggesterProvider), isNull);
    });

    test('keeps one host per model file; frees it when not ready', () async {
      final c = containerFor(llm);
      await settle(c);
      manager.emit(
        defaultLlmModel,
        const ModelReady(path: 'm.gguf', sizeBytes: 1),
      );
      await Future<void>.delayed(Duration.zero);
      final first =
          (c.read(llmSuggesterProvider)! as MonitoredLlmSuggester).inner
              as LlmSuggester;
      final host = first.runtime as LlmRuntimeHost;

      // Another "ready" for the same file keeps the loaded model.
      manager.emit(
        defaultLlmModel,
        const ModelReady(path: 'm.gguf', sizeBytes: 1),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        (c.read(llmSuggesterProvider)! as MonitoredLlmSuggester).inner,
        same(first),
      );
      expect(host.isDisposed, isFalse);

      // Deleted: the suggester goes away and the host is disposed.
      manager.emit(defaultLlmModel, const ModelMissing());
      await Future<void>.delayed(Duration.zero);
      expect(c.read(llmSuggesterProvider), isNull);
      expect(host.isDisposed, isTrue);
    });

    test('the app service runs the llm as a slow suggester', () async {
      final c = ProviderContainer(
        overrides: [
          aiSettingsProvider.overrideWith(() => _FixedAiSettings(llm)),
          modelManagerProvider.overrideWithValue(manager),
          llmRuntimeLoaderProvider.overrideWithValue(loader),
          ocrEngineProvider.overrideWithValue(const UnavailableOcrEngine()),
        ],
      );
      addTearDown(c.dispose);
      c.listen(suggestionServiceProvider, (_, _) {});
      await c.read(aiSettingsProvider.future);
      await Future<void>.delayed(Duration.zero);
      manager.emit(
        defaultLlmModel,
        const ModelReady(path: 'm.gguf', sizeBytes: 1),
      );
      await Future<void>.delayed(Duration.zero);
      final service = c.read(suggestionServiceProvider);
      expect(service.hasSlowSuggesters, isTrue);
      expect(service.slowTimeout, SuggestionService.llmTimeout);
    });
  });
}
