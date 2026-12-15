import 'package:image/image.dart' as img;

/// Width of the dHash sample grid. One more than [_hashHeight] so each row
/// yields eight left-to-right comparisons.
const int _hashWidth = 9;
const int _hashHeight = 8;

/// 64-bit difference hash (dHash) of [image], as 16 lowercase hex chars.
///
/// The image is shrunk to 9×8, converted to luminance, and each bit records
/// whether a pixel is brighter than its right-hand neighbour. Small edits
/// (recompression, resizing, slight brightness changes) flip few bits, so
/// near-duplicates have a small [hammingDistance]. Duplicate detection (#56)
/// treats a distance of 6 or less as "near-identical".
String perceptualHash(img.Image image) {
  final small = img.copyResize(
    image,
    width: _hashWidth,
    height: _hashHeight,
    maintainAspect: false,
    interpolation: img.Interpolation.average,
  );

  final buffer = StringBuffer();
  var nibble = 0;
  var bitsInNibble = 0;
  for (var y = 0; y < _hashHeight; y++) {
    for (var x = 0; x < _hashWidth - 1; x++) {
      final left = small.getPixel(x, y).luminanceNormalized;
      final right = small.getPixel(x + 1, y).luminanceNormalized;
      nibble = (nibble << 1) | (left > right ? 1 : 0);
      bitsInNibble++;
      if (bitsInNibble == 4) {
        buffer.write(nibble.toRadixString(16));
        nibble = 0;
        bitsInNibble = 0;
      }
    }
  }
  return buffer.toString();
}

/// Number of differing bits between two hex hashes of equal length.
///
/// Throws an [ArgumentError] if the lengths differ or either string is not
/// valid hex.
int hammingDistance(String a, String b) {
  if (a.length != b.length) {
    throw ArgumentError('Hashes differ in length: ${a.length} vs ${b.length}');
  }
  var distance = 0;
  for (var i = 0; i < a.length; i++) {
    final x = int.tryParse(a[i], radix: 16);
    final y = int.tryParse(b[i], radix: 16);
    if (x == null || y == null) {
      throw ArgumentError('Not a hex hash: "$a" / "$b"');
    }
    var diff = x ^ y;
    while (diff != 0) {
      distance += diff & 1;
      diff >>= 1;
    }
  }
  return distance;
}
