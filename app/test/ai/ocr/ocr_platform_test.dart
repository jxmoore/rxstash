import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/ocr_mlkit.dart';
import 'package:rxstash/ai/ocr_windows.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  OcrEngine engineFor(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    return container.read(ocrEngineProvider);
  }

  test('Android uses ML Kit', () {
    expect(engineFor(TargetPlatform.android), isA<MlKitOcrEngine>());
  });

  test('Windows uses Windows.Media.Ocr', () {
    expect(engineFor(TargetPlatform.windows), isA<WindowsOcrEngine>());
  });

  test('other platforms have no OCR', () {
    for (final p in [
      TargetPlatform.iOS,
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.fuchsia,
    ]) {
      expect(engineFor(p), isA<UnavailableOcrEngine>(), reason: '$p');
    }
  });

  test('disposing the provider closes the ML Kit recognizer', () async {
    const channel = MethodChannel('google_mlkit_text_recognizer');
    final methods = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          ..setMockMethodCallHandler(channel, (call) async {
            methods.add(call.method);
            return call.method == 'vision#startTextRecognizer'
                ? {'text': '', 'blocks': <Object?>[]}
                : null;
          });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final container = ProviderContainer();
    final engine = container.read(ocrEngineProvider);
    await engine.recognize('does-not-exist.png');
    container.dispose();
    await Future<void>.delayed(Duration.zero);

    expect(methods, [
      'vision#startTextRecognizer',
      'vision#closeTextRecognizer',
    ]);
  });

  test('tests can override the engine', () {
    final container = ProviderContainer(
      overrides: [
        ocrEngineProvider.overrideWithValue(const UnavailableOcrEngine()),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(ocrEngineProvider), isA<UnavailableOcrEngine>());
  });
}
