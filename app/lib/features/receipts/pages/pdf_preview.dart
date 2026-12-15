import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:printing/printing.dart';

/// What we can show about a PDF attachment without opening it (#35).
@immutable
class PdfPreview {
  const new({this.pageCount, this.thumbnailPng});

  /// Number of pages, or null if it couldn't be worked out cheaply.
  final int? pageCount;

  /// PNG of the first page, or null if it couldn't be rendered.
  final Uint8List? thumbnailPng;
}

/// PDFs larger than this aren't scanned for a page count.
const int maxPageCountScanBytes = 4 * 1024 * 1024;

/// Counts the page objects of a PDF (`/Type /Page`, not `/Pages`).
///
/// Cheap and approximate: PDFs that keep their objects in compressed
/// object streams hide them, so this returns null when it finds none.
int? pdfPageCount(Uint8List bytes) {
  if (bytes.length > maxPageCountScanBytes) return null;
  final text = latin1.decode(bytes, allowInvalid: true);
  final count = RegExp(r'/Type\s*/Page(?![A-Za-z])').allMatches(text).length;
  return count == 0 ? null : count;
}

/// Reads a PDF file and renders its first page. Behind an interface so
/// widget tests can avoid the `printing` plugin.
abstract interface class PdfPreviewLoader {
  Future<PdfPreview> load(String path);
}

/// Resolution of rendered first-page thumbnails.
const double pdfThumbnailDpi = 48;

/// The real loader: page count from the bytes, first page rendered with
/// `Printing.raster` (pdfium on Windows, PdfRenderer on Android). Falls
/// back to no thumbnail if rendering isn't available.
class PrintingPdfPreviewLoader implements PdfPreviewLoader {
  const new();

  static final Future<PrintingInfo> _info = Printing.info();

  @override
  Future<PdfPreview> load(String path) async {
    final Uint8List bytes;
    try {
      bytes = await File(path).readAsBytes();
    } on FileSystemException {
      return const PdfPreview();
    }
    final pageCount = pdfPageCount(bytes);
    Uint8List? png;
    try {
      // raster() doesn't report a missing plugin, so ask first.
      if (!(await _info).canRaster) {
        return PdfPreview(pageCount: pageCount);
      }
      await for (final page in Printing.raster(
        bytes,
        pages: const [0],
        dpi: pdfThumbnailDpi,
      )) {
        png = await page.toPng();
        break;
      }
    } on Object catch (e) {
      debugPrint('PDF thumbnail unavailable: $e');
    }
    return PdfPreview(pageCount: pageCount, thumbnailPng: png);
  }
}

/// The app's [PdfPreviewLoader]. Override in tests.
final Provider<PdfPreviewLoader> pdfPreviewLoaderProvider =
    Provider<PdfPreviewLoader>((ref) => const PrintingPdfPreviewLoader());

/// Preview of the PDF at a path, kept while something shows it.
final FutureProviderFamily<PdfPreview, String> pdfPreviewProvider =
    FutureProvider.autoDispose.family<PdfPreview, String>(
      (ref, path) => ref.watch(pdfPreviewLoaderProvider).load(path),
      retry: (_, _) => null,
    );
