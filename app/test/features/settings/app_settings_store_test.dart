import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/features/settings/app_settings_store.dart';

import '../../test_temp.dart';

void main() {
  late Directory dir;
  late AppSettingsStore store;

  setUp(() {
    dir = tempDir('rxstash_settings_test');
    store = AppSettingsStore.inDirectory(Directory(p.join(dir.path, 'nested')));
  });
  tearDown(() => deleteTempDir(dir));

  test('reads defaults when there is no file', () async {
    expect(await store.readWatchedFolder(), const WatchedFolderSettings());
    expect(store.file.path, endsWith('settings.json'));
  });

  test('round-trips watched-folder settings', () async {
    const settings = WatchedFolderSettings(
      path: r'C:\Scans',
      enabled: true,
      includeSubfolders: true,
    );
    await store.writeWatchedFolder(settings);

    expect(await store.readWatchedFolder(), settings);
    expect(
      await AppSettingsStore(store.file).readWatchedFolder(),
      settings,
      reason: 'a fresh store reads the same file',
    );
    expect(File('${store.file.path}.tmp').existsSync(), isFalse);
  });

  test('keeps unknown keys when writing', () async {
    store.file
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'theme': 'dark'}));

    await store.writeWatchedFolder(const WatchedFolderSettings(path: 'D:/x'));

    final json = jsonDecode(store.file.readAsStringSync()) as Map;
    expect(json['theme'], 'dark');
    expect((json['watchedFolder'] as Map)['path'], 'D:/x');
  });

  test('a corrupt file reads as defaults and is replaced on write', () async {
    store.file
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{not json');
    expect(await store.readWatchedFolder(), const WatchedFolderSettings());

    await store.writeWatchedFolder(const WatchedFolderSettings(enabled: true));
    expect((await store.readWatchedFolder()).enabled, isTrue);
  });

  test('concurrent writes all land', () async {
    await Future.wait([
      for (var i = 0; i < 5; i++)
        store.writeWatchedFolder(WatchedFolderSettings(path: 'p$i')),
    ]);
    expect((await store.readWatchedFolder()).path, 'p4');
  });

  test('isActive needs a folder and the switch on', () {
    expect(const WatchedFolderSettings(enabled: true).isActive, isFalse);
    expect(const WatchedFolderSettings(path: 'x').isActive, isFalse);
    expect(
      const WatchedFolderSettings(path: 'x', enabled: true).isActive,
      isTrue,
    );
  });

  test('watchedFolderSettingsProvider loads and saves', () async {
    final container = ProviderContainer(
      overrides: [appSettingsStoreProvider.overrideWith((ref) async => store)],
    );
    addTearDown(container.dispose);

    expect(
      await container.read(watchedFolderSettingsProvider.future),
      const WatchedFolderSettings(),
    );
    await container
        .read(watchedFolderSettingsProvider.notifier)
        .save(const WatchedFolderSettings(path: 'x', enabled: true));
    expect(
      container.read(watchedFolderSettingsProvider).value,
      const WatchedFolderSettings(path: 'x', enabled: true),
    );
    expect((await store.readWatchedFolder()).path, 'x');
  });
}
