// Debug entry point for timing the local LLM on a real device (#43, #45);
// not part of the app. See tool/eval/README.md ("On-device benchmark"):
//
//   adb push qwen2.5-1.5b-instruct-q4_k_m.gguf \
//     /sdcard/Android/data/com.jxmoore.rxstash/files/
//   flutter run --release -t lib/ai/llm/llm_debug_main.dart
//
//   flutter run --release -t lib/ai/llm/llm_debug_main.dart \
//     --dart-define=LLM_MODEL=C:\models\qwen2.5-1.5b-instruct-q4_k_m.gguf
//
// It looks for the model in LLM_MODEL, then in the app's model manager,
// then for any .gguf in the app's external files folder (Android); or pick
// one. It loads the model, runs the receipt prompt on a few synthetic
// receipts, and prints each latency (also to the log, prefixed `LLM`).

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rxstash/ai/heuristic_parser.dart';
import 'package:rxstash/ai/llm/llamadart_runtime.dart';
import 'package:rxstash/ai/llm/llm_models.dart';
import 'package:rxstash/ai/llm/llm_runtime_host.dart';
import 'package:rxstash/ai/llm/llm_suggester.dart';
import 'package:rxstash/ai/llm/model_manager.dart';
import 'package:rxstash/ai/llm/receipt_prompt.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/suggestions.dart';

const _modelDefine = String.fromEnvironment('LLM_MODEL');

/// How many times each sample runs (the first run of each is often slower).
const _rounds = int.fromEnvironment('LLM_ROUNDS', defaultValue: 2);

void main() {
  runApp(
    const ProviderScope(
      child: MaterialApp(title: 'LLM benchmark', home: _LlmDebugPage()),
    ),
  );
}

/// Synthetic receipts (same as test/ai/fixtures), one OCR line per string.
const Map<String, List<String>> _samples = {
  'cvs_rx_label': [
    'CVS pharmacy',
    '123 Main St, Springfield, IL 62701',
    '(217) 555-0100',
    'RX# 6012345    Date Filled: 11/03/2026',
    'JANE DOE',
    'ATORVASTATIN 20MG TAB    QTY: 30',
    'TAKE 1 TABLET BY MOUTH DAILY',
    'Refills: 3    Discard after: 11/03/2027',
    'DR. A SMITH',
    r'Your Copay    $12.50',
  ],
  'eob': [
    'Blue Shield of Example',
    'EXPLANATION OF BENEFITS',
    'THIS IS NOT A BILL',
    'Statement Date: 11/20/2026',
    'Member: John Doe    Member ID: XYZ123456789',
    'Claim #: 2026-555-0001',
    'Provider: Riverside Medical Group',
    'Service   Date of Service   Billed   Discount   Plan Paid   You Owe',
    r'Office visit   10/02/2026   $250.00   $80.00   $125.00   $45.00',
    r'Lab work   10/02/2026   $90.00   $40.00   $50.00   $0.00',
    r'Total   $340.00   $120.00   $175.00   $45.00',
    r'Total Patient Responsibility:    $45.00',
  ],
  'walgreens_otc': [
    'Walgreens',
    '#05123 1500 W Lake St',
    'Chicago, IL 60612',
    '(312) 555-0142',
    '11/29/2026 3:45 PM',
    'IBUPROFEN 200MG 100CT    9.99 F',
    'BAND-AID FLEX FABRIC 30CT    5.49 F',
    'SUNSCREEN SPF 50    11.99 F',
    'SUBTOTAL    27.47',
    'TAX    0.00',
    'TOTAL    27.47',
    'DEBIT    27.47',
    'HSA/FSA ELIGIBLE ITEMS    27.47',
    'THANK YOU FOR SHOPPING AT WALGREENS',
  ],
};

OcrResult _ocrOf(List<String> texts) => OcrResult(
  lines: [
    for (var i = 0; i < texts.length; i++)
      OcrLine(
        text: texts[i],
        left: 40,
        top: 20.0 + i * 42,
        width: texts[i].length * 15.0,
        height: 30,
      ),
  ],
  imageWidth: 1000,
  imageHeight: 40 + texts.length * 42,
);

class _LlmDebugPage extends ConsumerStatefulWidget {
  const new();

  @override
  ConsumerState<_LlmDebugPage> createState() => _LlmDebugPageState();
}

class _LlmDebugPageState extends ConsumerState<_LlmDebugPage> {
  String? _path;
  bool _running = false;
  final List<String> _log = [];

  @override
  void initState() {
    super.initState();
    unawaited(_findModel());
  }

  void _say(String line) {
    debugPrint('LLM $line');
    if (mounted) setState(() => _log.add(line));
  }

  Future<void> _findModel() async {
    var found = _modelDefine.isEmpty ? null : _modelDefine;
    if (found == null) {
      final manager = ref.read(modelManagerProvider);
      for (final m in llmModels) {
        final s = await manager.status(m);
        if (s is ModelReady) {
          found = s.path;
          break;
        }
      }
    }
    if (found == null && Platform.isAndroid) {
      final dir = await getExternalStorageDirectory();
      if (dir != null && dir.existsSync()) {
        final ggufs =
            dir
                .listSync()
                .whereType<File>()
                .where((f) => f.path.toLowerCase().endsWith('.gguf'))
                .toList()
              ..sort((a, b) => a.path.compareTo(b.path));
        if (ggufs.isNotEmpty) found = ggufs.first.path;
      }
      if (found == null) _say('No model; adb push a .gguf to ${dir?.path}');
    }
    if (mounted) setState(() => _path = found);
    if (found != null) _say('Model: $found');
  }

  Future<void> _pick() async {
    final picked = await FilePicker.pickFiles();
    final path = picked.isEmpty ? null : picked.first.path;
    if (path != null) {
      setState(() => _path = path);
      _say('Model: $path');
    }
  }

  Future<void> _run() async {
    final path = _path;
    if (path == null || _running) return;
    setState(() {
      _running = true;
      _log.clear();
    });
    const loader = LlamadartRuntimeLoader();
    final host = LlmRuntimeHost(loader: loader, modelPath: path);
    try {
      _say(
        '${Platform.operatingSystem}, ${Platform.numberOfProcessors} CPUs, '
        '${LlamadartRuntimeLoader.defaultThreads} threads, '
        'context ${loader.contextSize}',
      );
      final load = Stopwatch()..start();
      await host.warmUp();
      _say('Loaded in ${load.elapsedMilliseconds} ms');

      final suggester = LlmSuggester(runtime: host, modelId: 'benchmark');
      final times = <int>[];
      for (var round = 1; round <= _rounds; round++) {
        for (final sample in _samples.entries) {
          final ocr = _ocrOf(sample.value);
          final promptChars =
              receiptSystemPrompt.length + receiptUserPrompt(ocr).length;
          final watch = Stopwatch()..start();
          final s = await suggester.suggest(ocr);
          final ms = watch.elapsedMilliseconds;
          times.add(ms);
          _say(
            '#$round ${sample.key}: $ms ms ($promptChars prompt chars) '
            '${_describe(s)}',
          );
        }
      }
      times.sort();
      final mean = times.reduce((a, b) => a + b) / times.length;
      final p90 = times[((times.length * 0.9).ceil() - 1).clamp(0, 99)];
      _say(
        'Mean ${mean.round()} ms, p90 $p90 ms, max ${times.last} ms '
        'over ${times.length} runs',
      );
      // For comparison: the rule-based parser on the same text.
      final h = Stopwatch()..start();
      for (final sample in _samples.values) {
        parseReceipt(_ocrOf(sample));
      }
      _say('Heuristics, all samples: ${h.elapsedMilliseconds} ms');
    } on Object catch (e) {
      _say('Failed: $e');
    } finally {
      await host.dispose();
      if (mounted) setState(() => _running = false);
    }
  }

  static String _describe(ReceiptSuggestions s) {
    String day(DateTime d) => d.toIso8601String().substring(0, 10);
    final amount = s.amountCents?.value;
    return [
      'date=${s.serviceDate == null ? null : day(s.serviceDate!.value)}',
      'provider=${s.provider?.value}',
      'amount=${amount == null ? null : (amount / 100).toStringAsFixed(2)}',
      'category=${s.categoryId?.value}',
      'description=${s.description?.value}',
    ].join(' ');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('LLM benchmark')),
    body: ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(_path ?? 'No model selected'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              onPressed: _path == null || _running ? null : _run,
              child: Text(_running ? 'Running...' : 'Run benchmark'),
            ),
            OutlinedButton(
              onPressed: _running ? null : _pick,
              child: const Text('Pick model'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        for (final line in _log) SelectableText(line),
      ],
    ),
  );
}
