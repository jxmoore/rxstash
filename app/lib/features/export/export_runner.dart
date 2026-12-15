import 'dart:async';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/features/export/builders/export_common.dart';
import 'package:rxstash/features/export/export_job.dart';

/// A running export.
class ExportTask {
  new({required this.progress, required this.result, required this._onCancel});

  /// Progress updates; closes when the export ends.
  final Stream<ExportProgress> progress;

  /// The finished file. Fails with [ExportCancelledException] after
  /// [cancel], or [ExportFailedException] on error.
  final Future<ExportResult> result;

  final void Function() _onCancel;

  /// Asks the export to stop; it deletes its partial file.
  void cancel() => _onCancel();
}

/// Starts exports. Behind a provider so widget tests can fake it.
abstract interface class ExportRunner {
  ExportTask start(ExportJob job);
}

/// Runs each export on its own background isolate, so building a large
/// ZIP or PDF never stalls the UI. Cancelling is cooperative: the worker
/// checks between files.
class IsolateExportRunner implements ExportRunner {
  const new();

  @override
  ExportTask start(ExportJob job) {
    final progress = StreamController<ExportProgress>.broadcast();
    final result = Completer<ExportResult>();
    final port = ReceivePort();
    SendPort? control;
    var cancelRequested = false;

    void finish(Object outcome) {
      if (result.isCompleted) return;
      if (outcome is ExportResult) {
        result.complete(outcome);
      } else {
        result.completeError(outcome);
      }
      port.close();
      unawaited(progress.close());
    }

    port.listen((message) {
      switch (message) {
        case final SendPort p:
          control = p;
          if (cancelRequested) p.send(true);
        case final ExportProgress e:
          if (!progress.isClosed) progress.add(e);
        case final ExportResult r:
          finish(r);
        case _Cancelled():
          finish(const ExportCancelledException());
        case _Failed(:final message):
          finish(ExportFailedException(message));
        case null:
          // The isolate exited without reporting (onExit).
          finish(const ExportFailedException('the export stopped'));
        case final List<Object?> error:
          // An uncaught error (onError): [message, stack].
          finish(ExportFailedException('${error.firstOrNull}'));
      }
    });

    unawaited(
      Isolate.spawn<(SendPort, ExportJob)>(
        _workerMain,
        (port.sendPort, job),
        onExit: port.sendPort,
        onError: port.sendPort,
        debugName: 'export',
      ).then<void>(
        (_) {},
        onError: (Object e) => finish(ExportFailedException('$e')),
      ),
    );

    return ExportTask(
      progress: progress.stream,
      result: result.future,
      onCancel: () {
        cancelRequested = true;
        control?.send(true);
      },
    );
  }
}

class _Cancelled {
  const new();
}

class _Failed {
  const new(this.message);

  final String message;
}

Future<void> _workerMain((SendPort, ExportJob) args) async {
  final (out, job) = args;
  final control = ReceivePort();
  var cancelled = false;
  control.listen((_) => cancelled = true);
  out.send(control.sendPort);
  try {
    final result = await runExportJob(
      job,
      onProgress: (done, total) => out.send(ExportProgress(done, total)),
      isCancelled: () => cancelled,
    );
    out.send(result);
  } on ExportCancelledException {
    out.send(const _Cancelled());
  } on Object catch (e) {
    out.send(_Failed('$e'));
  } finally {
    control.close();
  }
}

/// Runs exports on the current isolate. For tests and debugging.
class InlineExportRunner implements ExportRunner {
  const new();

  @override
  ExportTask start(ExportJob job) {
    final progress = StreamController<ExportProgress>.broadcast();
    var cancelled = false;
    final result =
        runExportJob(
          job,
          onProgress: (done, total) {
            if (!progress.isClosed) progress.add(ExportProgress(done, total));
          },
          isCancelled: () => cancelled,
        ).catchError(
          (Object e) => throw e is ExportCancelledException
              ? e
              : ExportFailedException('$e'),
        );
    unawaited(
      result.whenComplete(progress.close).then((_) {}, onError: (_) {}),
    );
    return ExportTask(
      progress: progress.stream,
      result: result,
      onCancel: () => cancelled = true,
    );
  }
}

/// The app's [ExportRunner].
final Provider<ExportRunner> exportRunnerProvider = Provider<ExportRunner>(
  (ref) => const IsolateExportRunner(),
);
