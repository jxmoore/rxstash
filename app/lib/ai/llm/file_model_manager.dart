import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:rxstash/ai/llm/llm_models.dart';
import 'package:rxstash/ai/llm/model_manager.dart';

/// Computes the lowercase hex SHA-256 of the file at a path.
typedef FileHasher = Future<String> Function(String path);

/// Hashes [path] on a background isolate, reading it in 1 MiB chunks.
Future<String> sha256OfFile(String path) =>
    Isolate.run(() => sha256OfFileSync(path));

/// Hashes [path] on the current isolate, reading it in 1 MiB chunks.
String sha256OfFileSync(String path) {
  final output = _DigestSink();
  final input = sha256.startChunkedConversion(output);
  final file = File(path).openSync();
  try {
    final buffer = Uint8List(1 << 20);
    while (true) {
      final n = file.readIntoSync(buffer);
      if (n <= 0) break;
      input.add(Uint8List.sublistView(buffer, 0, n));
    }
  } finally {
    file.closeSync();
  }
  input.close();
  return output.value.toString();
}

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

Future<Directory> _defaultModelsDirectory() async =>
    Directory(p.join((await getApplicationSupportDirectory()).path, 'models'));

/// The [ModelManager] that keeps model files in app storage (#44).
///
/// A model lives at `<models>/<fileName>`. Downloads go to
/// `<fileName>.part` and resume from it with an HTTP `Range` request; the
/// file only gets its final name once its SHA-256 matches the spec. A
/// small `<fileName>.verified` marker (size, modified time, hash) records a
/// verified file, so it isn't hashed again on every launch.
class FileModelManager implements ModelManager {
  new({
    Future<Directory> Function()? modelsDirectory,
    HttpClient Function()? httpClient,
    FileHasher? hasher,
    this.progressInterval = const Duration(milliseconds: 250),
    this.idleTimeout = const Duration(seconds: 60),
  }) : _modelsDirectory = modelsDirectory ?? _defaultModelsDirectory,
       _httpClient = httpClient ?? HttpClient.new,
       _hasher = hasher ?? sha256OfFile;

  final Future<Directory> Function() _modelsDirectory;
  final HttpClient Function() _httpClient;
  final FileHasher _hasher;

  /// Minimum time between progress updates while downloading.
  final Duration progressInterval;

  /// A download that receives nothing for this long fails (and can be
  /// resumed).
  final Duration idleTimeout;

  final Map<String, _Entry> _entries = {};
  Directory? _dir;

  _Entry _entry(LlmModelSpec model) =>
      _entries.putIfAbsent(model.id, _Entry.new);

  Future<Directory> _directory() async => _dir ??= await _modelsDirectory();

  Future<File> _file(LlmModelSpec model, [String suffix = '']) async =>
      File(p.join((await _directory()).path, '${model.fileName}$suffix'));

  @override
  Stream<ModelStatus> watch(LlmModelSpec model) =>
      Stream<ModelStatus>.multi((controller) {
        final entry = _entry(model);
        ModelStatus? early;
        var started = false;
        final sub = entry.changes.stream.listen((s) {
          if (started) {
            controller.add(s);
          } else {
            early = s;
          }
        });
        unawaited(
          status(model).then((s) {
            started = true;
            controller.add(early ?? s);
          }, onError: controller.addError),
        );
        controller.onCancel = sub.cancel;
      });

  @override
  Future<ModelStatus> status(LlmModelSpec model) async {
    final entry = _entry(model);
    final current = entry.status;
    if (current != null) return current;
    return await (entry.loading ??= _initialStatus(model, entry));
  }

  /// Works out where [model] stands from the files on disk.
  Future<ModelStatus> _initialStatus(LlmModelSpec model, _Entry entry) async {
    ModelStatus result;
    try {
      final file = await _file(model);
      final part = await _file(model, '.part');
      if (file.existsSync()) {
        if (await _hasValidMarker(model, file)) {
          result = ModelReady(path: file.path, sizeBytes: file.lengthSync());
        } else {
          _emit(entry, const ModelVerifying());
          result = await _verifyFinal(model, file);
        }
      } else if (part.existsSync()) {
        result = ModelMissing(partialBytes: part.lengthSync());
      } else {
        result = const ModelMissing();
      }
    } on Object catch (e) {
      debugPrint('FileModelManager: status of ${model.id} failed: $e');
      result = const ModelMissing();
    }
    // A download may have started meanwhile; it owns the status then.
    if (entry.status == null || entry.status is ModelVerifying) {
      _emit(entry, result);
    }
    return entry.status!;
  }

  /// Verifies a file found under its final name (e.g. at startup).
  Future<ModelStatus> _verifyFinal(LlmModelSpec model, File file) async {
    final size = file.lengthSync();
    if (size == model.sizeBytes &&
        await _hasher(file.path) == model.sha256.toLowerCase()) {
      await _writeMarker(model, file);
      return ModelReady(path: file.path, sizeBytes: size);
    }
    _tryDelete(file);
    _tryDelete(await _file(model, '.verified'));
    return const ModelFailed(
      'The model file on this device was damaged and has been removed. '
      'Download it again.',
    );
  }

  Future<bool> _hasValidMarker(LlmModelSpec model, File file) async {
    try {
      final marker = await _file(model, '.verified');
      if (!marker.existsSync()) return false;
      final json = jsonDecode(await marker.readAsString());
      if (json is! Map<String, Object?>) return false;
      final stat = file.statSync();
      return json['size'] == stat.size &&
          json['size'] == model.sizeBytes &&
          json['modified'] == stat.modified.millisecondsSinceEpoch &&
          json['sha256'] == model.sha256.toLowerCase();
    } on Object {
      return false;
    }
  }

  Future<void> _writeMarker(LlmModelSpec model, File file) async {
    final stat = file.statSync();
    final marker = await _file(model, '.verified');
    await marker.writeAsString(
      jsonEncode({
        'size': stat.size,
        'modified': stat.modified.millisecondsSinceEpoch,
        'sha256': model.sha256.toLowerCase(),
      }),
      flush: true,
    );
  }

  @override
  Future<void> download(LlmModelSpec model) {
    final entry = _entry(model);
    final running = entry.running;
    if (running != null) return running;
    entry.cancelled = false;
    final run = _download(model, entry).whenComplete(() {
      entry
        ..running = null
        ..client = null;
    });
    entry.running = run;
    return run;
  }

  Future<void> _download(LlmModelSpec model, _Entry entry) async {
    File? part;
    try {
      final initial = await status(model);
      if (initial is ModelReady) return;
      final dir = await _directory();
      await dir.create(recursive: true);
      part = await _file(model, '.part');
      final result = await _fetch(model, entry, part);
      if (result != null) {
        _emit(entry, result);
        return;
      }
      if (entry.cancelled) {
        _emit(entry, ModelMissing(partialBytes: _length(part)));
        return;
      }
      _emit(entry, const ModelVerifying());
      _emit(entry, await _verifyPart(model, part));
    } on Object catch (e) {
      final kept = part == null ? 0 : _length(part);
      if (entry.cancelled) {
        _emit(entry, ModelMissing(partialBytes: kept));
      } else {
        debugPrint('FileModelManager: download of ${model.id} failed: $e');
        _emit(entry, ModelFailed(_friendlyError(e), partialBytes: kept));
      }
    }
  }

  /// Downloads into [part]. Returns null when the file is complete (or the
  /// download was cancelled), or the status to report otherwise.
  Future<ModelStatus?> _fetch(
    LlmModelSpec model,
    _Entry entry,
    File part, {
    bool retried = false,
  }) async {
    var existing = _length(part);
    if (existing > model.sizeBytes) {
      part.deleteSync();
      existing = 0;
    }
    if (existing == model.sizeBytes) return null;
    _emit(
      entry,
      ModelDownloading(receivedBytes: existing, totalBytes: model.sizeBytes),
    );

    final client = _httpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    entry.client = client;
    try {
      final request = await client.getUrl(Uri.parse(model.url));
      request
        ..followRedirects = true
        ..maxRedirects = 10;
      if (existing > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$existing-');
      }
      final response = await request.close();
      if (entry.cancelled) return null;

      final FileMode mode;
      var received = existing;
      switch (response.statusCode) {
        case HttpStatus.partialContent
            when existing > 0 && _rangeStart(response) == existing:
          mode = FileMode.append;
        case HttpStatus.ok:
          // No resume support (or a fresh start): begin again.
          mode = FileMode.write;
          received = 0;
        // A range we didn't ask for, or the partial file no longer fits:
        // start over once.
        case HttpStatus.partialContent ||
                HttpStatus.requestedRangeNotSatisfiable
            when !retried:
          await response.drain<void>();
          part.deleteSync();
          client.close(force: true);
          return await _fetch(model, entry, part, retried: true);
        default:
          await response.drain<void>().catchError((Object _) {});
          return ModelFailed(
            'The download server answered with an error '
            '(HTTP ${response.statusCode}). Try again later.',
            partialBytes: existing,
          );
      }

      final total = model.sizeBytes;
      final sink = part.openWrite(mode: mode);
      final clock = Stopwatch()..start();
      try {
        await for (final chunk in response.timeout(idleTimeout)) {
          if (entry.cancelled) break;
          sink.add(chunk);
          received += chunk.length;
          if (received > total) {
            throw const _DownloadError(
              'The download was larger than expected. Try again.',
            );
          }
          if (clock.elapsed >= progressInterval) {
            clock.reset();
            _emit(
              entry,
              ModelDownloading(receivedBytes: received, totalBytes: total),
            );
          }
        }
      } finally {
        await sink.flush();
        await sink.close();
      }
      if (entry.cancelled) return null;
      _emit(
        entry,
        ModelDownloading(receivedBytes: received, totalBytes: total),
      );
      if (received < total) {
        return ModelFailed(
          'The download was interrupted. Resume it to continue.',
          partialBytes: received,
        );
      }
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static int? _rangeStart(HttpClientResponse response) {
    final range = response.headers.value(HttpHeaders.contentRangeHeader);
    if (range == null) return null;
    final match = RegExp(r'bytes\s+(\d+)-').firstMatch(range);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  Future<ModelStatus> _verifyPart(LlmModelSpec model, File part) async {
    final size = _length(part);
    final hash = await _hasher(part.path);
    if (size != model.sizeBytes || hash != model.sha256.toLowerCase()) {
      _tryDelete(part);
      return const ModelFailed(
        'The downloaded file did not match the expected checksum and was '
        'removed. Download it again.',
      );
    }
    final file = await _file(model);
    _tryDelete(file);
    final renamed = await part.rename(file.path);
    await _writeMarker(model, renamed);
    return ModelReady(path: renamed.path, sizeBytes: size);
  }

  @override
  Future<void> cancel(LlmModelSpec model) async {
    final entry = _entry(model);
    final running = entry.running;
    if (running == null) return;
    entry.cancelled = true;
    entry.client?.close(force: true);
    await running;
  }

  @override
  Future<void> delete(LlmModelSpec model) async {
    final entry = _entry(model);
    await cancel(model);
    await entry.loading?.catchError((Object _) => const ModelMissing());
    for (final suffix in const ['', '.part', '.verified']) {
      try {
        final f = await _file(model, suffix);
        if (f.existsSync()) await f.delete();
      } on FileSystemException catch (e) {
        debugPrint('FileModelManager: could not delete $suffix: $e');
      }
    }
    _emit(entry, const ModelMissing());
  }

  /// Stops downloads and closes the status streams.
  Future<void> dispose() async {
    for (final entry in _entries.values) {
      entry.cancelled = true;
      entry.client?.close(force: true);
    }
    await Future.wait([
      for (final entry in _entries.values)
        if (entry.running != null) entry.running!,
    ]);
    for (final entry in _entries.values) {
      await entry.changes.close();
    }
  }

  void _emit(_Entry entry, ModelStatus status) {
    entry.status = status;
    if (!entry.changes.isClosed) entry.changes.add(status);
  }

  static int _length(File f) {
    try {
      return f.existsSync() ? f.lengthSync() : 0;
    } on FileSystemException {
      return 0;
    }
  }

  static void _tryDelete(File f) {
    try {
      if (f.existsSync()) f.deleteSync();
    } on FileSystemException catch (e) {
      debugPrint('FileModelManager: could not delete ${f.path}: $e');
    }
  }

  static String _friendlyError(Object e) => switch (e) {
    _DownloadError(:final message) => message,
    FileSystemException(:final osError?) when _isDiskFull(osError) =>
      'Not enough free storage for the model. Free up some space and '
          'resume the download.',
    FileSystemException() =>
      'Could not save the model file. Check that there is free storage '
          'and resume the download.',
    TimeoutException() =>
      'The download stalled. Check your internet connection and resume it.',
    HandshakeException() || TlsException() =>
      'Could not make a secure connection to the download server. '
          'Try again later.',
    _ =>
      'Could not download the model. Check your internet connection and '
          'resume the download.',
  };

  /// ENOSPC on Android/Linux, ERROR_DISK_FULL / ERROR_HANDLE_DISK_FULL on
  /// Windows.
  static bool _isDiskFull(OSError e) =>
      e.errorCode == 28 || e.errorCode == 112 || e.errorCode == 39;
}

class _Entry {
  /// Null until the files on disk have been checked.
  ModelStatus? status;
  Future<ModelStatus>? loading;
  Future<void>? running;
  HttpClient? client;
  bool cancelled = false;
  final StreamController<ModelStatus> changes =
      StreamController<ModelStatus>.broadcast();
}

class _DownloadError implements Exception {
  const new(this.message);

  final String message;
}
