import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/ocr_json.dart';

void main() {
  test('round-trips an OcrResult', () {
    const r = OcrResult(
      lines: [
        OcrLine(
          text: 'TOTAL',
          left: 1.5,
          top: 2,
          width: 30,
          height: 10,
          confidence: 0.9,
        ),
        OcrLine(text: r'$5.00', left: 100, top: 2, width: 20, height: 10),
      ],
      imageWidth: 800,
      imageHeight: 1200,
    );
    final back = decodeOcrResult(encodeOcrResult(r));
    expect(back.imageWidth, 800);
    expect(back.imageHeight, 1200);
    expect(back.lines, hasLength(2));
    expect(back.lines[0].text, 'TOTAL');
    expect(back.lines[0].left, 1.5);
    expect(back.lines[0].confidence, 0.9);
    expect(back.lines[1].text, r'$5.00');
    expect(back.lines[1].confidence, isNull);
    expect(back.text, r.text);
  });

  test('tolerates missing boxes and sizes', () {
    final r = ocrResultFromJson({
      'lines': [
        {'text': 'hello', 'left': 3},
      ],
    });
    expect(r.lines.single.text, 'hello');
    expect(r.lines.single.left, 3);
    expect(r.lines.single.height, 0);
    expect(r.imageWidth, isNull);
    expect(ocrResultFromJson(const {}).isEmpty, isTrue);
  });

  test('omits null fields', () {
    final json = ocrResultToJson(OcrResult.empty);
    expect(json.containsKey('imageWidth'), isFalse);
    expect(json['lines'], isEmpty);
  });
}
