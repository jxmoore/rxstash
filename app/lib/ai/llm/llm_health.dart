import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How the local LLM has been performing in this session (#47).
///
/// The LLM suggester reports every run with [LlmHealthNotifier.record].
/// After [LlmHealth.fallbackAfter] slow runs in a row the app falls back
/// to text recognition only (see `suggestionServiceProvider`) and the AI
/// settings say so.
@immutable
class LlmHealth {
  const new({
    this.lastRun,
    this.lastTimedOut = false,
    this.runs = 0,
    this.consecutiveSlow = 0,
  });

  /// Slow runs in a row that trigger the fallback.
  static const int fallbackAfter = 3;

  /// A run taking at least this long counts as too slow, even if it
  /// finished in time.
  static const Duration tooSlow = Duration(seconds: 12);

  /// Duration of the last run, or null before the first.
  final Duration? lastRun;

  /// Whether the last run timed out.
  final bool lastTimedOut;

  /// Runs recorded this session.
  final int runs;

  /// Timed-out or too-slow runs in a row, up to the latest.
  final int consecutiveSlow;

  /// Whether the LLM was too slow and the app stopped using it.
  bool get fellBack => consecutiveSlow >= fallbackAfter;

  @override
  bool operator ==(Object other) =>
      other is LlmHealth &&
      other.lastRun == lastRun &&
      other.lastTimedOut == lastTimedOut &&
      other.runs == runs &&
      other.consecutiveSlow == consecutiveSlow;

  @override
  int get hashCode => Object.hash(lastRun, lastTimedOut, runs, consecutiveSlow);
}

class LlmHealthNotifier extends Notifier<LlmHealth> {
  @override
  LlmHealth build() => const LlmHealth();

  /// Records one LLM run that took [elapsed] (and gave up if [timedOut]).
  void record(Duration elapsed, {bool timedOut = false}) {
    final slow = timedOut || elapsed >= LlmHealth.tooSlow;
    state = LlmHealth(
      lastRun: elapsed,
      lastTimedOut: timedOut,
      runs: state.runs + 1,
      consecutiveSlow: slow ? state.consecutiveSlow + 1 : 0,
    );
  }

  /// Forgets the slow runs, so the LLM is tried again.
  void reset() => state = LlmHealth(
    lastRun: state.lastRun,
    lastTimedOut: state.lastTimedOut,
    runs: state.runs,
  );
}

final NotifierProvider<LlmHealthNotifier, LlmHealth> llmHealthProvider =
    NotifierProvider<LlmHealthNotifier, LlmHealth>(LlmHealthNotifier.new);
