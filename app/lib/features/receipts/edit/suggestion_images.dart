import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/receipts/pages/pdf_preview.dart';

/// At most this many pages of a receipt are read for suggestions.
const int maxSuggestionPages = 3;

/// Resolution PDF pages are rendered at for OCR.
const double suggestionRasterDpi = 200;

/// Image files to OCR for a receipt, plus temporary files to delete after.
class SuggestionImages {
  const new(this.paths, {this.tempDir});

  static const SuggestionImages none = SuggestionImages([]);

  /// JPEG or PNG files, in page order.
  final List<String> paths;

  /// Folder of rendered PDF pages, deleted by [dispose].
  final Directory? tempDir;

  Future<void> dispose() async {
    final dir = tempDir;
    if (dir == null) return;
    try {
      if (dir.existsSync()) await dir.delete(recursive: true);
    } on Object catch (e) {
      debugPrint('SuggestionImages: could not delete ${dir.path}: $e');
    }
  }
}

/// Renders up to `maxPages` pages of a PDF as PNG bytes.
typedef PdfPageRasterizer = Future<List<Uint8List>> Function(
  Uint8List pdf,
  int maxPages,
);

/// The images OCR reads for a receipt's attachments. Override in tests.
abstract interface class SuggestionImageSource {
  /// Image paths for the first [maxSuggestionPages] pages of
  /// [attachments]: images as stored, PDF pages rendered to temporary PNGs.
  /// Never throws; unreadable attachments are skipped.
  Future<SuggestionImages> prepare(
    String receiptId,
    List<Attachment> attachments,
  );
}

/// Reads attachments from the [ImageStore].
class StoreSuggestionImageSource implements SuggestionImageSource {
  new(this._store, {PdfPageRasterizer rasterizer = rasterizePdfPages})
    : _rasterize = rasterizer;

  final Future<ImageStore> Function() _store;
  final PdfPageRasterizer _rasterize;

  @override
  Future<SuggestionImages> prepare(
    String receiptId,
    List<Attachment> attachments,
  ) async {
    final ImageStore store;
    try {
      store = await _store();
    } on Object catch (e) {
      debugPrint('SuggestionImages: no image store: $e');
      return SuggestionImages.none;
    }
    final paths = <String>[];
    Directory? temp;
    for (final a in attachments) {
      final room = maxSuggestionPages - paths.length;
      if (room <= 0) break;
      try {
        final file = store.fileFor(receiptId, a);
        if (a.mime.startsWith('image/')) {
          paths.add(file.path);
        } else if (a.mime == 'application/pdf') {
          final pages = await _rasterize(await file.readAsBytes(), room);
          if (pages.isEmpty) continue;
          temp ??= await Directory.systemTemp.createTemp('rxstash_ocr_');
          for (final (i, png) in pages.take(room).indexed) {
            final out = File(p.join(temp.path, '${paths.length}_$i.png'));
            await out.writeAsBytes(png, flush: true);
            paths.add(out.path);
          }
        }
      } on Object catch (e) {
        debugPrint('SuggestionImages: skipped ${a.file}: $e');
      }
    }
    return SuggestionImages(paths, tempDir: temp);
  }
}

/// Renders the first [maxPages] pages of [pdf] with `Printing.raster`
/// (pdfium on Windows, PdfRenderer on Android); nothing where rendering
/// isn't available.
Future<List<Uint8List>> rasterizePdfPages(Uint8List pdf, int maxPages) async {
  if (maxPages <= 0 || !(await Printing.info()).canRaster) return const [];
  final count = pdfPageCount(pdf);
  final out = <Uint8List>[];
  await for (final page in Printing.raster(
    pdf,
    pages: count == null
        ? null
        : [for (var i = 0; i < math.min(count, maxPages); i++) i],
    dpi: suggestionRasterDpi,
  )) {
    out.add(await page.toPng());
    if (out.length >= maxPages) break;
  }
  return out;
}

/// The app's [SuggestionImageSource].
final Provider<SuggestionImageSource> suggestionImageSourceProvider =
    Provider<SuggestionImageSource>(
      (ref) =>
          StoreSuggestionImageSource(() => ref.read(imageStoreProvider.future)),
    );
