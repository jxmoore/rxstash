import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/domain/imported_file.dart';

/// A file waiting in the Inbox to become a receipt (#57, #58).
@immutable
class InboxItem {
  const new({
    required this.path,
    required this.source,
    required this.size,
    required this.modified,
    required this.sha256,
  });

  /// Where the file is now: the watched folder for [ImportSource.watched],
  /// the app-owned inbox folder for [ImportSource.share].
  final String path;

  final ImportSource source;

  /// Size in bytes.
  final int size;

  /// Last-modified time of the file.
  final DateTime modified;

  /// SHA-256 of the contents, lowercase hex.
  final String sha256;

  String get name => p.basename(path);

  /// Whether the file looks like a PDF (by extension).
  bool get isPdf => p.extension(path).toLowerCase() == '.pdf';

  /// File to show as a thumbnail, or null for PDFs. HEIC and other
  /// undecodable images fall back to an icon when shown.
  File? get thumbnail => isPdf ? null : File(path);

  @override
  bool operator ==(Object other) =>
      other is InboxItem && other.sha256 == sha256 && other.path == path;

  @override
  int get hashCode => Object.hash(sha256, path);

  @override
  String toString() => 'InboxItem($name, $source, $sha256)';
}

/// Extensions the Inbox picks up. Content is checked again when a receipt
/// is created, since HEIC often cannot be decoded.
const Set<String> inboxExtensions = {
  '.jpg',
  '.jpeg',
  '.png',
  '.webp',
  '.heic',
  '.heif',
  '.pdf',
};

/// Whether [path] names a file the Inbox should offer: a supported
/// extension, and not a hidden, temporary or Office lock file.
bool isInboxCandidate(String path) {
  final name = p.basename(path);
  if (name.startsWith('.') || name.startsWith(r'~$')) return false;
  return inboxExtensions.contains(p.extension(name).toLowerCase());
}

/// SHA-256 of [file]'s contents as lowercase hex, streamed so large PDFs
/// are not read into memory at once.
Future<String> sha256OfFile(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

/// Human-readable file size, e.g. "512 B", "1.4 MB".
String formatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value < 10 ? 1 : 0)} ${units[unit]}';
}
