import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:share_plus/share_plus.dart';

/// Platform file operations used by the receipt detail screen (#19): open in
/// the system viewer, share, and save a copy.
///
/// Behind an interface so widget tests can fake it via [fileActionsProvider].
abstract interface class FileActions {
  /// Whether [share] is available on this platform.
  bool get canShare;

  /// Whether [saveCopy] is available on this platform.
  bool get canSaveCopy;

  /// Opens [path] in the system's default app. Returns an error message to
  /// show, or null on success.
  Future<String?> open(String path);

  /// Shares [path] through the system share sheet, offered as [fileName].
  ///
  /// [origin] anchors the share popover where the platform needs one.
  Future<void> share(
    String path, {
    required String mime,
    required String fileName,
    Rect? origin,
  });

  /// Asks where to save a copy of [path] (suggesting [fileName]) and writes
  /// it there. Returns true if saved, false if the user cancelled.
  Future<bool> saveCopy(
    String path, {
    required String mime,
    required String fileName,
  });
}

/// The real [FileActions]: open_filex, share_plus and file_picker.
///
/// Saving uses file_picker's save dialog: the Windows "Save as" dialog, and
/// on Android the system document picker (Storage Access Framework), which
/// needs no storage permission.
class PlatformFileActions implements FileActions {
  const new();

  @override
  bool get canShare =>
      Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isMacOS ||
      Platform.isWindows;

  @override
  bool get canSaveCopy =>
      Platform.isAndroid ||
      Platform.isWindows ||
      Platform.isMacOS ||
      Platform.isLinux;

  @override
  Future<String?> open(String path) async {
    final result = await OpenFilex.open(path);
    return result.type == ResultType.done ? null : result.message;
  }

  @override
  Future<void> share(
    String path, {
    required String mime,
    required String fileName,
    Rect? origin,
  }) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(path, mimeType: mime)],
        fileNameOverrides: [fileName],
        sharePositionOrigin: origin,
      ),
    );
  }

  @override
  Future<bool> saveCopy(
    String path, {
    required String mime,
    required String fileName,
  }) async {
    final bytes = await File(path).readAsBytes();
    final saved = await FilePicker.saveFile(
      dialogTitle: 'Save a copy',
      fileName: fileName,
      bytes: bytes,
      mimeType: mime,
    );
    return saved != null;
  }
}

/// The app's [FileActions]. Override in tests with a fake.
final Provider<FileActions> fileActionsProvider = Provider<FileActions>(
  (ref) => const PlatformFileActions(),
);

/// Default file name for a saved or shared copy of [attachment], e.g.
/// `2026-11-03_Walgreens_img_1.jpg`.
String suggestedFileName(Receipt receipt, Attachment attachment) {
  final date = DateFormat('yyyy-MM-dd').format(receipt.serviceDate);
  final provider = receipt.provider
      .trim()
      .replaceAll(RegExp('[^A-Za-z0-9._-]+'), '_')
      .replaceAll(RegExp(r'^[_.]+|[_.]+$'), '');
  final name = provider.isEmpty ? 'receipt' : provider;
  return '${date}_${name}_${attachment.file}';
}
