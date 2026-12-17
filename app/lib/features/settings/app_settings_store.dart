import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:rxstash/ai/ai_settings.dart';

/// Watched-folder import settings (#58).
@immutable
class WatchedFolderSettings {
  const new({this.path, this.enabled = false, this.includeSubfolders = false});

  factory fromJson(Map<String, Object?> json) => WatchedFolderSettings(
    path: json['path'] is String && (json['path']! as String).isNotEmpty
        ? json['path']! as String
        : null,
    enabled: json['enabled'] == true,
    includeSubfolders: json['includeSubfolders'] == true,
  );

  /// Folder to watch, or null if none was chosen.
  final String? path;

  /// Whether watching is turned on.
  final bool enabled;

  /// Whether files in subfolders count too.
  final bool includeSubfolders;

  /// Whether a folder should be watched right now.
  bool get isActive => enabled && path != null;

  WatchedFolderSettings copyWith({
    String? path,
    bool? enabled,
    bool? includeSubfolders,
  }) => WatchedFolderSettings(
    path: path ?? this.path,
    enabled: enabled ?? this.enabled,
    includeSubfolders: includeSubfolders ?? this.includeSubfolders,
  );

  Map<String, Object?> toJson() => {
    'path': path,
    'enabled': enabled,
    'includeSubfolders': includeSubfolders,
  };

  @override
  bool operator ==(Object other) =>
      other is WatchedFolderSettings &&
      other.path == path &&
      other.enabled == enabled &&
      other.includeSubfolders == includeSubfolders;

  @override
  int get hashCode => Object.hash(path, enabled, includeSubfolders);
}

/// Small app settings kept in a JSON file (`settings.json` in the app
/// support folder). Unknown keys are kept when writing, and a missing or
/// corrupt file reads as defaults.
class AppSettingsStore {
  new(this.file);

  /// Store at `<dir>/settings.json`.
  factory inDirectory(Directory dir) =>
      AppSettingsStore(File(p.join(dir.path, 'settings.json')));

  final File file;

  static const _watchedFolderKey = 'watchedFolder';

  /// Serializes writes so concurrent saves don't interleave.
  Future<void> _lock = Future<void>.value();

  Future<WatchedFolderSettings> readWatchedFolder() async {
    final value = (await _readAll())[_watchedFolderKey];
    return value is Map<String, Object?>
        ? WatchedFolderSettings.fromJson(value)
        : const WatchedFolderSettings();
  }

  Future<void> writeWatchedFolder(WatchedFolderSettings settings) =>
      _update((all) => all[_watchedFolderKey] = settings.toJson());

  static const _aiKey = 'ai';

  Future<AiSettings> readAi() async {
    final value = (await _readAll())[_aiKey];
    return value is Map<String, Object?>
        ? AiSettings.fromJson(value)
        : const AiSettings();
  }

  Future<void> writeAi(AiSettings settings) =>
      _update((all) => all[_aiKey] = settings.toJson());

  Future<Map<String, Object?>> _readAll() async {
    try {
      if (!file.existsSync()) return {};
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, Object?> ? decoded : {};
    } on FormatException {
      return {};
    } on FileSystemException {
      return {};
    }
  }

  Future<void> _update(void Function(Map<String, Object?> all) change) {
    final result = _lock.then((_) async {
      final all = await _readAll();
      change(all);
      await file.parent.create(recursive: true);
      // Write a temp file and rename, so a crash never leaves half a file.
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(
        const JsonEncoder.withIndent('  ').convert(all),
        flush: true,
      );
      await temp.rename(file.path);
    });
    _lock = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

/// The app's settings store. Override in tests with a temp-dir store.
final FutureProvider<AppSettingsStore> appSettingsStoreProvider =
    FutureProvider<AppSettingsStore>(
      (ref) async =>
          AppSettingsStore.inDirectory(await getApplicationSupportDirectory()),
    );

/// Watched-folder settings, loaded from [appSettingsStoreProvider].
class WatchedFolderNotifier extends AsyncNotifier<WatchedFolderSettings> {
  @override
  Future<WatchedFolderSettings> build() async {
    final store = await ref.watch(appSettingsStoreProvider.future);
    return await store.readWatchedFolder();
  }

  Future<void> _pending = Future<void>.value();

  /// Saves [settings] and publishes them.
  Future<void> save(WatchedFolderSettings settings) => change((_) => settings);

  /// Applies [apply] to the current settings, then saves and publishes
  /// the result. Changes run one at a time, each on top of the previous
  /// one, so quick successive toggles never overwrite each other.
  Future<void> change(
    WatchedFolderSettings Function(WatchedFolderSettings current) apply,
  ) {
    final run = _pending.then((_) async {
      final store = await ref.read(appSettingsStoreProvider.future);
      final current = state.value ?? await future;
      final next = apply(current);
      state = AsyncData(next);
      await store.writeWatchedFolder(next);
    });
    _pending = run.catchError((Object _) {});
    return run;
  }
}

final AsyncNotifierProvider<WatchedFolderNotifier, WatchedFolderSettings>
watchedFolderSettingsProvider =
    AsyncNotifierProvider<WatchedFolderNotifier, WatchedFolderSettings>(
      WatchedFolderNotifier.new,
    );
