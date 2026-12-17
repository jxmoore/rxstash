import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/ai/llm/llm_runtime_host.dart';

import 'fake_llm.dart';

Future<String> _ask(LlmRuntimeHost host, String user) =>
    host.generateJson(system: 's', user: user, jsonSchema: const {});

void main() {
  test('loads lazily once and keeps the model between requests', () async {
    final loader = FakeLlmRuntimeLoader();
    final host = LlmRuntimeHost(loader: loader, modelPath: 'm.gguf');
    addTearDown(host.dispose);
    expect(host.isLoaded, isFalse);
    expect(loader.loadedPaths, isEmpty);

    await _ask(host, 'a');
    await _ask(host, 'b');

    expect(host.isLoaded, isTrue);
    expect(loader.loadedPaths, ['m.gguf']);
    expect(loader.runtimes.single.users, ['a', 'b']);
  });

  test('runs one request at a time, in order', () async {
    final loader = FakeLlmRuntimeLoader(
      runtimeDelay: const Duration(milliseconds: 10),
    );
    final host = LlmRuntimeHost(loader: loader, modelPath: 'm.gguf');
    addTearDown(host.dispose);

    await Future.wait([
      for (final u in ['1', '2', '3', '4']) _ask(host, u),
    ]);

    final runtime = loader.runtimes.single;
    expect(loader.loadedPaths, hasLength(1));
    expect(runtime.maxRunning, 1);
    expect(runtime.users, ['1', '2', '3', '4']);
  });

  test('a failed request does not block the next one', () async {
    final loader = FakeLlmRuntimeLoader();
    final host = LlmRuntimeHost(loader: loader, modelPath: 'm.gguf');
    addTearDown(host.dispose);
    await _ask(host, 'warm up');
    loader.runtimes.single.reply = (u) =>
        u == 'bad' ? throw StateError('boom') : 'ok $u';

    final bad = _ask(host, 'bad');
    final good = _ask(host, 'good');

    await expectLater(bad, throwsStateError);
    expect(await good, 'ok good');
  });

  test('a failed load is retried on the next request', () async {
    final loader = FakeLlmRuntimeLoader(failLoads: 1);
    final host = LlmRuntimeHost(loader: loader, modelPath: 'm.gguf');
    addTearDown(host.dispose);

    await expectLater(_ask(host, 'a'), throwsStateError);
    expect(host.isLoaded, isFalse);
    expect(await _ask(host, 'b'), '{}');
    expect(host.isLoaded, isTrue);
  });

  test('releases the model after the idle timeout', () async {
    final loader = FakeLlmRuntimeLoader();
    final host = LlmRuntimeHost(
      loader: loader,
      modelPath: 'm.gguf',
      idleTimeout: const Duration(milliseconds: 50),
    );
    addTearDown(host.dispose);

    await _ask(host, 'a');
    final first = loader.runtimes.single;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // A request inside the window restarts it.
    await _ask(host, 'b');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(host.isLoaded, isTrue);
    expect(first.disposed, isFalse);

    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(host.isLoaded, isFalse);
    expect(first.disposed, isTrue);

    // The next request loads it again.
    await _ask(host, 'c');
    expect(loader.loadedPaths, hasLength(2));
  });

  test('release waits for the running request', () async {
    final loader = FakeLlmRuntimeLoader(
      runtimeDelay: const Duration(milliseconds: 30),
    );
    final host = LlmRuntimeHost(loader: loader, modelPath: 'm.gguf');
    addTearDown(host.dispose);

    final reply = _ask(host, 'a');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final released = host.release();

    expect(await reply, '{}');
    await released;
    expect(host.isLoaded, isFalse);
    expect(loader.runtimes.single.disposed, isTrue);
  });

  test('releaseAll frees every live host; dispose unregisters', () async {
    final loader = FakeLlmRuntimeLoader();
    final before = LlmRuntimeHost.liveCount;
    final a = LlmRuntimeHost(loader: loader, modelPath: 'a.gguf');
    final b = LlmRuntimeHost(loader: loader, modelPath: 'b.gguf');
    expect(LlmRuntimeHost.liveCount, before + 2);
    await _ask(a, 'x');
    await _ask(b, 'y');

    await LlmRuntimeHost.releaseAll();
    expect(a.isLoaded, isFalse);
    expect(b.isLoaded, isFalse);

    await a.dispose();
    await b.dispose();
    expect(LlmRuntimeHost.liveCount, before);
    expect(a.isDisposed, isTrue);
    await expectLater(_ask(a, 'z'), throwsStateError);
  });

  test('dispose frees the model', () async {
    final loader = FakeLlmRuntimeLoader();
    final host = LlmRuntimeHost(loader: loader, modelPath: 'm.gguf');
    await _ask(host, 'a');
    await host.dispose();
    expect(loader.runtimes.single.disposed, isTrue);
    // Disposing twice is fine.
    await host.dispose();
  });
}
