import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:rxstash/data/import_registry.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/imported_file.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/receipt_validation.dart';
import 'package:rxstash/features/capture/new_receipt_draft.dart';

import 'inbox_item.dart';
import 'incoming_share_source.dart';

/// Why [InboxController.createReceipt] failed, worded for the user.
class InboxImportException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => 'InboxImportException: $message';
}

/// App-owned folder that shared files are copied into, since the paths
/// other apps share can be temporary.
final FutureProvider<Directory> inboxDirProvider = FutureProvider<Directory>(
  (ref) async =>
      Directory(p.join((await getApplicationSupportDirectory()).path, 'inbox')),
);

/// Files waiting in the Inbox, in the order they arrived (#57, #58).
///
/// Pending items live in memory: on start the watched folder and the
/// app-owned inbox folder are scanned again, and the [ImportRegistry]
/// filters out anything already imported or dismissed.
class InboxController extends Notifier<List<InboxItem>> {
  /// Hashes being checked right now, so two events for the same content
  /// don't both add it.
  final Set<String> _inFlight = {};

  /// Items dismissed in the UI whose dismissal isn't saved yet (undo).
  final List<InboxItem> _hidden = [];

  @override
  List<InboxItem> build() => const [];

  ImportRegistry get _registry => ref.read(importRegistryProvider);

  bool _isPending(String sha) =>
      state.any((i) => i.sha256 == sha) || _hidden.any((i) => i.sha256 == sha);

  /// Hashes [file] and adds it to the Inbox unless it isn't a candidate,
  /// is already pending, or the registry knows it. Returns the new item.
  Future<InboxItem?> offer(File file, ImportSource source) async {
    if (!isInboxCandidate(file.path)) return null;
    final FileStat stat;
    final String sha;
    try {
      stat = file.statSync();
      if (stat.type != FileSystemEntityType.file || stat.size == 0) {
        return null;
      }
      sha = await sha256OfFile(file);
    } on FileSystemException {
      return null;
    }
    if (_inFlight.contains(sha) || _isPending(sha)) return null;
    _inFlight.add(sha);
    try {
      if (await _isHandled(sha)) {
        // A shared copy whose receipt was saved: the copy is no longer
        // needed. Watched-folder files are never touched.
        if (source == ImportSource.share) {
          await _deleteSharedCopies([
            InboxItem(
              path: file.path,
              source: source,
              size: stat.size,
              modified: stat.modified,
              sha256: sha,
            ),
          ]);
        }
        return null;
      }
      if (!ref.mounted || _isPending(sha)) return null;
      final item = InboxItem(
        path: file.path,
        source: source,
        size: stat.size,
        modified: stat.modified,
        sha256: sha,
      );
      state = [...state, item];
      return item;
    } finally {
      _inFlight.remove(sha);
    }
  }

  /// Offers every candidate file in [dir] (and its subfolders if
  /// [recursive]). Nothing in [dir] is moved or deleted. Returns the items
  /// added.
  Future<List<InboxItem>> scanFolder(
    Directory dir, {
    required bool recursive,
    required ImportSource source,
  }) async {
    final paths = <String>[];
    try {
      if (!dir.existsSync()) return const [];
      await for (final entity in dir.list(
        recursive: recursive,
        followLinks: false,
      )) {
        if (entity is File && isInboxCandidate(entity.path)) {
          paths.add(entity.path);
        }
      }
    } on FileSystemException {
      // Unreadable folder or subfolder: offer what was listed.
    }
    paths.sort();
    final added = <InboxItem>[];
    for (final path in paths) {
      final item = await offer(File(path), source);
      if (item != null) added.add(item);
    }
    return added;
  }

  /// Copies shared [files] into the app-owned inbox folder and offers
  /// them. Files already pending or known are skipped without copying.
  /// Returns the items added.
  Future<List<InboxItem>> importShared(List<SharedFile> files) async {
    if (files.isEmpty) return const [];
    final dir = await ref.read(inboxDirProvider.future);
    await dir.create(recursive: true);
    final added = <InboxItem>[];
    for (final shared in files) {
      final src = File(shared.path);
      try {
        if (!src.existsSync()) continue;
        final sha = await sha256OfFile(src);
        if (_isPending(sha) || await _isHandled(sha)) continue;
        final name = _sharedName(shared);
        if (name == null) continue;
        final dest = File(p.join(dir.path, '${sha.substring(0, 12)}_$name'));
        if (!dest.existsSync()) await src.copy(dest.path);
        final item = await offer(dest, ImportSource.share);
        if (item != null) added.add(item);
      } on FileSystemException {
        continue;
      }
    }
    return added;
  }

  /// Stores [items] as the pages of one new receipt, in the given order,
  /// records them in the registry and removes them from the Inbox. Returns
  /// the draft to open the new-receipt form with.
  ///
  /// Throws [InboxImportException] if a file is gone or can't be read;
  /// nothing is stored then.
  Future<NewReceiptDraft> createReceipt(List<InboxItem> items) async {
    if (items.isEmpty) {
      throw const InboxImportException('Select at least one file.');
    }
    final store = await ref.read(imageStoreProvider.future);
    final receiptId = newId();
    final attachments = <Attachment>[];
    for (final item in items) {
      try {
        final bytes = await File(item.path).readAsBytes();
        attachments.add(
          await store.addAttachment(
            receiptId: receiptId,
            bytes: bytes,
            originalName: item.name,
          ),
        );
      } on Object catch (e) {
        await store.deleteReceiptFiles(receiptId);
        if (e is FileSystemException) {
          _remove([item]);
          throw InboxImportException(
            '"${item.name}" is no longer there. It was removed from the '
            'Inbox.',
          );
        }
        if (e is UnsupportedAttachmentException) {
          throw InboxImportException(
            '"${item.name}" could not be read. HEIC photos are not '
            'supported yet; save it as JPEG and try again.',
          );
        }
        rethrow;
      }
    }

    for (final item in items) {
      await _registry.record(
        sha256: item.sha256,
        originalPath: item.path,
        source: item.source,
        receiptId: receiptId,
      );
    }
    // Shared copies are kept until the receipt is saved: if the form is
    // cancelled the file comes back to the Inbox on the next scan.
    _remove(items);
    return NewReceiptDraft(receiptId: receiptId, attachments: attachments);
  }

  /// Hides [items] from the Inbox until [commitDismiss] or [undoDismiss].
  void hide(List<InboxItem> items) {
    _hidden.addAll(items.where((i) => !_hidden.contains(i)));
    _remove(items);
  }

  /// Puts hidden [items] back, in their original order at the end.
  void undoDismiss(List<InboxItem> items) {
    final back = items.where(_hidden.remove).toList();
    if (back.isEmpty || !ref.mounted) return;
    state = [...state, ...back];
  }

  /// Records [items] as dismissed so they are never offered again. Shared
  /// copies are deleted; watched-folder files are left alone.
  Future<void> commitDismiss(List<InboxItem> items) async {
    items.forEach(_hidden.remove);
    _remove(items);
    for (final item in items) {
      await _registry.dismiss(
        item.sha256,
        originalPath: item.path,
        source: item.source,
      );
    }
    await _deleteSharedCopies(items);
  }

  /// Whether the registry says [sha] needs no more attention: dismissed,
  /// or imported into a receipt that was saved. A file whose receipt form
  /// was cancelled (no receipt with that id) is offered again.
  Future<bool> _isHandled(String sha) async {
    final record = await _registry.get(sha);
    if (record == null) return false;
    if (record.dismissed) return true;
    final receiptId = record.receiptId;
    if (receiptId == null) return true;
    final receipt = await ref
        .read(receiptRepositoryProvider)
        .getReceipt(receiptId);
    return receipt != null;
  }

  void _remove(List<InboxItem> items) {
    if (!ref.mounted) return;
    final gone = items.map((i) => i.sha256).toSet();
    state = [
      for (final item in state)
        if (!gone.contains(item.sha256)) item,
    ];
  }

  /// Deletes the app's own copies of shared files. Never touches files in
  /// the watched folder.
  static Future<void> _deleteSharedCopies(List<InboxItem> items) async {
    for (final item in items) {
      if (item.source != ImportSource.share) continue;
      try {
        final file = File(item.path);
        if (file.existsSync()) await file.delete();
      } on FileSystemException {
        // Locked or already gone; the registry keeps it from coming back.
      }
    }
  }

  /// A file name with a supported extension for [shared], using its MIME
  /// type when the name has none. Null if it is not an image or PDF.
  static String? _sharedName(SharedFile shared) {
    final base = p.basename(shared.path);
    if (isInboxCandidate(base)) return base;
    final ext = switch (shared.mimeType?.toLowerCase()) {
      'application/pdf' => '.pdf',
      'image/jpeg' || 'image/jpg' => '.jpg',
      'image/png' => '.png',
      'image/webp' => '.webp',
      'image/heic' => '.heic',
      'image/heif' => '.heif',
      _ => null,
    };
    if (ext == null) return null;
    final stem = base.startsWith('.') || base.isEmpty ? 'shared' : base;
    return '$stem$ext';
  }
}

/// The Inbox's pending files.
final NotifierProvider<InboxController, List<InboxItem>> inboxProvider =
    NotifierProvider<InboxController, List<InboxItem>>(InboxController.new);

/// Number of files waiting in the Inbox, for badges (Settings, Home).
final Provider<int> pendingInboxCountProvider = Provider<int>(
  (ref) => ref.watch(inboxProvider).length,
);
