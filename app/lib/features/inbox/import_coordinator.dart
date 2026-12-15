import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxstash/app/router.dart';
import 'package:rxstash/domain/imported_file.dart';
import 'package:rxstash/features/settings/app_settings_store.dart';

import 'folder_watch_source.dart';
import 'inbox_controller.dart';
import 'incoming_share_source.dart';

/// Feeds the Inbox while the app runs: shared files (#57, cold start and
/// while running), leftovers in the app-owned inbox folder, and the
/// watched folder (#58, scanned at start and whenever its settings change).
class ImportCoordinator {
  new(this._ref);

  final Ref _ref;

  StreamSubscription<List<SharedFile>>? _shares;
  StreamSubscription<String>? _folder;
  WatchedFolderSettings? _watching;
  bool _started = false;

  InboxController get _inbox => _ref.read(inboxProvider.notifier);

  /// Starts listening for shares and rescans the app-owned inbox folder.
  /// The watched folder follows [watchedFolderSettingsProvider] on its own.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    await _guard('inbox folder', () async {
      final dir = await _ref.read(inboxDirProvider.future);
      await _inbox.scanFolder(
        dir,
        recursive: false,
        source: ImportSource.share,
      );
    });
    await _guard('shares', () async {
      final source = _ref.read(incomingShareSourceProvider);
      _shares = source.files.listen(
        (files) => unawaited(_guard('share', () => _handleShared(files))),
        onError: (Object e) => debugPrint('Share stream failed: $e'),
      );
      final initial = await source.initialFiles();
      if (initial.isNotEmpty) {
        await _handleShared(initial);
        await source.reset();
      }
    });
  }

  Future<void> _handleShared(List<SharedFile> files) async {
    if (files.isEmpty) return;
    await _inbox.importShared(files);
    await _ref.read(openInboxProvider)();
  }

  /// Watches and scans the folder in [settings], replacing any earlier
  /// watch. Does nothing if the settings did not change.
  Future<void> applyFolderSettings(WatchedFolderSettings? settings) async {
    if (settings == null || settings == _watching) return;
    _watching = settings;
    await _folder?.cancel();
    _folder = null;
    final path = settings.path;
    if (!settings.isActive || path == null) return;
    final dir = Directory(path);
    if (!dir.existsSync()) {
      debugPrint('Watched folder is missing: $path');
      return;
    }
    await _guard('watched folder', () async {
      _folder = _ref
          .read(folderWatchSourceProvider)
          .watch(path, recursive: settings.includeSubfolders)
          .listen(
            (file) => unawaited(_inbox.offer(File(file), ImportSource.watched)),
            onError: (Object e) => debugPrint('Folder watch failed: $e'),
          );
      await _inbox.scanFolder(
        dir,
        recursive: settings.includeSubfolders,
        source: ImportSource.watched,
      );
    });
  }

  Future<void> dispose() async {
    await _shares?.cancel();
    await _folder?.cancel();
  }

  static Future<void> _guard(String what, Future<void> Function() body) async {
    try {
      await body();
    } on Object catch (e) {
      debugPrint('Import ($what) failed: $e');
    }
  }
}

/// Shows the Inbox after files were shared (once the first frame is up,
/// so it also works at cold start). Override in tests.
final Provider<Future<void> Function()> openInboxProvider =
    Provider<Future<void> Function()>((ref) {
      return () async {
        await WidgetsBinding.instance.endOfFrame;
        final router = ref.read(routerProvider);
        if (router.state.uri.path != Routes.inbox) {
          unawaited(router.push(Routes.inbox));
        }
      };
    });

/// The running [ImportCoordinator]. `main` reads it and calls
/// [ImportCoordinator.start]; tests can build one with fakes.
final Provider<ImportCoordinator> importCoordinatorProvider =
    Provider<ImportCoordinator>((ref) {
      final coordinator = ImportCoordinator(ref);
      ref
        ..onDispose(() => unawaited(coordinator.dispose()))
        ..listen(
          watchedFolderSettingsProvider,
          (_, next) => unawaited(coordinator.applyFolderSettings(next.value)),
          fireImmediately: true,
        );
      return coordinator;
    });
