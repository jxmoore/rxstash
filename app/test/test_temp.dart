import 'dart:io';

/// Deletes a test's temp directory, tolerating files Windows still has open
/// (e.g. an image the widget tree just displayed). The OS cleans up later.
void deleteTempDir(Directory dir) {
  try {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  } on FileSystemException {
    // Locked on Windows; ignore.
  }
}

/// Creates a fresh temp directory with [prefix].
Directory tempDir(String prefix) => Directory.systemTemp.createTempSync(prefix);
