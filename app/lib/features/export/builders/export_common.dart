import 'package:rxstash/domain/receipt.dart';

/// Helpers shared by the export builders (#36, #37). Pure Dart, no Flutter,
/// so they run in a background isolate.

/// [receipts] in export order: oldest service date first, then creation
/// time, then id, so repeated exports list rows identically.
List<Receipt> sortReceiptsForExport(Iterable<Receipt> receipts) =>
    receipts.toList()..sort((a, b) {
      final byDate = a.serviceDate.compareTo(b.serviceDate);
      if (byDate != 0) return byDate;
      final byCreated = a.createdAt.compareTo(b.createdAt);
      if (byCreated != 0) return byCreated;
      return a.id.compareTo(b.id);
    });

/// [cents] as plain dollars with two decimals and no symbol or grouping,
/// e.g. `1234.05` or `-0.50`. Integer math only, so no float rounding.
String formatDollars(int cents) {
  final sign = cents < 0 ? '-' : '';
  final abs = cents.abs();
  final dollars = abs ~/ 100;
  final rest = (abs % 100).toString().padLeft(2, '0');
  return '$sign$dollars.$rest';
}

/// [date] as `yyyy-MM-dd` (its calendar fields, whatever the time zone).
String formatIsoDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// Lowercase ASCII slug of [text] for file names: runs of anything other
/// than `a-z0-9` become `-`. Falls back to [fallback] when nothing is left.
String slugify(String text, {int maxLength = 40, String fallback = 'receipt'}) {
  var slug = text
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (slug.length > maxLength) {
    slug = slug.substring(0, maxLength).replaceAll(RegExp(r'-+$'), '');
  }
  return slug.isEmpty ? fallback : slug;
}

/// Last six letters or digits of [id], lowercased: enough to tell receipts
/// with the same date and provider apart (a ULID's tail is random).
String shortId(String id) {
  final clean = id.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  if (clean.isEmpty) return 'x';
  return clean.length <= 6 ? clean : clean.substring(clean.length - 6);
}

const _reservedWindowsNames = {
  'CON', 'PRN', 'AUX', 'NUL', //
  'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
  'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9',
};

/// Makes [name] a valid Windows file name: replaces `<>:"/\|?*` and control
/// characters with `_`, drops trailing dots and spaces, prefixes reserved
/// device names (`CON`, `NUL`, `COM1`...) with `_`, and caps the length at
/// [maxLength] while keeping the extension.
String sanitizeFileName(
  String name, {
  int maxLength = 120,
  String fallback = 'file',
}) {
  var s = name
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F\x7F]'), '_')
      .trim()
      .replaceAll(RegExp(r'[. ]+$'), '');
  if (s.isEmpty) s = fallback;
  final stem = s.split('.').first.trim().toUpperCase();
  if (_reservedWindowsNames.contains(stem)) s = '_$s';
  if (s.length > maxLength) {
    final dot = s.lastIndexOf('.');
    final ext = dot > 0 && s.length - dot <= 8 ? s.substring(dot) : '';
    s = s.substring(0, maxLength - ext.length).trimRight() + ext;
  }
  return s;
}

/// File extension (no dot, lowercase) to use for [attachment]: its stored
/// name's, else one implied by its MIME type, else `bin`.
String attachmentExtension(Attachment attachment) {
  final dot = attachment.file.lastIndexOf('.');
  if (dot >= 0) {
    final ext = attachment.file.substring(dot + 1).toLowerCase();
    if (RegExp(r'^[a-z0-9]{1,5}$').hasMatch(ext)) return ext;
  }
  return switch (attachment.mime.toLowerCase()) {
    'image/jpeg' || 'image/jpg' => 'jpg',
    'image/png' => 'png',
    'image/gif' => 'gif',
    'image/webp' => 'webp',
    'image/heic' => 'heic',
    'application/pdf' => 'pdf',
    _ => 'bin',
  };
}

/// Exported file name of the [n]th (1-based) attachment of [receipt], e.g.
/// `2026-11-03_walgreens_7q0abc_1.jpg`.
String attachmentExportName(Receipt receipt, Attachment attachment, int n) =>
    sanitizeFileName(
      '${formatIsoDate(receipt.serviceDate)}_${slugify(receipt.provider)}_'
      '${shortId(receipt.id)}_$n.${attachmentExtension(attachment)}',
    );

/// Whether [attachment] is an image the PDF bundle can draw.
bool isImageAttachment(Attachment attachment) =>
    attachment.mime.toLowerCase().startsWith('image/');

/// Reports progress: [done] of [total] steps.
typedef ExportProgressCallback = void Function(int done, int total);

/// Returns true once the user has asked to cancel.
typedef CancelCheck = bool Function();

/// Thrown by a builder that stopped because the user cancelled.
class ExportCancelledException implements Exception {
  const new();

  @override
  String toString() => 'ExportCancelledException';
}

/// Lets queued events (such as a cancel message) run, then throws
/// [ExportCancelledException] if [isCancelled] says so. Builders call this
/// between steps.
Future<void> exportCheckpoint(CancelCheck? isCancelled) async {
  await Future<void>.delayed(Duration.zero);
  if (isCancelled?.call() ?? false) throw const ExportCancelledException();
}
