import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/ocr_mlkit.dart';
import 'package:rxstash/ai/ocr_windows.dart';

/// Picks the [OcrEngine] for [platform] (default: [defaultTargetPlatform],
/// which tests can set with `debugDefaultTargetPlatformOverride`).
///
/// Android gets ML Kit, Windows gets Windows.Media.Ocr, everything else gets
/// [UnavailableOcrEngine]. The ML Kit recognizer is closed when [ref] is
/// disposed.
OcrEngine createPlatformOcrEngine(Ref ref, {TargetPlatform? platform}) {
  if (kIsWeb) return const UnavailableOcrEngine();
  switch (platform ?? defaultTargetPlatform) {
    case TargetPlatform.android:
      final engine = MlKitOcrEngine();
      ref.onDispose(engine.close);
      return engine;
    case TargetPlatform.windows:
      return const WindowsOcrEngine();
    case TargetPlatform.iOS:
    case TargetPlatform.fuchsia:
    case TargetPlatform.linux:
    case TargetPlatform.macOS:
      return const UnavailableOcrEngine();
  }
}
