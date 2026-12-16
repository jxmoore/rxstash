import 'dart:convert';

import 'package:rxstash/ai/ocr.dart';

/// JSON form of an [OcrLine].
Map<String, Object?> ocrLineToJson(OcrLine l) => {
  'text': l.text,
  'left': l.left,
  'top': l.top,
  'width': l.width,
  'height': l.height,
  if (l.confidence != null) 'confidence': l.confidence,
};

/// Reads an [OcrLine] from [ocrLineToJson]'s shape. Missing boxes are 0.
OcrLine ocrLineFromJson(Map<String, Object?> json) => OcrLine(
  text: json['text']! as String,
  left: (json['left'] as num?)?.toDouble() ?? 0,
  top: (json['top'] as num?)?.toDouble() ?? 0,
  width: (json['width'] as num?)?.toDouble() ?? 0,
  height: (json['height'] as num?)?.toDouble() ?? 0,
  confidence: (json['confidence'] as num?)?.toDouble(),
);

/// JSON form of an [OcrResult] (used by the eval set and debug dumps).
Map<String, Object?> ocrResultToJson(OcrResult r) => {
  if (r.imageWidth != null) 'imageWidth': r.imageWidth,
  if (r.imageHeight != null) 'imageHeight': r.imageHeight,
  'lines': [for (final l in r.lines) ocrLineToJson(l)],
};

/// Reads an [OcrResult] from [ocrResultToJson]'s shape.
OcrResult ocrResultFromJson(Map<String, Object?> json) => OcrResult(
  lines: [
    for (final l in (json['lines'] as List<Object?>? ?? const []))
      ocrLineFromJson((l! as Map).cast<String, Object?>()),
  ],
  imageWidth: (json['imageWidth'] as num?)?.toInt(),
  imageHeight: (json['imageHeight'] as num?)?.toInt(),
);

/// Pretty-printed JSON text for [r].
String encodeOcrResult(OcrResult r) =>
    const JsonEncoder.withIndent('  ').convert(ocrResultToJson(r));

/// Parses JSON text written by [encodeOcrResult].
OcrResult decodeOcrResult(String source) =>
    ocrResultFromJson((jsonDecode(source) as Map).cast<String, Object?>());
