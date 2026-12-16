import 'package:flutter/services.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/ocr_reading_order.dart';

/// Windows OCR through Windows.Media.Ocr (#40), built into Windows 10/11.
///
/// The C++ side lives in `windows/runner/ocr_channel.cpp`. `recognize` throws
/// a [PlatformException] with code `not_found`, `decode_failed`,
/// `no_ocr_language` or `ocr_failed` when it can't read the image.
class WindowsOcrEngine implements OcrEngine {
  const new({this._channel = defaultChannel});

  /// The runner's OCR channel.
  static const MethodChannel defaultChannel = MethodChannel('rxstash/ocr');

  final MethodChannel _channel;

  @override
  Future<bool> isAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<OcrResult> recognize(String imagePath) async {
    final reply = await _channel.invokeMapMethod<Object?, Object?>(
      'recognize',
      {'path': imagePath},
    );
    return reply == null ? OcrResult.empty : ocrResultFromChannel(reply);
  }
}

/// Maps the channel reply `{lines: [{text, left, top, width, height}],
/// width, height}` to an [OcrResult] in reading order.
OcrResult ocrResultFromChannel(Map<Object?, Object?> reply) {
  final rawLines = reply['lines'] as List<Object?>? ?? const [];
  final lines = [
    for (final raw in rawLines.whereType<Map<Object?, Object?>>())
      OcrLine(
        text: (raw['text'] as String? ?? '').trim(),
        left: _num(raw['left']),
        top: _num(raw['top']),
        width: _num(raw['width']),
        height: _num(raw['height']),
      ),
  ];
  return OcrResult(
    lines: sortReadingOrder(lines),
    imageWidth: (reply['width'] as num?)?.toInt(),
    imageHeight: (reply['height'] as num?)?.toInt(),
  );
}

double _num(Object? value) => (value as num?)?.toDouble() ?? 0;
