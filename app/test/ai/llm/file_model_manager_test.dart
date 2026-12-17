import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/ai/llm/file_model_manager.dart';
import 'package:rxstash/ai/llm/llm_models.dart';
import 'package:rxstash/ai/llm/model_manager.dart';

import '../../test_temp.dart';

/// A local server for one fake model file, with optional Range support.
class FakeModelServer {
  new _(this._server, this.data);

  static Future<FakeModelServer> start(Uint8List data) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeModelServer._(server, data);
    server.listen(fake._handle);
    return fake;
  }

  final HttpServer _server;
  final Uint8List data;

  bool supportsRange = true;

  /// Sends only this many bytes of the body, then drops the connection.
  int? dropAfter;

  /// When set, the body stops after the first chunk until it completes.
  Completer<void>? hold;

  final List<String?> ranges = [];

  String get url => 'http://${_server.address.host}:${_server.port}/redirect';

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    if (request.uri.path == '/redirect') {
      // Like Hugging Face, which redirects to a CDN.
      await response.redirect(
        request.requestedUri.replace(path: '/model.gguf'),
      );
      return;
    }
    final range = request.headers.value(HttpHeaders.rangeHeader);
    ranges.add(range);
    var start = 0;
    final match = range == null
        ? null
        : RegExp(r'bytes=(\d+)-').firstMatch(range);
    if (supportsRange && match != null) {
      start = int.parse(match.group(1)!);
      if (start >= data.length) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        await response.close();
        return;
      }
      response
        ..statusCode = HttpStatus.partialContent
        ..headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-${data.length - 1}/${data.length}',
        );
    }
    final body = Uint8List.sublistView(data, start);
    response
      ..bufferOutput = false
      ..contentLength = body.length;
    final drop = dropAfter;
    try {
      if (hold != null) {
        response.add(Uint8List.sublistView(body, 0, 4096));
        await response.flush();
        await hold!.future;
        response.add(Uint8List.sublistView(body, 4096));
      } else if (drop != null) {
        response.add(Uint8List.sublistView(body, 0, drop));
        await response.flush();
        // Fewer bytes than the Content-Length: the server drops the
        // connection.
        await response.close();
        return;
      } else {
        response.add(body);
      }
      await response.close();
    } on Object {
      // The client went away (cancel).
    }
  }
}

Uint8List fakeBytes(int length) {
  final random = Random(42);
  return Uint8List.fromList([
    for (var i = 0; i < length; i++) random.nextInt(256),
  ]);
}

LlmModelSpec specFor(FakeModelServer server, {String? sha}) => LlmModelSpec(
  id: 'fake',
  displayName: 'Fake model',
  fileName: 'fake.gguf',
  url: server.url,
  sizeBytes: server.data.length,
  sha256: sha ?? sha256.convert(server.data).toString(),
  license: 'MIT',
);

void main() {
  late Directory dir;
  late FakeModelServer server;
  late int hashes;

  FileModelManager manager() => FileModelManager(
    modelsDirectory: () async => dir,
    progressInterval: Duration.zero,
    hasher: (path) {
      hashes++;
      return sha256OfFile(path);
    },
  );

  File file(String name) => File(p.join(dir.path, name));

  setUp(() async {
    dir = Directory(p.join(tempDir('rxstash_models').path, 'models'));
    server = await FakeModelServer.start(fakeBytes(300 * 1024));
    hashes = 0;
  });

  tearDown(() async {
    await server.close();
    deleteTempDir(dir.parent);
  });

  test('downloads through a redirect, verifies and marks ready', () async {
    final m = manager();
    final model = specFor(server);
    expect(await m.status(model), isA<ModelMissing>());
    final seen = <ModelStatus>[];
    final sub = m.watch(model).listen(seen.add);

    await m.download(model);

    final status = await m.status(model);
    expect(status, isA<ModelReady>());
    expect((status as ModelReady).sizeBytes, server.data.length);
    expect(status.path, file('fake.gguf').path);
    expect(file('fake.gguf').readAsBytesSync(), server.data);
    expect(file('fake.gguf.part').existsSync(), isFalse);
    expect(file('fake.gguf.verified').existsSync(), isTrue);
    await pumpEventQueue();
    expect(seen.first, isA<ModelMissing>());
    expect(seen.whereType<ModelDownloading>(), isNotEmpty);
    expect(seen.whereType<ModelVerifying>(), hasLength(1));
    expect(seen.last, isA<ModelReady>());
    await sub.cancel();
    await m.dispose();
  });

  test('resumes from a partial file with a Range request', () async {
    dir.createSync(recursive: true);
    file('fake.gguf.part').writeAsBytesSync(server.data.sublist(0, 100000));
    final m = manager();
    final model = specFor(server);
    expect(
      await m.status(model),
      isA<ModelMissing>().having((s) => s.partialBytes, 'partial', 100000),
    );

    await m.download(model);

    expect(server.ranges, ['bytes=100000-']);
    expect(await m.status(model), isA<ModelReady>());
    expect(file('fake.gguf').readAsBytesSync(), server.data);
    await m.dispose();
  });

  test('starts over when the server ignores Range (200)', () async {
    server.supportsRange = false;
    dir.createSync(recursive: true);
    // Wrong bytes: kept only if the manager wrongly appended.
    file('fake.gguf.part').writeAsBytesSync(List.filled(50000, 7));
    final m = manager();
    final model = specFor(server);

    await m.download(model);

    expect(server.ranges, ['bytes=50000-']);
    expect(await m.status(model), isA<ModelReady>());
    expect(file('fake.gguf').readAsBytesSync(), server.data);
    await m.dispose();
  });

  test('a checksum mismatch deletes the file and fails', () async {
    final m = manager();
    final model = specFor(server, sha: '0' * 64);

    await m.download(model);

    expect(await m.status(model), isA<ModelFailed>());
    expect(file('fake.gguf').existsSync(), isFalse);
    expect(file('fake.gguf.part').existsSync(), isFalse);
  });

  test('a dropped connection fails and keeps the partial bytes', () async {
    server.dropAfter = 64 * 1024;
    final m = manager();
    final model = specFor(server);

    await m.download(model);

    final status = await m.status(model);
    expect(status, isA<ModelFailed>());
    final partial = (status as ModelFailed).partialBytes;
    expect(partial, greaterThan(0));
    expect(file('fake.gguf.part').lengthSync(), partial);

    // Resuming finishes it.
    server.dropAfter = null;
    await m.download(model);
    expect(server.ranges.last, 'bytes=$partial-');
    expect(await m.status(model), isA<ModelReady>());
    await m.dispose();
  });

  test('cancel stops the download and keeps the partial file', () async {
    server.hold = Completer<void>();
    final m = manager();
    final model = specFor(server);
    final started = m
        .watch(model)
        .firstWhere((s) => s is ModelDownloading && s.receivedBytes > 0);

    final download = m.download(model);
    // A second call joins the running download.
    expect(identical(m.download(model), download), isTrue);
    await started;
    await m.cancel(model);
    await download;

    final status = await m.status(model);
    expect(status, isA<ModelMissing>());
    expect((status as ModelMissing).partialBytes, greaterThan(0));
    expect(file('fake.gguf.part').existsSync(), isTrue);
    server.hold!.complete();
    await m.dispose();
  });

  test('delete removes the model, partial file and marker', () async {
    final m = manager();
    final model = specFor(server);
    await m.download(model);
    file('fake.gguf.part').writeAsStringSync('leftover');

    await m.delete(model);

    expect(await m.status(model), isA<ModelMissing>());
    expect(dir.listSync(), isEmpty);
    await m.dispose();
  });

  test('a file found at startup is verified once, then trusted', () async {
    dir.createSync(recursive: true);
    file('fake.gguf').writeAsBytesSync(server.data);
    final model = specFor(server);

    final first = manager();
    expect(await first.status(model), isA<ModelReady>());
    expect(hashes, 1);
    expect(file('fake.gguf.verified').existsSync(), isTrue);
    await first.dispose();

    final second = manager();
    expect(await second.status(model), isA<ModelReady>());
    expect(hashes, 1, reason: 'the marker spares a second hash');
    await second.dispose();
  });

  test('a damaged file found at startup is removed', () async {
    dir.createSync(recursive: true);
    file('fake.gguf').writeAsBytesSync(List.filled(server.data.length, 1));
    final m = manager();

    expect(await m.status(specFor(server)), isA<ModelFailed>());
    expect(file('fake.gguf').existsSync(), isFalse);
    await m.dispose();
  });

  test('sha256OfFileSync matches the in-memory digest', () {
    dir.createSync(recursive: true);
    final data = fakeBytes(3 * 1024 * 1024 + 17);
    file('x').writeAsBytesSync(data);
    expect(sha256OfFileSync(file('x').path), sha256.convert(data).toString());
  });
}
