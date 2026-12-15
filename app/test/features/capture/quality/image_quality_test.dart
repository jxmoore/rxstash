import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:rxstash/features/capture/quality/image_quality.dart';

/// Black text-like bars on white paper.
img.Image receiptLike({int width = 800, int height = 1000}) {
  final image = img.Image(width: width, height: height)
    ..clear(img.ColorRgb8(245, 245, 245));
  for (var y = 40; y < height - 40; y += 24) {
    for (var x = 40; x < width - 40; x += 60) {
      img.fillRect(
        image,
        x1: x,
        y1: y,
        x2: x + 40,
        y2: y + 10,
        color: img.ColorRgb8(20, 20, 20),
      );
    }
  }
  return image;
}

Uint8List png(img.Image image) => img.encodePng(image);

void main() {
  test('sharp high-contrast pattern is not flagged', () {
    final report = analyzeImageQuality(png(receiptLike()));
    expect(report.isBlurry, isFalse, reason: '$report');
    expect(report.isDark, isFalse, reason: '$report');
    expect(report.isLowContrast, isFalse, reason: '$report');
    expect(report.hasProblem, isFalse);
    expect(report.primaryIssue, isNull);
  });

  test('strongly blurred pattern is blurry', () {
    final blurred = img.gaussianBlur(receiptLike(), radius: 12);
    final report = analyzeImageQuality(png(blurred));
    expect(report.isBlurry, isTrue, reason: '$report');
    expect(report.hasProblem, isTrue);
    expect(report.primaryIssue, QualityIssue.blurry);
  });

  test('near-black image is dark', () {
    final image = img.Image(width: 300, height: 400)
      ..clear(img.ColorRgb8(12, 12, 12));
    final report = analyzeImageQuality(png(image));
    expect(report.isDark, isTrue, reason: '$report');
    expect(report.primaryIssue, QualityIssue.dark);
  });

  test('flat mid-gray image is low contrast but not dark', () {
    final image = img.Image(width: 300, height: 400)
      ..clear(img.ColorRgb8(128, 128, 128));
    final report = analyzeImageQuality(png(image));
    expect(report.isLowContrast, isTrue, reason: '$report');
    expect(report.isDark, isFalse);
    expect(report.primaryIssue, QualityIssue.lowContrast);
    expect(report.brightness, closeTo(128, 1));
  });

  test('throws on bytes that are not an image', () {
    expect(
      () => analyzeImageQuality(Uint8List.fromList([1, 2, 3, 4])),
      throwsFormatException,
    );
  });

  test('background wrapper matches the pure function', () async {
    final bytes = png(receiptLike(width: 200, height: 260));
    final direct = analyzeImageQuality(bytes);
    final isolated = await analyzeImageQualityInBackground(bytes);
    expect(isolated.blurScore, direct.blurScore);
    expect(isolated.brightness, direct.brightness);
  });
}
