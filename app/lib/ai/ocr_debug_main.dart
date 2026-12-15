// Debug entry point for checking OCR on a real device; not part of the app.
// See tool/ocr_smoke/README.md:
//   flutter run -t lib/ai/ocr_debug_main.dart
//   flutter run -t lib/ai/ocr_debug_main.dart --dart-define=OCR_IMAGE=C:\r.jpg

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/ai/ocr.dart';

const _initialImage = String.fromEnvironment('OCR_IMAGE');

void main() {
  runApp(
    const ProviderScope(
      child: MaterialApp(title: 'OCR debug', home: _OcrDebugPage()),
    ),
  );
}

class _OcrDebugPage extends ConsumerStatefulWidget {
  const new();

  @override
  ConsumerState<_OcrDebugPage> createState() => _OcrDebugPageState();
}

class _OcrDebugPageState extends ConsumerState<_OcrDebugPage> {
  String? _path;
  OcrResult? _result;
  String _status = 'Pick an image';

  @override
  void initState() {
    super.initState();
    if (_initialImage.isNotEmpty) unawaited(_run(_initialImage));
  }

  Future<void> _pick() async {
    final picked = await FilePicker.pickFiles(type: FileType.image);
    final path = picked.isEmpty ? null : picked.first.path;
    if (path != null) await _run(path);
  }

  Future<void> _run(String path) async {
    setState(() {
      _path = path;
      _result = null;
      _status = 'Recognizing...';
    });
    final engine = ref.read(ocrEngineProvider);
    final watch = Stopwatch()..start();
    try {
      final available = await engine.isAvailable();
      final result = await engine.recognize(path);
      final summary =
          '${engine.runtimeType} available=$available '
          '${result.lines.length} lines in ${watch.elapsedMilliseconds} ms '
          '(${result.imageWidth}x${result.imageHeight})';
      debugPrint('OCR $summary');
      for (final l in result.lines) {
        debugPrint(
          'OCR [${l.left.round()},${l.top.round()} '
          '${l.width.round()}x${l.height.round()}] ${l.text}',
        );
      }
      if (mounted) {
        setState(() {
          _result = result;
          _status = summary;
        });
      }
    } on Object catch (e) {
      debugPrint('OCR failed: $e');
      if (mounted) setState(() => _status = 'Failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = _path;
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('OCR debug')),
      floatingActionButton: FloatingActionButton(
        onPressed: _pick,
        child: const Icon(Icons.image),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.all(8), child: Text(_status)),
          if (path != null)
            Expanded(
              child: InteractiveViewer(
                maxScale: 8,
                child: Center(
                  child: _Overlay(path: path, result: result),
                ),
              ),
            ),
          if (result != null)
            SizedBox(
              height: 160,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(8),
                child: SelectableText(result.text),
              ),
            ),
        ],
      ),
    );
  }
}

/// The image with each OCR line's box drawn over it.
class _Overlay extends StatelessWidget {
  const new({required this.path, required this.result});

  final String path;
  final OcrResult? result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final w = r?.imageWidth;
    final h = r?.imageHeight;
    final image = Image.file(File(path));
    if (r == null || w == null || h == null) return image;
    return AspectRatio(
      aspectRatio: w / h,
      child: CustomPaint(
        foregroundPainter: _BoxPainter(r, Size(w.toDouble(), h.toDouble())),
        child: SizedBox.expand(child: Image.file(File(path), fit: BoxFit.fill)),
      ),
    );
  }
}

class _BoxPainter extends CustomPainter {
  const new(this.result, this.imageSize);

  final OcrResult result;
  final Size imageSize;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / imageSize.width;
    final sy = size.height / imageSize.height;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = Colors.red;
    for (final l in result.lines) {
      canvas.drawRect(
        Rect.fromLTWH(l.left * sx, l.top * sy, l.width * sx, l.height * sy),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BoxPainter old) =>
      old.result != result || old.imageSize != imageSize;
}
