import 'package:freezed_annotation/freezed_annotation.dart';

part 'imported_file.freezed.dart';

/// How a file reached the app (#57, #58).
enum ImportSource {
  /// Shared into the app from another Android app.
  share,

  /// Picked up from the Windows watched folder.
  watched,

  /// Picked or dropped by hand in the capture flow.
  manual,
}

/// A file the app has seen, keyed by content hash, so the inbox doesn't
/// offer it again. Local-only: not synced.
@freezed
abstract class ImportedFile with _$ImportedFile {
  const factory({
    /// SHA-256 of the file's bytes, lowercase hex.
    required String sha256,

    /// Where the file was when it was seen.
    required String originalPath,
    required ImportSource source,
    required DateTime importedAt,

    /// The receipt made from it, if any.
    String? receiptId,

    /// The user chose not to import it.
    @Default(false) bool dismissed,
  }) = _ImportedFile;
}
