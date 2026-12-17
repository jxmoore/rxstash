// Lets llama.cpp run under `flutter test` on Windows (the eval and the
// model smoke test). Not used by the app.
import 'dart:io';

import 'package:path/path.dart' as p;

/// Makes llama.cpp's CPU module findable under `flutter test` on Windows.
///
/// In the app, llamadart finds `ggml-cpu.dll` next to the executable. Under
/// `flutter test` the executable is `flutter_tester.exe` in the Flutter
/// SDK, so loading a model fails with "Backend module `cpu` not loaded".
/// llamadart also looks in `.dart_tool/lib` (from the current directory
/// up), so this copies the build hook's DLLs there. Does nothing on other
/// platforms, when `LLAMADART_NATIVE_LIB_DIR` is set, or before the hook
/// has run. Returns the folder it set up, if any.
String? prepareLlamaCppForFlutterTest() {
  if (!Platform.isWindows ||
      (Platform.environment['LLAMADART_NATIVE_LIB_DIR'] ?? '').isNotEmpty) {
    return null;
  }
  final builds = Directory(
    p.join('.dart_tool', 'hooks_runner', 'shared', 'llamadart', 'build'),
  );
  if (!builds.existsSync()) return null;
  final bins =
      [
            for (final d in builds.listSync().whereType<Directory>())
              Directory(p.join(d.path, 'llamadart_bin')),
          ]
          .where((d) => File(p.join(d.path, 'ggml-cpu.dll')).existsSync())
          .toList()
        ..sort(
          (a, b) => File(p.join(b.path, 'ggml-cpu.dll'))
              .lastModifiedSync()
              .compareTo(
                File(p.join(a.path, 'ggml-cpu.dll')).lastModifiedSync(),
              ),
        );
  if (bins.isEmpty) return null;
  final target = Directory(p.join('.dart_tool', 'lib'))
    ..createSync(recursive: true);
  for (final f in bins.first.listSync().whereType<File>()) {
    if (!f.path.toLowerCase().endsWith('.dll')) continue;
    final dest = File(p.join(target.path, p.basename(f.path)));
    try {
      if (!dest.existsSync() || dest.lengthSync() != f.lengthSync()) {
        f.copySync(dest.path);
      }
    } on FileSystemException {
      // In use by another test process; the copy there is the same.
    }
  }
  return target.absolute.path;
}
