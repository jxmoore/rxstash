import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

import 'inbox_item.dart';

/// Watches a folder for new receipt files (#58). Behind an interface so
/// tests can fake it.
abstract interface class FolderWatchSource {
  /// Emits the path of each candidate file (see [isInboxCandidate]) added
  /// or changed under [dir], once its size has stopped changing. With
  /// [recursive] false, only files directly in [dir] are reported.
  Stream<String> watch(String dir, {required bool recursive});
}

/// [FolderWatchSource] using `package:watcher`.
class WatcherFolderWatchSource implements FolderWatchSource {
  new({
    this.debounce = const Duration(seconds: 1),
    this.stableFor = const Duration(milliseconds: 500),
  });

  /// Quiet time after the last event for a file before it is checked.
  final Duration debounce;

  /// How long the size must stay the same.
  final Duration stableFor;

  @override
  Stream<String> watch(String dir, {required bool recursive}) {
    StreamSubscription<WatchEvent>? sub;
    StableFileGate? gate;
    late final StreamController<String> out;
    out = StreamController<String>(
      onListen: () {
        gate = StableFileGate(
          onStable: out.add,
          debounce: debounce,
          stableFor: stableFor,
        );
        sub = DirectoryWatcher(dir).events.listen((event) {
          if (event.type == ChangeType.REMOVE) {
            gate?.forget(event.path);
            return;
          }
          if (!recursive && !p.equals(p.dirname(event.path), dir)) return;
          if (!isInboxCandidate(event.path)) return;
          gate?.touch(event.path);
        }, onError: out.addError);
      },
      onCancel: () async {
        gate?.dispose();
        await sub?.cancel();
      },
    );
    return out.stream;
  }
}

/// Waits until a file has had no events for [debounce] and its size is the
/// same twice, [stableFor] apart, then calls [onStable]. A scanner or a
/// copy still writing the file keeps pushing it back.
class StableFileGate {
  new({
    required this.onStable,
    this.debounce = const Duration(seconds: 1),
    this.stableFor = const Duration(milliseconds: 500),
    this.maxChecks = 240,
  });

  final void Function(String path) onStable;
  final Duration debounce;
  final Duration stableFor;

  /// Gives up on a file that keeps changing after this many checks.
  final int maxChecks;

  final Map<String, Timer> _timers = {};
  final Map<String, int> _checks = {};

  /// Bumped on every schedule, so a check that was overtaken by a newer
  /// event does nothing.
  final Map<String, int> _generation = {};
  bool _disposed = false;

  /// A file changed: (re)start its quiet period.
  void touch(String path) {
    if (_disposed) return;
    _checks[path] = 0;
    _schedule(path, debounce);
  }

  /// The file went away; stop tracking it.
  void forget(String path) {
    _timers.remove(path)?.cancel();
    _checks.remove(path);
    _generation.remove(path);
  }

  void dispose() {
    _disposed = true;
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _checks.clear();
    _generation.clear();
  }

  void _schedule(String path, Duration delay) {
    _timers[path]?.cancel();
    final generation = (_generation[path] ?? 0) + 1;
    _generation[path] = generation;
    _timers[path] = Timer(delay, () => unawaited(_check(path, generation)));
  }

  Future<void> _check(String path, int generation) async {
    final first = _sizeOf(path);
    if (first == null) return forget(path);
    await Future<void>.delayed(stableFor);
    if (_disposed || _generation[path] != generation) return;
    final second = _sizeOf(path);
    if (second == null) return forget(path);
    if (first == second && first > 0 && _readable(path)) {
      forget(path);
      onStable(path);
      return;
    }
    final checks = (_checks[path] ?? 0) + 1;
    if (checks >= maxChecks) return forget(path);
    _checks[path] = checks;
    _schedule(path, stableFor);
  }

  static int? _sizeOf(String path) {
    try {
      final stat = File(path).statSync();
      return stat.type == FileSystemEntityType.file ? stat.size : null;
    } on FileSystemException {
      return null;
    }
  }

  /// False while another program holds the file exclusively (Windows).
  static bool _readable(String path) {
    try {
      File(path).openSync().closeSync();
      return true;
    } on FileSystemException {
      return false;
    }
  }
}

/// The app's [FolderWatchSource]. Override in tests.
final Provider<FolderWatchSource> folderWatchSourceProvider =
    Provider<FolderWatchSource>((ref) => WatcherFolderWatchSource());
