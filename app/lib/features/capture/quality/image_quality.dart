import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Thresholds for the capture quality check (docs/PLAN.md section 7).
///
/// These are first guesses from synthetic images. They will be tuned on real
/// receipt photos from the eval set (#42); keep them all here so that tuning
/// touches one place.
abstract final class QualityThresholds {
  /// Long edge the image is shrunk to before analysis. Scores depend on this
  /// size, so changing it means re-tuning [minBlurScore].
  static const int analysisLongEdge = 500;

  /// Variance of the Laplacian below which the image counts as blurry.
  static const double minBlurScore = 100;

  /// Mean brightness (0–255) below which the image counts as too dark.
  static const double minBrightness = 60;

  /// Brightness standard deviation (0–255) below which the image counts as
  /// low contrast.
  static const double minContrast = 25;
}

/// Why a capture looks poor. Listed in the order shown to the user: the
/// first matching reason is the one the warning names.
enum QualityIssue {
  dark('The photo is too dark.'),
  lowContrast('The photo has very low contrast.'),
  blurry('The photo looks blurry.');

  new(this.message);

  /// One-line explanation for the warning dialog.
  final String message;
}

/// Result of [analyzeImageQuality].
class QualityReport {
  const new({
    required this.blurScore,
    required this.brightness,
    required this.contrast,
  });

  /// Variance of the Laplacian on the downscaled grayscale image. Higher is
  /// sharper.
  final double blurScore;

  /// Mean brightness, 0 (black) to 255 (white).
  final double brightness;

  /// Standard deviation of brightness, 0–255.
  final double contrast;

  bool get isBlurry => blurScore < QualityThresholds.minBlurScore;
  bool get isDark => brightness < QualityThresholds.minBrightness;
  bool get isLowContrast => contrast < QualityThresholds.minContrast;

  /// Whether the capture should trigger the retake prompt.
  bool get hasProblem => isBlurry || isDark || isLowContrast;

  /// Every issue found, most important first.
  List<QualityIssue> get issues => [
    if (isDark) QualityIssue.dark,
    if (isLowContrast) QualityIssue.lowContrast,
    if (isBlurry) QualityIssue.blurry,
  ];

  /// The issue to tell the user about, or null if there is none.
  QualityIssue? get primaryIssue {
    final all = issues;
    return all.isEmpty ? null : all.first;
  }

  @override
  String toString() =>
      'QualityReport(blur: ${blurScore.toStringAsFixed(1)}, '
      'brightness: ${brightness.toStringAsFixed(1)}, '
      'contrast: ${contrast.toStringAsFixed(1)})';
}

/// Scores the sharpness, brightness and contrast of an encoded image.
///
/// Pure and synchronous, so it can run in an isolate. Throws a
/// [FormatException] if [bytes] are not a decodable image.
QualityReport analyzeImageQuality(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw const FormatException('Not a decodable image');
  }
  return analyzeDecodedImageQuality(decoded);
}

/// Same as [analyzeImageQuality], for an already decoded image.
QualityReport analyzeDecodedImageQuality(img.Image image) {
  final small = _shrink(image, QualityThresholds.analysisLongEdge);
  final w = small.width;
  final h = small.height;

  // Grayscale luminance, 0–255.
  final gray = Float64List(w * h);
  var sum = 0.0;
  for (final pixel in small) {
    final l = pixel.luminanceNormalized.toDouble() * 255;
    gray[pixel.y * w + pixel.x] = l;
    sum += l;
  }
  final mean = sum / gray.length;
  var sq = 0.0;
  for (final l in gray) {
    sq += (l - mean) * (l - mean);
  }
  final contrast = math.sqrt(sq / gray.length);

  return QualityReport(
    blurScore: _laplacianVariance(gray, w, h),
    brightness: mean,
    contrast: contrast,
  );
}

/// Runs [analyzeImageQuality] on a background isolate.
Future<QualityReport> analyzeImageQualityInBackground(Uint8List bytes) =>
    Isolate.run(() => analyzeImageQuality(bytes));

/// Variance of the 3×3 Laplacian (0 1 0 / 1 -4 1 / 0 1 0) over interior
/// pixels.
double _laplacianVariance(Float64List gray, int w, int h) {
  if (w < 3 || h < 3) return 0;
  var sum = 0.0;
  var sq = 0.0;
  var n = 0;
  for (var y = 1; y < h - 1; y++) {
    final row = y * w;
    for (var x = 1; x < w - 1; x++) {
      final i = row + x;
      final lap =
          gray[i - w] + gray[i + w] + gray[i - 1] + gray[i + 1] - 4 * gray[i];
      sum += lap;
      sq += lap * lap;
      n++;
    }
  }
  final mean = sum / n;
  return sq / n - mean * mean;
}

img.Image _shrink(img.Image image, int longEdge) {
  if (math.max(image.width, image.height) <= longEdge) return image;
  return image.width >= image.height
      ? img.copyResize(
          image,
          width: longEdge,
          interpolation: img.Interpolation.average,
        )
      : img.copyResize(
          image,
          height: longEdge,
          interpolation: img.Interpolation.average,
        );
}
