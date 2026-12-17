import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/ai/ai_settings.dart';
import 'package:rxstash/ai/llm/device_memory.dart';
import 'package:rxstash/ai/llm/llm_health.dart';
import 'package:rxstash/ai/llm/llm_models.dart';
import 'package:rxstash/ai/llm/llm_suggester.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestion_service.dart';
import 'package:rxstash/ai/suggestions.dart';

class FakeMemory implements DeviceMemory {
  const new(this.bytes, {this.fails = false});

  final int? bytes;
  final bool fails;

  @override
  Future<int?> availableBytes() async {
    if (fails) throw StateError('boom');
    return bytes;
  }
}

class NullSuggester implements Suggester {
  @override
  Future<ReceiptSuggestions> suggest(OcrResult ocr) async =>
      ReceiptSuggestions.empty;
}

class LlmModeNotifier extends AiSettingsNotifier {
  @override
  Future<AiSettings> build() async => const AiSettings(mode: AiMode.llm);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LlmHealth', () {
    late ProviderContainer container;
    late LlmHealthNotifier health;

    setUp(() {
      container = ProviderContainer();
      health = container.read(llmHealthProvider.notifier);
    });
    tearDown(() => container.dispose());

    LlmHealth state() => container.read(llmHealthProvider);

    test('records the last run', () {
      expect(state().lastRun, isNull);
      health.record(const Duration(seconds: 3));
      expect(state().lastRun, const Duration(seconds: 3));
      expect(state().runs, 1);
      expect(state().consecutiveSlow, 0);
      expect(state().fellBack, isFalse);
    });

    test('falls back after consecutive timeouts or slow runs', () {
      health
        ..record(const Duration(seconds: 15), timedOut: true)
        ..record(LlmHealth.tooSlow);
      expect(state().fellBack, isFalse);
      health.record(const Duration(seconds: 15), timedOut: true);
      expect(state().fellBack, isTrue);
      expect(state().lastTimedOut, isTrue);
    });

    test('a quick run resets the streak', () {
      health
        ..record(const Duration(seconds: 15), timedOut: true)
        ..record(const Duration(seconds: 15), timedOut: true)
        ..record(const Duration(seconds: 2))
        ..record(const Duration(seconds: 15), timedOut: true);
      expect(state().consecutiveSlow, 1);
      expect(state().fellBack, isFalse);
    });

    test('reset forgets the streak but keeps the last run', () {
      for (var i = 0; i < LlmHealth.fallbackAfter; i++) {
        health.record(const Duration(seconds: 20), timedOut: true);
      }
      health.reset();
      expect(state().fellBack, isFalse);
      expect(state().lastRun, const Duration(seconds: 20));
    });

    test('the suggestion service drops the LLM after the fallback', () {
      final c = ProviderContainer(
        overrides: [
          aiSettingsProvider.overrideWith(LlmModeNotifier.new),
          llmSuggesterProvider.overrideWithValue(NullSuggester()),
          ocrEngineProvider.overrideWithValue(const UnavailableOcrEngine()),
        ],
      );
      addTearDown(c.dispose);
      c.listen(suggestionServiceProvider, (_, _) {});
      return Future(() async {
        await c.read(aiSettingsProvider.future);
        expect(c.read(suggestionServiceProvider).hasSlowSuggesters, isTrue);
        final h = c.read(llmHealthProvider.notifier);
        for (var i = 0; i < LlmHealth.fallbackAfter; i++) {
          h.record(const Duration(seconds: 20), timedOut: true);
        }
        expect(c.read(suggestionServiceProvider).hasSlowSuggesters, isFalse);
      });
    });
  });

  group('hasMemoryFor', () {
    final model = defaultLlmModel;

    test('needs about 1.5x the model size', () async {
      final enough = (model.sizeBytes * 1.5).ceil();
      expect(await FakeMemory(enough).hasMemoryFor(model), isTrue);
      expect(await FakeMemory(enough - 1).hasMemoryFor(model), isFalse);
      expect(await FakeMemory(model.sizeBytes).hasMemoryFor(model), isFalse);
    });

    test('unknown or failing memory allows loading', () async {
      expect(await const FakeMemory(null).hasMemoryFor(model), isTrue);
      expect(
        await const FakeMemory(1, fails: true).hasMemoryFor(model),
        isTrue,
      );
    });

    test('PlatformDeviceMemory reads the rxstash/memory channel', () async {
      const channel = MethodChannel('rxstash/memory');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'availableBytes');
            return 4000000000;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      expect(await const PlatformDeviceMemory().availableBytes(), 4000000000);
      expect(await const PlatformDeviceMemory().hasMemoryFor(model), isTrue);
    });

    test('PlatformDeviceMemory is null without the native side', () async {
      expect(await const PlatformDeviceMemory().availableBytes(), isNull);
    });
  });
}
