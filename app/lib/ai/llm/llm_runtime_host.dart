import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:rxstash/ai/llm/llm_runtime.dart';

/// Keeps one model loaded between receipts, one request at a time (#43).
///
/// The model is loaded on the first request, kept for the next ones
/// (loading takes seconds), and released after [idleTimeout] without
/// requests, on [release] (the app going to the background), or on
/// [dispose]. Requests run one after another; a request that arrives while
/// another runs waits for it. A failed load is not remembered: the next
/// request tries again.
class LlmRuntimeHost implements LlmRuntime {
  new({
    required this.loader,
    required this.modelPath,
    this.idleTimeout = defaultIdleTimeout,
  }) {
    _live.add(this);
  }

  static const Duration defaultIdleTimeout = Duration(minutes: 2);

  final LlmRuntimeLoader loader;
  final String modelPath;
  final Duration idleTimeout;

  LlmRuntime? _runtime;
  Future<void> _tail = Future<void>.value();
  int _pending = 0;
  Timer? _idleTimer;
  bool _disposed = false;

  /// Whether the model is in memory now.
  bool get isLoaded => _runtime != null;

  bool get isDisposed => _disposed;

  /// Runs [task] after every earlier one has finished.
  Future<T> _serialize<T>(Future<T> Function() task) {
    _pending++;
    _idleTimer?.cancel();
    _idleTimer = null;
    final result = _tail.then((_) => task());
    _tail = result.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
      _pending--;
      if (_pending == 0) _scheduleIdleRelease();
    });
    return result;
  }

  void _scheduleIdleRelease() {
    if (_disposed || _runtime == null) return;
    _idleTimer?.cancel();
    _idleTimer = Timer(idleTimeout, () {
      _idleTimer = null;
      if (_pending == 0) unawaited(release());
    });
  }

  @override
  Future<String> generateJson({
    required String system,
    required String user,
    required Map<String, Object?> jsonSchema,
    int maxTokens = 256,
  }) {
    if (_disposed) {
      return Future.error(StateError('LlmRuntimeHost is disposed'));
    }
    return _serialize(() async {
      if (_disposed) throw StateError('LlmRuntimeHost is disposed');
      final runtime = _runtime ??= await loader.load(modelPath);
      return await runtime.generateJson(
        system: system,
        user: user,
        jsonSchema: jsonSchema,
        maxTokens: maxTokens,
      );
    });
  }

  /// Loads the model now (if it isn't loaded), so the next request doesn't
  /// pay for it. Throws if loading fails.
  Future<void> warmUp() {
    if (_disposed) {
      return Future.error(StateError('LlmRuntimeHost is disposed'));
    }
    return _serialize(() async {
      _runtime ??= await loader.load(modelPath);
    });
  }

  /// Frees the model once the running request (if any) is done. The next
  /// request loads it again.
  Future<void> release() => _serialize(_unload);

  Future<void> _unload() async {
    final runtime = _runtime;
    _runtime = null;
    _idleTimer?.cancel();
    _idleTimer = null;
    if (runtime == null) return;
    try {
      await runtime.dispose();
    } on Object catch (e) {
      debugPrint('LlmRuntimeHost: releasing the model failed: $e');
    }
  }

  /// Frees the model after queued requests; the host can't be used again.
  @override
  Future<void> dispose() {
    if (_disposed) return _tail;
    _live.remove(this);
    final done = _serialize(_unload);
    _disposed = true;
    return done;
  }

  static final Set<LlmRuntimeHost> _live = {};

  /// Releases every host's model, e.g. when the app goes to the background
  /// (a 1 GB process in the background is the first one Android kills,
  /// which would lose the receipt being captured in the camera app).
  static Future<void> releaseAll() =>
      Future.wait([for (final h in _live.toList()) h.release()]);

  /// Calls [releaseAll] whenever the app is paused or detached. Call once
  /// from `main`, after the binding is initialized.
  static AppLifecycleListener releaseWhenPaused() => AppLifecycleListener(
    onPause: () => unawaited(releaseAll()),
    onDetach: () => unawaited(releaseAll()),
  );

  @visibleForTesting
  static int get liveCount => _live.length;
}
