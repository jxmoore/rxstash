import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/ai/llm/device_memory.dart';
import 'package:rxstash/ai/llm/llm_health.dart';
import 'package:rxstash/ai/llm/llm_models.dart';
import 'package:rxstash/ai/llm/llm_suggester.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestions.dart';

import '../ocr_helpers.dart';

class _Memory implements DeviceMemory {
  const new(this.bytes);

  final int? bytes;

  @override
  Future<int?> availableBytes() async => bytes;
}

class _Suggester implements Suggester {
  new({this.delay = Duration.zero});

  final Duration delay;
  int calls = 0;

  @override
  Future<ReceiptSuggestions> suggest(OcrResult ocr) async {
    calls++;
    await Future<void>.delayed(delay);
    return const ReceiptSuggestions(
      provider: FieldSuggestion(
        value: 'CVS',
        confidence: 0.8,
        source: SuggestionSource.llm,
      ),
    );
  }
}

void main() {
  final ocr = ocrOf(['CVS', 'TOTAL 5.00']);
  final model = defaultLlmModel;
  late ProviderContainer container;

  setUp(() => container = ProviderContainer());
  tearDown(() => container.dispose());

  MonitoredLlmSuggester wrap(
    Suggester inner, {
    int? memory,
    bool loaded = false,
    Duration timeout = const Duration(seconds: 5),
  }) => MonitoredLlmSuggester(
    inner,
    model: model,
    memory: _Memory(memory),
    health: container.read(llmHealthProvider.notifier),
    isLoaded: () => loaded,
    timeout: timeout,
  );

  test('runs and records the duration', () async {
    final inner = _Suggester();
    final result = await wrap(inner).suggest(ocr);
    expect(result.provider?.value, 'CVS');
    expect(container.read(llmHealthProvider).runs, 1);
  });

  test('skips loading when memory is short', () async {
    final inner = _Suggester();
    final result = await wrap(inner, memory: model.sizeBytes).suggest(ocr);
    expect(result.isEmpty, isTrue);
    expect(inner.calls, 0);
  });

  test('an already loaded model runs even when memory is short', () async {
    final inner = _Suggester();
    await wrap(inner, memory: 1, loaded: true).suggest(ocr);
    expect(inner.calls, 1);
  });

  test('a time-out is recorded as slow and rethrown', () async {
    final inner = _Suggester(delay: const Duration(seconds: 1));
    await expectLater(
      wrap(inner, timeout: const Duration(milliseconds: 10)).suggest(ocr),
      throwsA(isA<TimeoutException>()),
    );
    final health = container.read(llmHealthProvider);
    expect(health.runs, 1);
    expect(health.consecutiveSlow, 1);
  });
}
