import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:rxstash/ai/ocr_mlkit.dart';

import '../../test_temp.dart';

TextLine mlLine(String text, Rect box, {double? confidence}) => TextLine(
  text: text,
  elements: const [],
  boundingBox: box,
  recognizedLanguages: const [],
  cornerPoints: const <Point<int>>[],
  confidence: confidence,
  angle: null,
);

TextBlock mlBlock(List<TextLine> lines) => TextBlock(
  text: lines.map((l) => l.text).join('\n'),
  lines: lines,
  boundingBox: Rect.zero,
  recognizedLanguages: const [],
  cornerPoints: const <Point<int>>[],
);

Map<String, Object?> jsonLine(
  String text,
  double l,
  double t,
  double r,
  double b,
) => {
  'text': text,
  'rect': {'left': l, 'top': t, 'right': r, 'bottom': b},
  'recognizedLanguages': <Object?>[],
  'points': <Object?>[],
  'elements': <Object?>[],
  'confidence': 0.9,
  'angle': 0.0,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ocrResultFromMlKit', () {
    test('maps lines (not blocks) with boxes, in reading order', () {
      final recognized = RecognizedText(
        text: '',
        blocks: [
          // ML Kit puts the amount column in its own block, after the labels.
          mlBlock([mlLine(r'$12.34', const Rect.fromLTRB(300, 102, 380, 122))]),
          mlBlock([
            mlLine('CVS Pharmacy', const Rect.fromLTRB(10, 10, 200, 40)),
            mlLine(
              ' TOTAL ',
              const Rect.fromLTRB(10, 100, 90, 120),
              confidence: 0.8,
            ),
          ]),
        ],
      );

      final result = ocrResultFromMlKit(
        recognized,
        imageWidth: 400,
        imageHeight: 600,
      );

      expect(result.lines.map((l) => l.text), [
        'CVS Pharmacy',
        'TOTAL',
        r'$12.34',
      ]);
      final total = result.lines[1];
      expect(total.left, 10);
      expect(total.top, 100);
      expect(total.width, 80);
      expect(total.height, 20);
      expect(total.confidence, 0.8);
      expect(result.imageWidth, 400);
      expect(result.imageHeight, 600);
      expect(result.text, 'CVS Pharmacy\nTOTAL\n\$12.34');
    });

    test('no blocks gives an empty result', () {
      expect(
        ocrResultFromMlKit(RecognizedText(text: '', blocks: const [])).isEmpty,
        isTrue,
      );
    });
  });

  group('imageSizeFromBytes', () {
    test('reads PNG and JPEG sizes', () {
      final image = img.Image(width: 30, height: 20);
      expect(imageSizeFromBytes(img.encodePng(image)), (30, 20));
      expect(imageSizeFromBytes(img.encodeJpg(image)), (30, 20));
    });

    test('swaps sides for rotated EXIF orientations', () {
      final image = img.Image(width: 30, height: 20)
        ..exif.imageIfd.orientation = 6;
      expect(imageSizeFromBytes(img.encodeJpg(image)), (20, 30));
    });

    test('returns null for non-images', () {
      expect(imageSizeFromBytes(Uint8List.fromList([1, 2, 3])), isNull);
    });
  });

  group('MlKitOcrEngine', () {
    const channel = MethodChannel('google_mlkit_text_recognizer');
    final calls = <MethodCall>[];
    late Directory dir;

    setUp(() {
      calls.clear();
      dir = tempDir('rxstash_ocr_mlkit');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method != 'vision#startTextRecognizer') return null;
            return {
              'text': 'Rx\nTOTAL',
              'blocks': [
                {
                  'text': 'Rx\nTOTAL',
                  'rect': {'left': 0, 'top': 0, 'right': 0, 'bottom': 0},
                  'recognizedLanguages': <Object?>[],
                  'points': <Object?>[],
                  'lines': [
                    jsonLine('TOTAL', 5, 60, 80, 80),
                    jsonLine('Rx', 5, 5, 40, 25),
                  ],
                },
              ],
            };
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      deleteTempDir(dir);
    });

    test('recognizes a file with the Latin script and closes', () async {
      final file = File('${dir.path}/r.png')
        ..writeAsBytesSync(img.encodePng(img.Image(width: 50, height: 90)));
      final engine = MlKitOcrEngine();

      expect(await engine.isAvailable(), isTrue);
      final result = await engine.recognize(file.path);
      expect(result.lines.map((l) => l.text), ['Rx', 'TOTAL']);
      expect(result.imageWidth, 50);
      expect(result.imageHeight, 90);

      final start = calls.single.arguments as Map<Object?, Object?>;
      expect(start['script'], TextRecognitionScript.latin.index);
      expect((start['imageData']! as Map)['path'], file.path);

      await engine.close();
      await engine.close();
      expect(calls.map((c) => c.method), [
        'vision#startTextRecognizer',
        'vision#closeTextRecognizer',
      ]);
    });
  });
}
