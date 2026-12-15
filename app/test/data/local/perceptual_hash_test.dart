import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:rxstash/data/local/perceptual_hash.dart';

/// Smooth diagonal gradient with a few dark blocks.
img.Image scene({int width = 640, int height = 480}) {
  final image = img.Image(width: width, height: height);
  for (final pixel in image) {
    final v = (pixel.x / width * 180 + pixel.y / height * 60).round();
    pixel.setRgb(v, v, v);
  }
  img.fillRect(
    image,
    x1: width ~/ 8,
    y1: height ~/ 6,
    x2: width ~/ 3,
    y2: height ~/ 2,
    color: img.ColorRgb8(10, 10, 10),
  );
  img.fillRect(
    image,
    x1: width * 5 ~/ 8,
    y1: height * 3 ~/ 5,
    x2: width * 7 ~/ 8,
    y2: height * 5 ~/ 6,
    color: img.ColorRgb8(250, 250, 250),
  );
  return image;
}

/// Checkerboard whose cells line up with the 9×8 hash grid, with
/// brightness falling from left to right: structurally unlike [scene].
img.Image checkerboard({int width = 640, int height = 480}) {
  final image = img.Image(width: width, height: height);
  for (final pixel in image) {
    final cx = pixel.x * 9 ~/ width;
    final cy = pixel.y * 8 ~/ height;
    final base = 240 - cx * 20;
    final v = (cx + cy).isEven ? base : base ~/ 3;
    pixel.setRgb(v, v, v);
  }
  return image;
}

void main() {
  test('hash is 16 lowercase hex chars', () {
    expect(perceptualHash(scene()), matches(RegExp(r'^[0-9a-f]{16}$')));
  });

  test('identical images give distance 0', () {
    expect(
      hammingDistance(perceptualHash(scene()), perceptualHash(scene())),
      0,
    );
  });

  test('slightly brightened copy is near-identical', () {
    final original = scene();
    final brighter = img.adjustColor(scene(), brightness: 1.08);
    final d = hammingDistance(
      perceptualHash(original),
      perceptualHash(brighter),
    );
    expect(d, lessThanOrEqualTo(6));
  });

  test('rescaled copy is near-identical', () {
    final original = scene();
    final smaller = img.copyResize(
      original,
      width: 320,
      interpolation: img.Interpolation.average,
    );
    final d = hammingDistance(
      perceptualHash(original),
      perceptualHash(smaller),
    );
    expect(d, lessThanOrEqualTo(6));
  });

  test('very different images are far apart', () {
    final d = hammingDistance(
      perceptualHash(scene()),
      perceptualHash(checkerboard()),
    );
    expect(d, greaterThan(20), reason: 'distance $d');
  });

  test('hammingDistance counts bits and validates input', () {
    expect(hammingDistance('0000000000000000', 'ffffffffffffffff'), 64);
    expect(hammingDistance('0000000000000001', '0000000000000003'), 1);
    expect(() => hammingDistance('00', '000'), throwsArgumentError);
    expect(() => hammingDistance('zz', '00'), throwsArgumentError);
  });
}
