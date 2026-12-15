import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/data/local/image_store.dart' as store;

import 'android_capture_source.dart';
import 'desktop_capture_source.dart';

/// A file the user captured, picked or dropped, held in memory until the
/// receipt is stored.
@immutable
class CapturedFile {
  const new({required this.name, required this.bytes});

  /// File name as the user knows it, for messages and the stored original.
  final String name;

  final Uint8List bytes;

  /// Whether the bytes are a PDF (checked by content, not by name).
  bool get isPdf => store.isPdf(bytes);
}

/// The ways a [CaptureSource] can get files.
enum CaptureAction {
  /// Document scanner with edge detection and auto-crop (Android).
  scan,

  /// A single camera photo.
  camera,

  /// One or more images from the photo gallery.
  gallery,

  /// One or more images or PDFs from the file system.
  files,
}

/// A button the capture screen shows for a [CaptureAction].
@immutable
class CaptureOption {
  const new({required this.action, required this.label, required this.icon});

  final CaptureAction action;
  final String label;
  final IconData icon;
}

/// Platform-specific pickers behind one interface, so the capture flow can
/// be tested with a fake.
abstract interface class CaptureSource {
  /// Buttons to show, primary first.
  List<CaptureOption> get options;

  /// Whether files can be dragged and dropped onto the screen (desktop).
  bool get supportsDrop;

  /// Option to reopen when the user taps Retake on a dropped file.
  CaptureOption get retakeOption;

  /// Opens the picker for [action]. Returns an empty list if the user
  /// cancels.
  Future<List<CapturedFile>> pick(CaptureAction action);
}

/// Extensions offered by file pickers. Content is still checked with
/// [isSupportedCapture], since drops and renamed files can be anything.
const List<String> supportedExtensions = [
  'jpg',
  'jpeg',
  'png',
  'webp',
  'bmp',
  'gif',
  'tif',
  'tiff',
  'pdf',
];

/// Whether [file] is a PDF or an image that `ImageStore` can decode. HEIC
/// and non-image files are not.
bool isSupportedCapture(CapturedFile file) =>
    file.isPdf || img.findDecoderForData(file.bytes) != null;

/// The [CaptureSource] for the current platform. Override in tests.
final Provider<CaptureSource> captureSourceProvider = Provider<CaptureSource>(
  (ref) => switch (defaultTargetPlatform) {
    TargetPlatform.windows ||
    TargetPlatform.linux ||
    TargetPlatform.macOS => DesktopCaptureSource(),
    _ => AndroidCaptureSource(),
  },
);
