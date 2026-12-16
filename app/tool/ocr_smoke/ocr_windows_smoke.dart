// Real Windows.Media.Ocr check (#40), run as the app on a Windows desktop:
//   flutter run -d windows -t tool/ocr_smoke/ocr_windows_smoke.dart
// Prints "OCR SMOKE PASS" or "OCR SMOKE FAIL: ..." and exits with 0 or 1.
// (The project has no integration_test dependency, so this is a plain main.)

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;
import 'package:rxstash/ai/ocr.dart';
import 'package:rxstash/ai/ocr_windows.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final failures = <String>[];
  void check(bool ok, String what) {
    stdout.writeln('${ok ? 'ok  ' : 'FAIL'} $what');
    if (!ok) failures.add(what);
  }

  const engine = WindowsOcrEngine();
  final dir = Directory.systemTemp.createTempSync('rxstash_ocr_smoke');
  try {
    check(await engine.isAvailable(), 'isAvailable');

    final image = img.Image(width: 1000, height: 360)
      ..clear(img.ColorRgb8(255, 255, 255));
    final black = img.ColorRgb8(0, 0, 0);
    for (final (text, y) in [
      ('PHARMACY RECEIPT', 40),
      ('TOTAL 42.00', 160),
      ('THANK YOU', 260),
    ]) {
      img.drawString(image, text, font: img.arial48, x: 40, y: y, color: black);
    }
    final png = File('${dir.path}/receipt.png')
      ..writeAsBytesSync(img.encodePng(image));

    final watch = Stopwatch()..start();
    final result = await engine.recognize(png.path);
    stdout.writeln('recognized in ${watch.elapsedMilliseconds} ms:');
    for (final l in result.lines) {
      stdout.writeln(
        '  "${l.text}" [${l.left.round()},${l.top.round()} '
        '${l.width.round()}x${l.height.round()}]',
      );
    }
    check(result.imageWidth == 1000 && result.imageHeight == 360, 'image size');
    final text = result.text.toUpperCase();
    for (final word in ['PHARMACY', 'RECEIPT', 'TOTAL', '42.00', 'THANK']) {
      check(text.contains(word), 'text contains $word');
    }
    check(
      result.lines.isNotEmpty &&
          result.lines.first.text.toUpperCase().contains('PHARMACY') &&
          result.lines.first.top < 120,
      'first line is the top line, with its box',
    );

    // Wider than OcrEngine.MaxImageDimension (10000): downscaled for OCR,
    // boxes mapped back to full-size pixels.
    final wide = img.Image(width: 12000, height: 900)
      ..clear(img.ColorRgb8(255, 255, 255));
    img.drawString(
      wide,
      'AMOUNT DUE',
      font: img.arial48,
      x: 40,
      y: 400,
      color: black,
    );
    final widePng = File('${dir.path}/wide.png')
      ..writeAsBytesSync(img.encodePng(wide));
    final wideResult = await engine.recognize(widePng.path);
    final due = wideResult.lines.where(
      (l) => l.text.toUpperCase().contains('AMOUNT'),
    );
    String box(OcrLine l) =>
        '"${l.text}" [${l.left.round()},${l.top.round()} '
        '${l.width.round()}x${l.height.round()}]';
    final boxes = due.map(box).toList();
    stdout.writeln(
      'wide image: ${wideResult.imageWidth}x${wideResult.imageHeight} $boxes',
    );
    check(
      wideResult.imageWidth == 12000 &&
          due.isNotEmpty &&
          (due.first.left - 40).abs() < 20 &&
          (due.first.top - 403).abs() < 20,
      'oversized image is downscaled and boxes map back',
    );

    Future<String?> codeFor(String path) async {
      try {
        await engine.recognize(path);
        return null;
      } on PlatformException catch (e) {
        return e.code;
      }
    }

    check(
      await codeFor(r'C:\definitely\not\here.png') == 'not_found',
      'missing file -> not_found',
    );
    final bad = File('${dir.path}/bad.png')..writeAsStringSync('not a png');
    check(
      await codeFor(bad.path) == 'decode_failed',
      'non-image -> decode_failed',
    );
  } on Object catch (e) {
    failures.add('$e');
  } finally {
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Locked; the OS cleans temp later.
    }
  }

  stdout.writeln(
    failures.isEmpty
        ? 'OCR SMOKE PASS'
        : 'OCR SMOKE FAIL: ${failures.join('; ')}',
  );
  exit(failures.isEmpty ? 0 : 1);
}
