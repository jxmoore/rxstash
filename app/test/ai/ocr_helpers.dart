import 'package:rxstash/ai/ocr.dart';

/// One OCR line per string, stacked top to bottom.
OcrResult ocrOf(List<String> texts) => OcrResult(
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

/// Rows of boxes: each row is a list of (text, left) on the same line.
OcrResult ocrRows(List<List<(String, double)>> rows) => OcrResult(
  lines: [
    for (var r = 0; r < rows.length; r++)
      for (final (text, left) in rows[r])
        OcrLine(
          text: text,
          left: left,
          top: 20.0 + r * 42,
          width: text.length * 15.0,
          height: 30,
        ),
  ],
  imageWidth: 1000,
  imageHeight: 40 + rows.length * 42,
);
