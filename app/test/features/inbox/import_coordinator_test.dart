import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/domain/imported_file.dart';
import 'package:rxstash/features/inbox/folder_watch_source.dart';
import 'package:rxstash/features/inbox/import_coordinator.dart';
import 'package:rxstash/features/inbox/inbox_controller.dart';
import 'package:rxstash/features/inbox/incoming_share_source.dart';
import 'package:rxstash/features/settings/app_settings_store.dart';

import 'inbox_test_utils.dart';

class FakeShareSource implements IncomingShareSource {
  new({this.initial = const []});

  List<SharedFile> initial;
  final StreamController<List<SharedFile>> controller =
      StreamController<List<SharedFile>>.broadcast();
  int resets = 0;

  @override
  Future<List<SharedFile>> initialFiles() async => initial;

  @override
  Stream<List<SharedFile>> get files => controller.stream;

  @override
  Future<void> reset() async {
    resets++;
    initial = const [];
  }
}

class FakeFolderWatch implements FolderWatchSource {
  final Map<String, StreamController<String>> watches = {};
  final List<bool> recursiveFlags = [];

  @override
  Stream<String> watch(String dir, {required bool recursive}) {
    recursiveFlags.add(recursive);
    return (watches[dir] = StreamController<String>()).stream;
  }
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

void main() {
  late InboxFixture fx;
  late FakeShareSource shares;
  late FakeFolderWatch folders;
  late ProviderContainer container;
  late int opened;

  void build({WatchedFolderSettings settings = const WatchedFolderSettings()}) {
    final store = AppSettingsStore.inDirectory(fx.root);
    container = fx.container([
      incomingShareSourceProvider.overrideWithValue(shares),
      folderWatchSourceProvider.overrideWithValue(folders),
      appSettingsStoreProvider.overrideWith((ref) async {
        await store.writeWatchedFolder(settings);
        return store;
      }),
      openInboxProvider.overrideWithValue(() async => opened++),
    ]);
  }

  setUp(() {
    fx = InboxFixture();
    shares = FakeShareSource();
    folders = FakeFolderWatch();
    opened = 0;
  });

  tearDown(() async {
    container.dispose();
    await fx.dispose();
  });

  List<String> names() =>
      container.read(inboxProvider).map((i) => i.name).toList();

  test(
    'cold start: the initial share is imported and the Inbox opens',
    () async {
      final shared = writeFile(fx.root, 'IMG_9.png', pngBytes());
      shares.initial = [SharedFile(path: shared.path, mimeType: 'image/png')];
      build();

      await container.read(importCoordinatorProvider).start();

      expect(names(), hasLength(1));
      expect(names().single, endsWith('IMG_9.png'));
      expect(container.read(inboxProvider).single.source, ImportSource.share);
      expect(opened, 1);
      expect(shares.resets, 1);
    },
  );

  test('shares while running are imported and open the Inbox', () async {
    build();
    await container.read(importCoordinatorProvider).start();
    expect(opened, 0);

    final a = writeFile(fx.root, 'a.pdf', pdfBytes('a'));
    final b = writeFile(fx.root, 'b.pdf', pdfBytes('b'));
    shares.controller.add([
      SharedFile(path: a.path, mimeType: 'application/pdf'),
      SharedFile(path: b.path, mimeType: 'application/pdf'),
    ]);
    await settle();

    expect(names(), hasLength(2));
    expect(opened, 1);
  });

  test('start rescans shared copies left in the app inbox folder', () async {
    writeFile(fx.inboxDir, 'abc_left.pdf', pdfBytes('left'));
    build();
    await container.read(importCoordinatorProvider).start();
    expect(names(), ['abc_left.pdf']);
    expect(opened, 0);
  });

  test('an active watched folder is scanned and watched', () async {
    writeFile(fx.watched, 'existing.pdf', pdfBytes('e'));
    build(
      settings: WatchedFolderSettings(
        path: fx.watched.path,
        enabled: true,
        includeSubfolders: true,
      ),
    );
    container.read(importCoordinatorProvider);
    await container.read(watchedFolderSettingsProvider.future);
    await settle();

    expect(names(), ['existing.pdf']);
    expect(folders.recursiveFlags, [true]);

    final dropped = writeFile(fx.watched, 'new.pdf', pdfBytes('n'));
    folders.watches[fx.watched.path]!.add(dropped.path);
    await settle();
    expect(names(), ['existing.pdf', 'new.pdf']);
    // Watched files are never moved.
    expect(dropped.existsSync(), isTrue);
  });

  test(
    'turning the folder off stops watching; nothing when disabled',
    () async {
      build(settings: WatchedFolderSettings(path: fx.watched.path));
      container.read(importCoordinatorProvider);
      await container.read(watchedFolderSettingsProvider.future);
      await settle();
      expect(folders.watches, isEmpty);

      await container
          .read(watchedFolderSettingsProvider.notifier)
          .save(WatchedFolderSettings(path: fx.watched.path, enabled: true));
      await settle();
      final watch = folders.watches[fx.watched.path]!;
      expect(watch.hasListener, isTrue);
      expect(folders.recursiveFlags, [false]);

      await container
          .read(watchedFolderSettingsProvider.notifier)
          .save(WatchedFolderSettings(path: fx.watched.path));
      await settle();
      expect(watch.hasListener, isFalse);
    },
  );

  test('a missing watched folder is skipped', () async {
    build(
      settings: WatchedFolderSettings(
        path: p.join(fx.root.path, 'nope'),
        enabled: true,
      ),
    );
    container.read(importCoordinatorProvider);
    await container.read(watchedFolderSettingsProvider.future);
    await settle();
    expect(folders.watches, isEmpty);
    expect(Directory(p.join(fx.root.path, 'nope')).existsSync(), isFalse);
  });
}
