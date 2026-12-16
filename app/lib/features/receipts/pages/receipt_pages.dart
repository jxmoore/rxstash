import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/capture/capture_files.dart';
import 'package:rxstash/features/capture/capture_screen.dart';
import 'package:rxstash/features/capture/capture_source.dart';

/// Adds, removes and reorders the pages (attachments) of a receipt (#35).
///
/// Files go through [ImageStore] (images are compressed, PDFs kept as
/// they are); the attachment list goes through [ReceiptRepository].
class ReceiptPages {
  const new(this.repository, this.store);

  final ReceiptRepository repository;
  final ImageStore store;

  /// Reads the repository and store from [ref].
  static Future<ReceiptPages> of(WidgetRef ref) async => ReceiptPages(
    ref.read(receiptRepositoryProvider),
    await ref.read(imageStoreProvider.future),
  );

  /// Stores [files] under [receiptId] and returns their attachments. If one
  /// fails, the ones already stored are deleted and the error rethrown.
  Future<List<Attachment>> storeFiles(
    String receiptId,
    List<CapturedFile> files,
  ) async {
    final stored = <Attachment>[];
    try {
      for (final file in files) {
        stored.add(
          await store.addAttachment(
            receiptId: receiptId,
            bytes: file.bytes,
            originalName: file.name,
          ),
        );
      }
    } on Object {
      await deleteFiles(receiptId, stored);
      rethrow;
    }
    return stored;
  }

  /// Stores [files] and appends them to saved receipt [receiptId].
  Future<List<Attachment>> addToReceipt(
    String receiptId,
    List<CapturedFile> files,
  ) async {
    final stored = await storeFiles(receiptId, files);
    try {
      await repository.addAttachments(receiptId, stored);
    } on Object {
      await deleteFiles(receiptId, stored);
      rethrow;
    }
    return stored;
  }

  /// Removes [attachment] from saved receipt [receiptId], then deletes its
  /// files (only once the database change has succeeded).
  Future<void> removeFromReceipt(
    String receiptId,
    Attachment attachment,
  ) async {
    await repository.removeAttachment(receiptId, attachment.file);
    await deleteFiles(receiptId, [attachment]);
  }

  /// Deletes the files of [attachments], ignoring ones already gone.
  Future<void> deleteFiles(
    String receiptId,
    List<Attachment> attachments,
  ) async {
    for (final a in attachments) {
      try {
        await store.deleteAttachment(receiptId, a);
      } on Object catch (e) {
        debugPrint('Could not delete ${a.file}: $e');
      }
    }
  }
}

/// Lets the user pick pages with the platform's capture options: scanner,
/// camera, gallery or file on Android; a file picker on Windows. Asks
/// which one when there are several. Unsupported files are reported and
/// left out. Returns an empty list if cancelled.
Future<List<CapturedFile>> pickPages(
  BuildContext context,
  CaptureSource source,
) async {
  final options = source.options;
  final option = options.length == 1
      ? options.single
      : await showModalBottomSheet<CaptureOption>(
          context: context,
          showDragHandle: true,
          builder: (context) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final option in options)
                  ListTile(
                    leading: Icon(option.icon),
                    title: Text(option.label),
                    onTap: () => Navigator.of(context).pop(option),
                  ),
              ],
            ),
          ),
        );
  if (option == null) return const [];
  final List<CapturedFile> files;
  try {
    files = await source.pick(option.action);
  } on Exception catch (e) {
    debugPrint('Page picker failed: $e');
    if (context.mounted) {
      showPagesMessage(context, 'Could not open "${option.label}".');
    }
    return const [];
  }
  if (!context.mounted) return const [];
  return supportedPages(context, files);
}

/// Reads files dropped on a [DropTarget] and keeps the supported ones.
Future<List<CapturedFile>> droppedPages(
  BuildContext context,
  DropDoneDetails details,
) async {
  final files = <CapturedFile>[];
  for (final item in details.files) {
    try {
      files.add(await capturedFromXFile(item));
    } on Exception catch (e) {
      debugPrint('Could not read dropped file ${item.path}: $e');
      files.add(CapturedFile(name: item.name, bytes: Uint8List(0)));
    }
  }
  if (!context.mounted) return const [];
  return supportedPages(context, files);
}

/// The supported files of [files]; reports the others in a snack bar.
List<CapturedFile> supportedPages(
  BuildContext context,
  List<CapturedFile> files,
) {
  final supported = <CapturedFile>[];
  final unsupported = <String>[];
  for (final f in files) {
    if (isSupportedCapture(f)) {
      supported.add(f);
    } else {
      unsupported.add(f.name);
    }
  }
  if (unsupported.isNotEmpty) {
    showPagesMessage(context, unsupportedMessage(unsupported));
  }
  return supported;
}

/// Shows [message] in a snack bar, replacing the current one.
void showPagesMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Asks before removing page [number]. Returns true to remove.
Future<bool> confirmRemovePage(
  BuildContext context, {
  required int number,
  required bool saved,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Remove page $number?'),
      content: Text(
        saved
            ? 'The file will be deleted from this receipt.'
            : 'The file will be deleted.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
