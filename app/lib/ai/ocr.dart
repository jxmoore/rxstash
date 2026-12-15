import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/ai/ocr_platform.dart';

/// One recognized line of text, with its box in image pixels.
class OcrLine {
  const new({
    required this.text,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    this.confidence,
  });

  final String text;
  final double left;
  final double top;
  final double width;
  final double height;

  /// 0..1 when the engine reports it.
  final double? confidence;

  double get bottom => top + height;
  double get right => left + width;
}

/// Text recognized in one image, lines in reading order (top to bottom).
class OcrResult {
  const new({required this.lines, this.imageWidth, this.imageHeight});

  static const OcrResult empty = OcrResult(lines: []);

  final List<OcrLine> lines;
  final int? imageWidth;
  final int? imageHeight;

  /// All lines joined with newlines.
  String get text => lines.map((l) => l.text).join('\n');

  bool get isEmpty => lines.isEmpty;
}

/// On-device text recognition (#39 ML Kit on Android, #40 Windows.Media.Ocr).
///
/// Implementations never send data off the device.
abstract interface class OcrEngine {
  /// Whether OCR can run on this device right now.
  Future<bool> isAvailable();

  /// Recognizes text in the image file at [imagePath] (JPEG or PNG).
  Future<OcrResult> recognize(String imagePath);
}

/// The platform's [OcrEngine]: ML Kit on Android (#39), Windows.Media.Ocr on
/// Windows (#40), [UnavailableOcrEngine] elsewhere. Override in tests.
final Provider<OcrEngine> ocrEngineProvider = Provider<OcrEngine>(
  createPlatformOcrEngine,
);

/// Engine used where no OCR exists; always returns nothing.
class UnavailableOcrEngine implements OcrEngine {
  const new();

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<OcrResult> recognize(String imagePath) async => OcrResult.empty;
}
