import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:rxstash/data/local/perceptual_hash.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';

/// Long edge, in pixels, that stored images are shrunk to (never enlarged).
const int maxImageLongEdge = 2000;

/// JPEG quality for stored images and thumbnails.
const int storedJpegQuality = 85;

/// Long edge, in pixels, of generated thumbnails.
const int thumbnailLongEdge = 400;

/// Name of the per-receipt folder holding thumbnails.
const String thumbnailDirName = '.thumbs';

/// Thrown when added bytes are neither a PDF nor a decodable image (for
/// example HEIC, which the `image` package cannot decode).
class UnsupportedAttachmentException implements Exception {
  const new(this.originalName);

  final String originalName;

  @override
  String toString() =>
      'UnsupportedAttachmentException: "$originalName" is not a supported '
      'image or PDF';
}

/// Stores receipt attachments on disk, one folder per receipt:
///
/// ```text
/// <base>/<receiptId>/img_1.jpg
/// <base>/<receiptId>/orig_1.png         (only with keepOriginal)
/// <base>/<receiptId>/doc_1.pdf
/// <base>/<receiptId>/.thumbs/img_1.jpg.jpg
/// ```
///
/// Images are compressed on the way in (docs/PLAN.md section 5, "Large
/// files"); decoding and encoding run on a background isolate.
class ImageStore {
  new(this.baseDir);

  /// Root folder; in production `<documents>/RxStash/receipts`.
  final Directory baseDir;

  /// Serializes adds so concurrent calls never pick the same file number.
  Future<void> _lock = Future<void>.value();

  /// The production base folder.
  static Future<Directory> defaultBaseDir() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory(p.join(docs.path, 'RxStash', 'receipts'));
  }

  /// Folder holding every file of [receiptId].
  Directory receiptDir(String receiptId) {
    _checkSegment(receiptId);
    return Directory(p.join(baseDir.path, receiptId));
  }

  /// The stored file for [attachment].
  File fileFor(String receiptId, Attachment attachment) {
    _checkSegment(attachment.file);
    return File(p.join(receiptDir(receiptId).path, attachment.file));
  }

  /// The thumbnail for [attachment], or null if it has none (PDFs, or a
  /// thumbnail that was never generated).
  File? thumbnailFor(String receiptId, Attachment attachment) {
    final thumb = _thumbFile(receiptId, attachment.file);
    return thumb.existsSync() ? thumb : null;
  }

  /// Stores [bytes] as a new attachment of [receiptId] and returns its
  /// metadata. Images are re-encoded as `img_<n>.jpg` (and the original kept
  /// as `orig_<n>.<ext>` if [keepOriginal]); PDFs are stored as `doc_<n>.pdf`.
  ///
  /// Throws [UnsupportedAttachmentException] for anything else.
  Future<Attachment> addAttachment({
    required String receiptId,
    required Uint8List bytes,
    required String originalName,
    AttachmentKind kind = AttachmentKind.receipt,
    bool keepOriginal = false,
  }) {
    final dir = receiptDir(receiptId);
    final result = _lock.then(
      (_) => _add(
        dir: dir,
        receiptId: receiptId,
        bytes: bytes,
        originalName: originalName,
        kind: kind,
        keepOriginal: keepOriginal,
      ),
    );
    _lock = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Attachment> _add({
    required Directory dir,
    required String receiptId,
    required Uint8List bytes,
    required String originalName,
    required AttachmentKind kind,
    required bool keepOriginal,
  }) async {
    if (isPdf(bytes)) {
      await dir.create(recursive: true);
      final n = await _nextNumber(dir, const ['doc_']);
      final name = 'doc_$n.pdf';
      await File(p.join(dir.path, name)).writeAsBytes(bytes, flush: true);
      return Attachment(file: name, mime: 'application/pdf', kind: kind);
    }

    final processed = await Isolate.run(() => processImage(bytes));
    if (processed == null) {
      throw UnsupportedAttachmentException(originalName);
    }

    await dir.create(recursive: true);
    final n = await _nextNumber(dir, const ['img_', 'orig_']);
    final name = 'img_$n.jpg';
    await File(p.join(dir.path, name))
        .writeAsBytes(processed.jpeg, flush: true);

    final thumb = _thumbFile(receiptId, name);
    await thumb.parent.create(recursive: true);
    await thumb.writeAsBytes(processed.thumbnail, flush: true);

    if (keepOriginal) {
      final ext = _originalExtension(originalName, processed.format);
      await File(p.join(dir.path, 'orig_$n.$ext'))
          .writeAsBytes(bytes, flush: true);
    }

    return Attachment(
      file: name,
      mime: 'image/jpeg',
      kind: kind,
      phash: processed.phash,
    );
  }

  /// Deletes [attachment], its thumbnail, and its kept original, if any.
  Future<void> deleteAttachment(String receiptId, Attachment attachment) async {
    await _deleteIfExists(fileFor(receiptId, attachment));
    await _deleteIfExists(_thumbFile(receiptId, attachment.file));

    final match = RegExp(r'^img_(\d+)\.jpg$').firstMatch(attachment.file);
    final dir = receiptDir(receiptId);
    if (match != null && dir.existsSync()) {
      final prefix = 'orig_${match.group(1)}.';
      await for (final entity in dir.list()) {
        if (entity is File && p.basename(entity.path).startsWith(prefix)) {
          await _deleteIfExists(entity);
        }
      }
    }
  }

  /// Deletes every file of [receiptId].
  Future<void> deleteReceiptFiles(String receiptId) async {
    final dir = receiptDir(receiptId);
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  }

  File _thumbFile(String receiptId, String file) {
    _checkSegment(file);
    return File(
      p.join(receiptDir(receiptId).path, thumbnailDirName, '$file.jpg'),
    );
  }

  /// Smallest n >= 1 not used by any file starting with one of [prefixes].
  static Future<int> _nextNumber(Directory dir, List<String> prefixes) async {
    final used = <int>{};
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      for (final prefix in prefixes) {
        if (!name.startsWith(prefix)) continue;
        final rest = name.substring(prefix.length);
        final digits = RegExp(r'^\d+').stringMatch(rest);
        if (digits != null) used.add(int.parse(digits));
      }
    }
    var n = 1;
    while (used.contains(n)) {
      n++;
    }
    return n;
  }

  static String _originalExtension(String originalName, img.ImageFormat fmt) {
    final ext = p.extension(originalName).replaceFirst('.', '').toLowerCase();
    if (RegExp(r'^[a-z0-9]{1,5}$').hasMatch(ext)) return ext;
    return switch (fmt) {
      img.ImageFormat.jpg => 'jpg',
      img.ImageFormat.invalid || img.ImageFormat.custom => 'bin',
      _ => fmt.name,
    };
  }

  static Future<void> _deleteIfExists(File file) async {
    if (file.existsSync()) await file.delete();
  }

  /// Rejects ids and file names that could escape the base folder.
  static void _checkSegment(String segment) {
    if (segment.isEmpty ||
        segment == '.' ||
        segment == '..' ||
        segment.contains('/') ||
        segment.contains(r'\')) {
      throw ArgumentError.value(segment, 'segment', 'Invalid path segment');
    }
  }
}

/// Whether [bytes] start with the PDF magic number `%PDF`.
bool isPdf(Uint8List bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x25 &&
    bytes[1] == 0x50 &&
    bytes[2] == 0x44 &&
    bytes[3] == 0x46;

/// Output of [processImage].
class ProcessedImage {
  const new({
    required this.jpeg,
    required this.thumbnail,
    required this.phash,
    required this.format,
    required this.width,
    required this.height,
  });

  /// Stored image: JPEG, long edge at most [maxImageLongEdge].
  final Uint8List jpeg;

  /// JPEG thumbnail, long edge at most [thumbnailLongEdge].
  final Uint8List thumbnail;

  /// Perceptual hash of the stored image.
  final String phash;

  /// Format of the input bytes.
  final img.ImageFormat format;

  /// Size of the stored image.
  final int width;
  final int height;
}

/// Decodes, orients, shrinks, hashes and re-encodes an image. Pure and
/// synchronous so it can run in an isolate. Returns null if [bytes] cannot
/// be decoded.
ProcessedImage? processImage(Uint8List bytes) {
  final decoder = img.findDecoderForData(bytes);
  if (decoder == null) return null;
  img.Image? decoded;
  try {
    decoded = decoder.decode(bytes);
  } on Object {
    return null;
  }
  if (decoded == null) return null;

  var image = decoded;
  final ifd = image.exif.imageIfd;
  if (ifd.hasOrientation && ifd.orientation != 1) {
    image = img.bakeOrientation(image);
  }
  // Drop alpha (JPEG has none) and any leftover metadata.
  image = _flatten(image);

  final stored = _shrink(image, maxImageLongEdge);
  final thumb = _shrink(stored, thumbnailLongEdge);

  return ProcessedImage(
    jpeg: img.encodeJpg(stored, quality: storedJpegQuality),
    thumbnail: img.encodeJpg(thumb, quality: storedJpegQuality),
    phash: perceptualHash(stored),
    format: decoder.format,
    width: stored.width,
    height: stored.height,
  );
}

/// Composites over white and converts to 8-bit RGB.
img.Image _flatten(img.Image image) {
  final rgb = image.hasAlpha
      ? img.compositeImage(
          img.Image(width: image.width, height: image.height)
            ..clear(img.ColorRgb8(255, 255, 255)),
          image,
        )
      : image;
  final out = rgb.convert(format: img.Format.uint8, numChannels: 3);
  out.exif.clear();
  return out;
}

/// Shrinks so the long edge is at most [longEdge]; never enlarges.
img.Image _shrink(img.Image image, int longEdge) {
  final current = image.width >= image.height ? image.width : image.height;
  if (current <= longEdge) return image;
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

/// The app's [ImageStore]. Override in tests with a temp-dir store:
///
/// ```dart
/// imageStoreProvider.overrideWith((ref) async => ImageStore(tempDir))
/// ```
final FutureProvider<ImageStore> imageStoreProvider =
    FutureProvider<ImageStore>(
      (ref) async => ImageStore(await ImageStore.defaultBaseDir()),
    );
