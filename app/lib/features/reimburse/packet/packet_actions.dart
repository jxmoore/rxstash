import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';
import 'package:rxstash/features/receipts/detail/file_actions.dart';

/// What the batch screen can do with a saved packet PDF (#55): open it in
/// the system viewer, share it, save a copy, or print it.
///
/// Behind an interface so widget tests can fake it via
/// [packetActionsProvider].
abstract interface class PacketActions {
  /// Whether [share] is available on this platform.
  bool get canShare;

  /// Whether [saveCopy] is available on this platform.
  bool get canSaveCopy;

  /// Opens [path] in the default PDF app. Returns an error message to show,
  /// or null on success.
  Future<String?> open(String path);

  /// Shares [path] through the system share sheet as [fileName].
  Future<void> share(String path, {required String fileName, Rect? origin});

  /// Asks where to save a copy of [path]. Returns true if saved.
  Future<bool> saveCopy(String path, {required String fileName});

  /// Opens the system print dialog for [path].
  Future<void> print(String path, {required String name});
}

/// The real [PacketActions]: open_filex, share_plus and file_picker (via
/// [PlatformFileActions]) and the printing plugin.
class PlatformPacketActions implements PacketActions {
  const new([this._files = const PlatformFileActions()]);

  final FileActions _files;

  static const String _mime = 'application/pdf';

  @override
  bool get canShare => _files.canShare;

  @override
  bool get canSaveCopy => _files.canSaveCopy;

  @override
  Future<String?> open(String path) => _files.open(path);

  @override
  Future<void> share(
    String path, {
    required String fileName,
    Rect? origin,
  }) async {
    try {
      await _files.share(path, mime: _mime, fileName: fileName, origin: origin);
    } on Object {
      // share_plus can't share files here; let printing try.
      await Printing.sharePdf(
        bytes: await File(path).readAsBytes(),
        filename: fileName,
        bounds: origin,
      );
    }
  }

  @override
  Future<bool> saveCopy(String path, {required String fileName}) =>
      _files.saveCopy(path, mime: _mime, fileName: fileName);

  @override
  Future<void> print(String path, {required String name}) async {
    final bytes = await File(path).readAsBytes();
    await Printing.layoutPdf(onLayout: (_) async => bytes, name: name);
  }
}

/// The app's [PacketActions]. Override in tests with a fake.
final Provider<PacketActions> packetActionsProvider = Provider<PacketActions>(
  (ref) => const PlatformPacketActions(),
);
