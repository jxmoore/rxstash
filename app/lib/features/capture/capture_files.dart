import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;

import 'capture_source.dart';

/// Reads an [XFile] (from image_picker or desktop_drop) into memory.
Future<CapturedFile> capturedFromXFile(XFile file) async => CapturedFile(
  name: file.name.isNotEmpty ? file.name : p.basename(file.path),
  bytes: await file.readAsBytes(),
);

/// Opens the system file picker for images and PDFs (several at once).
Future<List<CapturedFile>> pickCaptureFiles() async {
  final picked = await FilePicker.pickFiles(
    dialogTitle: 'Choose receipt images or PDFs',
    type: FileType.custom,
    allowedExtensions: supportedExtensions,
  );
  return [
    for (final file in picked)
      CapturedFile(name: file.name, bytes: await file.readAsBytes()),
  ];
}
