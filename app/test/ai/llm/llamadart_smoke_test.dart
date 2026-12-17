// Checks the real llama.cpp runtime (#43). Needs no model for the first
// test; the second runs only with a GGUF in LLM_MODEL (environment variable
// or --dart-define), e.g. on Windows:
//
//   $env:LLM_MODEL = 'C:\models\qwen2.5-1.5b-instruct-q4_k_m.gguf'
//   flutter test test/ai/llm/llamadart_smoke_test.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:llamadart/llamadart.dart';
import 'package:rxstash/ai/llm/llamadart_runtime.dart';
import 'package:rxstash/ai/llm/llm_runtime_host.dart';
import 'package:rxstash/ai/llm/llm_suggester.dart';
import 'package:rxstash/ai/ocr_json.dart';

import '../../../tool/eval/llama_cpp_host.dart';
import '../../test_temp.dart';

String get _model {
  const defined = String.fromEnvironment('LLM_MODEL');
  return defined.isNotEmpty ? defined : Platform.environment['LLM_MODEL'] ?? '';
}

void main() {
  setUpAll(prepareLlamaCppForFlutterTest);

  test(
    'the native runtime loads and rejects an empty GGUF',
    () async {
      final dir = tempDir('llm_smoke');
      addTearDown(() => deleteTempDir(dir));
      // A valid GGUF v3 header with no metadata and no tensors: it gets
      // past the Dart-side format check into llama.cpp, which refuses it.
      final header = ByteData(24)
        ..setUint32(0, 0x46554747, Endian.little) // "GGUF"
        ..setUint32(4, 3, Endian.little)
        ..setUint64(8, 0, Endian.little)
        ..setUint64(16, 0, Endian.little);
      final empty = File('${dir.path}/empty.gguf')
        ..writeAsBytesSync(header.buffer.asUint8List());
      final watch = Stopwatch()..start();
      Object? error;
      try {
        final runtime = await const LlamadartRuntimeLoader().load(empty.path);
        await runtime.dispose();
      } on Object catch (e) {
        error = e;
      }
      // A smoke check for a person to read: show what happened.
      // ignore: avoid_print
      print('${watch.elapsedMilliseconds} ms: $error');
      expect(error, isA<LlamaException>());
    },
    skip: Platform.isWindows || Platform.isAndroid
        ? false
        : 'llama.cpp runs on Android and Windows only',
  );

  test(
    'a real model fills in a receipt',
    () async {
      final host = LlmRuntimeHost(
        loader: const LlamadartRuntimeLoader(),
        modelPath: _model,
      );
      addTearDown(host.dispose);
      final ocr = decodeOcrResult(
        File('test/ai/fixtures/cvs_rx_label.ocr.json').readAsStringSync(),
      );
      final watch = Stopwatch()..start();
      await host.warmUp();
      final loadMs = watch.elapsedMilliseconds;
      watch.reset();
      final s = await LlmSuggester(
        runtime: host,
        modelId: 'smoke',
      ).suggest(ocr);
      // A smoke check for a person to read: show what happened.
      // ignore: avoid_print
      print('load $loadMs ms, suggest ${watch.elapsedMilliseconds} ms: $s');
      expect(s.amountCents?.value, 1250);
      expect(s.serviceDate?.value, DateTime(2026, 11, 3));
    },
    skip: _model.isEmpty ? 'set LLM_MODEL to a GGUF file' : false,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
