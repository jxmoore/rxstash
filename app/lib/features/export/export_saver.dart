import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:rxstash/features/export/export_job.dart';
import 'package:share_plus/share_plus.dart';

/// Where exports are written and how they leave the app. Behind a provider
/// so widget tests can fake it.
abstract interface class ExportSaver {
  /// Folder for the export file; old exports in it are removed first.
  Future<Directory> prepareWorkDir();

  /// True where sharing is the natural way out (Android): the share sheet
  /// opens when the export finishes. Otherwise the save dialog does.
  bool get shareFirst;

  bool get canShare;
  bool get canSave;

  /// Opens the system share sheet for [result].
  Future<void> share(ExportResult result, {Rect? origin});

  /// Asks where to save [result] and copies it there. Returns false if the
  /// user cancelled.
  Future<bool> save(ExportResult result);
}

/// The real [ExportSaver]: temp folder, share_plus and file_picker.
///
/// On Windows the save dialog is the main path; on Android the share sheet,
/// with "Save to device" going through the system document picker.
class PlatformExportSaver implements ExportSaver {
  const new();

  @override
  Future<Directory> prepareWorkDir() async {
    final dir = Directory(
      p.join((await getTemporaryDirectory()).path, 'rxstash_export'),
    );
    if (dir.existsSync()) {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        // An old export may still be open elsewhere; overwrite instead.
      }
    }
    await dir.create(recursive: true);
    return dir;
  }

  @override
  bool get shareFirst => Platform.isAndroid || Platform.isIOS;

  @override
  bool get canShare =>
      Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isMacOS ||
      Platform.isWindows;

  @override
  bool get canSave =>
      Platform.isAndroid ||
      Platform.isWindows ||
      Platform.isMacOS ||
      Platform.isLinux;

  @override
  Future<void> share(ExportResult result, {Rect? origin}) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(result.path, mimeType: result.mime)],
        fileNameOverrides: [result.fileName],
        sharePositionOrigin: origin,
      ),
    );
  }

  @override
  Future<bool> save(ExportResult result) async {
    final file = File(result.path);
    final Uri? saved;
    if (FilePicker.supportsSaveFileFromStream) {
      saved = await FilePicker.saveFileFromStream(
        fileName: result.fileName,
        mimeType: result.mime,
        dialogTitle: 'Save export',
        data: file.openRead().map(Uint8List.fromList),
      );
    } else {
      saved = await FilePicker.saveFile(
        fileName: result.fileName,
        mimeType: result.mime,
        dialogTitle: 'Save export',
        bytes: await file.readAsBytes(),
      );
    }
    return saved != null;
  }
}

/// The app's [ExportSaver]. Override in tests with a fake.
final Provider<ExportSaver> exportSaverProvider = Provider<ExportSaver>(
  (ref) => const PlatformExportSaver(),
);
