import 'package:material_ui/material_ui.dart';

import 'capture_files.dart';
import 'capture_source.dart';

/// Windows import (#14): a file picker for images and PDFs, plus drag and
/// drop onto the capture screen.
class DesktopCaptureSource implements CaptureSource {
  static const _files = CaptureOption(
    action: CaptureAction.files,
    label: 'Choose files',
    icon: Icons.folder_open_outlined,
  );

  @override
  List<CaptureOption> get options => const [_files];

  @override
  bool get supportsDrop => true;

  @override
  CaptureOption get retakeOption => _files;

  @override
  Future<List<CapturedFile>> pick(CaptureAction action) => pickCaptureFiles();
}
