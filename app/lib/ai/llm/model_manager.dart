import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:rxstash/ai/llm/file_model_manager.dart';
import 'package:rxstash/ai/llm/llm_models.dart';

/// Where a model's file stands on this device (#44).
@immutable
sealed class ModelStatus {
  const new();
}

/// Not on the device (or removed).
class ModelMissing extends ModelStatus {
  const new({this.partialBytes = 0});

  /// Bytes of an interrupted download kept for resuming.
  final int partialBytes;
}

class ModelDownloading extends ModelStatus {
  const new({required this.receivedBytes, required this.totalBytes});

  final int receivedBytes;
  final int totalBytes;

  double get progress => totalBytes == 0 ? 0 : receivedBytes / totalBytes;
}

/// Download finished; checking the SHA-256.
class ModelVerifying extends ModelStatus {
  const new();
}

/// On the device and verified.
class ModelReady extends ModelStatus {
  const new({required this.path, required this.sizeBytes});

  final String path;
  final int sizeBytes;
}

/// The last download failed; the partial file is kept when resumable.
class ModelFailed extends ModelStatus {
  const new(this.message, {this.partialBytes = 0});

  final String message;
  final int partialBytes;
}

/// Downloads, verifies and removes local model files (#44).
///
/// Files live in app storage, never in the installers. Downloads resume
/// from a partial file, and a finished file is only used once its SHA-256
/// matches the spec.
abstract interface class ModelManager {
  /// The current status of [model], then every change.
  Stream<ModelStatus> watch(LlmModelSpec model);

  Future<ModelStatus> status(LlmModelSpec model);

  /// Starts (or resumes) downloading [model]. Completes when the file is
  /// ready or the download failed or was cancelled; never throws.
  Future<void> download(LlmModelSpec model);

  /// Stops a running download, keeping the partial file.
  Future<void> cancel(LlmModelSpec model);

  /// Deletes the model file and any partial download.
  Future<void> delete(LlmModelSpec model);
}

/// A manager with no models (tests, unsupported platforms).
class NoModelManager implements ModelManager {
  const new();

  @override
  Stream<ModelStatus> watch(LlmModelSpec model) =>
      Stream<ModelStatus>.value(const ModelMissing());

  @override
  Future<ModelStatus> status(LlmModelSpec model) async => const ModelMissing();

  @override
  Future<void> download(LlmModelSpec model) async {}

  @override
  Future<void> cancel(LlmModelSpec model) async {}

  @override
  Future<void> delete(LlmModelSpec model) async {}
}

/// The app's [ModelManager]: files in app storage ([FileModelManager]).
final Provider<ModelManager> modelManagerProvider = Provider<ModelManager>((
  ref,
) {
  final manager = FileModelManager();
  ref.onDispose(manager.dispose);
  return manager;
});

/// Live status of one model.
final StreamProviderFamily<ModelStatus, LlmModelSpec> modelStatusProvider =
    StreamProvider.family<ModelStatus, LlmModelSpec>(
      (ref, model) => ref.watch(modelManagerProvider).watch(model),
    );
