import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/ocr_reading_order.dart';

/// Android OCR with Google ML Kit text recognition (#39).
///
/// Uses the **bundled** Latin model, so it runs offline and never calls
/// Google services. The google_mlkit_text_recognition plugin's Android build
/// depends on `com.google.mlkit:text-recognition` (the bundled artifact: the
/// APK contains `assets/mlkit-google-ocr-models/...` and
/// `libmlkit_google_ocr_pipeline.so`, 7-12 MB per ABI) rather than
/// `com.google.android.gms:play-services-mlkit-text-recognition` (the
/// unbundled variant that downloads the model through Play services). The
/// Chinese, Devanagari, Japanese and Korean models are `compileOnly` in the
/// plugin, so they are not in our APK; only [TextRecognitionScript.latin]
/// works, which is what receipts need.
class MlKitOcrEngine implements OcrEngine {
  new({TextRecognizer Function()? createRecognizer})
    : _createRecognizer =
          createRecognizer ??
          // Explicit: the bundled Latin model is the only one in the APK.
          // ignore: avoid_redundant_argument_values
          (() => TextRecognizer(script: TextRecognitionScript.latin));

  final TextRecognizer Function() _createRecognizer;
  TextRecognizer? _recognizer;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<OcrResult> recognize(String imagePath) async {
    final recognizer = _recognizer ??= _createRecognizer();
    final recognized = await recognizer.processImage(
      InputImage.fromFilePath(imagePath),
    );
    final size = await _imageSize(imagePath);
    return ocrResultFromMlKit(
      recognized,
      imageWidth: size?.$1,
      imageHeight: size?.$2,
    );
  }

  /// Releases the native recognizer. Safe to call more than once.
  Future<void> close() async {
    final recognizer = _recognizer;
    _recognizer = null;
    await recognizer?.close();
  }
}

/// Maps ML Kit output to an [OcrResult]: one [OcrLine] per text line (not
/// per block), in reading order.
OcrResult ocrResultFromMlKit(
  RecognizedText recognized, {
  int? imageWidth,
  int? imageHeight,
}) {
  final lines = [
    for (final block in recognized.blocks)
      for (final line in block.lines)
        OcrLine(
          text: line.text.trim(),
          left: line.boundingBox.left,
          top: line.boundingBox.top,
          width: line.boundingBox.width,
          height: line.boundingBox.height,
          confidence: line.confidence,
        ),
  ];
  return OcrResult(
    lines: sortReadingOrder(lines),
    imageWidth: imageWidth,
    imageHeight: imageHeight,
  );
}

/// Width and height of the image as ML Kit sees it: ML Kit applies the JPEG
/// EXIF orientation, so 90-degree orientations swap the sides. Null when the
/// header can't be read.
Future<(int, int)?> _imageSize(String path) async {
  try {
    return imageSizeFromBytes(await File(path).readAsBytes());
  } on Object {
    return null;
  }
}

/// Reads the (EXIF-oriented) size from an image file's header.
(int, int)? imageSizeFromBytes(Uint8List bytes) {
  final decoder = img.findDecoderForData(bytes);
  final info = decoder?.startDecode(bytes);
  if (info == null || info.width <= 0 || info.height <= 0) return null;
  final orientation = decoder is img.JpegDecoder
      ? img.decodeJpgExif(bytes)?.imageIfd.orientation ?? 1
      : 1;
  return orientation >= 5 && orientation <= 8
      ? (info.height, info.width)
      : (info.width, info.height);
}
