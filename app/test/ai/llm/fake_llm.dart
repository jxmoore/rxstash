import 'dart:async';

import 'package:rxstash/ai/llm/llm_runtime.dart';

/// A runtime that answers from [reply], recording each request.
class FakeLlmRuntime implements LlmRuntime {
  new({this.reply = _defaultReply, this.delay = Duration.zero});

  static String _defaultReply(String user) => '{}';

  String Function(String user) reply;
  Duration delay;

  final List<String> users = [];
  final List<String> systems = [];
  Map<String, Object?>? lastSchema;
  int? lastMaxTokens;

  /// Requests running right now; never above 1 behind a host.
  int running = 0;
  int maxRunning = 0;
  bool disposed = false;

  @override
  Future<String> generateJson({
    required String system,
    required String user,
    required Map<String, Object?> jsonSchema,
    int maxTokens = 256,
  }) async {
    if (disposed) throw StateError('disposed');
    running++;
    if (running > maxRunning) maxRunning = running;
    try {
      systems.add(system);
      users.add(user);
      lastSchema = jsonSchema;
      lastMaxTokens = maxTokens;
      await Future<void>.delayed(delay);
      return reply(user);
    } finally {
      running--;
    }
  }

  @override
  Future<void> dispose() async => disposed = true;
}

/// A loader that hands out [FakeLlmRuntime]s and counts loads.
class FakeLlmRuntimeLoader implements LlmRuntimeLoader {
  new({this.isSupported = true, this.failLoads = 0, this.runtimeDelay});

  @override
  final bool isSupported;

  /// The next this many loads throw.
  int failLoads;
  final Duration? runtimeDelay;

  final List<String> loadedPaths = [];
  final List<FakeLlmRuntime> runtimes = [];

  @override
  Future<LlmRuntime> load(String modelPath) async {
    await Future<void>.delayed(Duration.zero);
    if (failLoads > 0) {
      failLoads--;
      throw StateError('load failed');
    }
    loadedPaths.add(modelPath);
    final r = FakeLlmRuntime(delay: runtimeDelay ?? Duration.zero);
    runtimes.add(r);
    return r;
  }
}
