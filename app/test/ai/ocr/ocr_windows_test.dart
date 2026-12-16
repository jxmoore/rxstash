import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/ai/ocr_windows.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = WindowsOcrEngine.defaultChannel;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void mock(Future<Object?>? Function(MethodCall call)? handler) =>
      messenger.setMockMethodCallHandler(channel, handler);

  tearDown(() => mock(null));

  test('uses the rxstash/ocr channel', () {
    expect(channel.name, 'rxstash/ocr');
  });

  group('isAvailable', () {
    test('returns the platform answer', () async {
      mock((call) async => call.method == 'isAvailable');
      expect(await const WindowsOcrEngine().isAvailable(), isTrue);
    });

    test('is false when the channel is missing or fails', () async {
      expect(await const WindowsOcrEngine().isAvailable(), isFalse);
      mock((call) async => throw PlatformException(code: 'boom'));
      expect(await const WindowsOcrEngine().isAvailable(), isFalse);
    });
  });

  group('recognize', () {
    test('sends the path and maps lines in reading order', () async {
      MethodCall? received;
      mock((call) async {
        received = call;
        return {
          'width': 800,
          'height': 1200,
          'lines': [
            {
              'text': r'$42.00',
              'left': 600.0,
              'top': 498.0,
              'width': 120.0,
              'height': 30.0,
            },
            {
              'text': 'Walgreens',
              'left': 40,
              'top': 20,
              'width': 300,
              'height': 50,
            },
            {
              'text': 'Amount due',
              'left': 40.0,
              'top': 500.0,
              'width': 200.0,
              'height': 30.0,
            },
          ],
        };
      });

      final result = await const WindowsOcrEngine().recognize(r'C:\r\a.jpg');

      expect(received!.method, 'recognize');
      expect(received!.arguments, {'path': r'C:\r\a.jpg'});
      expect(result.lines.map((l) => l.text), [
        'Walgreens',
        'Amount due',
        r'$42.00',
      ]);
      final first = result.lines.first;
      expect(
        [first.left, first.top, first.width, first.height],
        [40, 20, 300, 50],
      );
      expect(first.confidence, isNull);
      expect(result.imageWidth, 800);
      expect(result.imageHeight, 1200);
    });

    test('a null reply is an empty result', () async {
      mock((call) async => null);
      expect((await const WindowsOcrEngine().recognize('x.png')).isEmpty, true);
    });

    test('passes platform errors through with their codes', () async {
      mock(
        (call) async =>
            throw PlatformException(code: 'not_found', message: 'No such file'),
      );
      await expectLater(
        const WindowsOcrEngine().recognize('missing.png'),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'not_found'),
        ),
      );
    });
  });

  test('ocrResultFromChannel tolerates missing fields', () {
    final result = ocrResultFromChannel({
      'lines': [
        {'text': 'only text'},
        'junk',
      ],
    });
    expect(result.lines.single.text, 'only text');
    expect(result.lines.single.width, 0);
    expect(result.imageWidth, isNull);
  });
}
