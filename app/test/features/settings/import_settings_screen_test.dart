import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:rxstash/features/settings/app_settings_store.dart';
import 'package:rxstash/features/settings/import_settings_screen.dart';

import '../../test_temp.dart';

class Harness {
  new(this.store, this.folder, this.picks);

  final AppSettingsStore store;
  final Directory folder;
  int picks;
}

Future<Harness> pumpSettings(
  WidgetTester tester, {
  WatchedFolderSettings? initial,
  String? pickResult,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(900, 800);
  addTearDown(tester.view.reset);

  final root = (await tester.runAsync(
    () async => tempDir('rxstash_import_settings'),
  ))!;
  addTearDown(() => deleteTempDir(root));
  final folder = Directory(p.join(root.path, 'Scans'))..createSync();
  final store = AppSettingsStore.inDirectory(root);
  if (initial != null) {
    await tester.runAsync(() => store.writeWatchedFolder(initial));
  }
  final harness = Harness(store, folder, 0);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appSettingsStoreProvider.overrideWith((ref) async => store),
        folderPickerProvider.overrideWithValue(() async {
          harness.picks++;
          return pickResult ?? folder.path;
        }),
      ],
      child: const MaterialApp(home: ImportSettingsScreen()),
    ),
  );
  await settle(tester);
  return harness;
}

/// Pumps until the saved watched-folder settings satisfy [done] (up to
/// about 5 seconds), and returns the last value read.
Future<WatchedFolderSettings?> waitForSaved(
  WidgetTester tester,
  AppSettingsStore store,
  bool Function(WatchedFolderSettings) done,
) async {
  WatchedFolderSettings? value;
  for (var i = 0; i < 100; i++) {
    value = await tester.runAsync(store.readWatchedFolder);
    if (value != null && done(value)) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
  return value;
}

/// Lets real file IO finish, then rebuilds.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

SwitchListTile switchTile(WidgetTester tester, String title) =>
    tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, title));

void main() {
  testWidgets('starts with no folder; watching is off and disabled', (
    tester,
  ) async {
    await pumpSettings(tester);

    expect(find.text('No folder chosen'), findsOneWidget);
    expect(find.text('Choose…'), findsOneWidget);
    expect(switchTile(tester, 'Watch this folder').value, isFalse);
    expect(switchTile(tester, 'Watch this folder').onChanged, isNull);
    expect(find.textContaining('never moved or deleted'), findsOneWidget);
  });

  testWidgets('choosing a folder saves it and turns watching on', (
    tester,
  ) async {
    final h = await pumpSettings(tester);

    await tester.tap(find.text('Choose…'));
    await settle(tester);

    expect(h.picks, 1);
    expect(find.text(h.folder.path), findsOneWidget);
    expect(find.text('Change…'), findsOneWidget);
    expect(switchTile(tester, 'Watch this folder').value, isTrue);
    final saved = await tester.runAsync(h.store.readWatchedFolder);
    expect(saved!.path, h.folder.path);
    expect(saved.enabled, isTrue);
  });

  testWidgets('switches are saved', (tester) async {
    final h = await pumpSettings(
      tester,
      initial: const WatchedFolderSettings(path: 'unused', enabled: true),
    );
    // Point it at the real folder first.
    await tester.tap(find.text('Change…'));
    await settle(tester);

    await tester.tap(find.text('Include subfolders'));
    await settle(tester);
    await tester.tap(find.text('Watch this folder'));
    await settle(tester);

    // The saves are real file writes started in the test's fake-async zone:
    // they only advance while the test pumps. Slow disks (CI) can need more
    // rounds than settle() gives, so keep pumping until the file catches up.
    final saved = await waitForSaved(
      tester,
      h.store,
      (s) => s.includeSubfolders && !s.enabled,
    );
    expect(saved!.includeSubfolders, isTrue);
    expect(saved.enabled, isFalse);
    expect(switchTile(tester, 'Include subfolders').value, isTrue);
    expect(switchTile(tester, 'Watch this folder').value, isFalse);
  });

  testWidgets('warns when the saved folder is gone', (tester) async {
    await pumpSettings(
      tester,
      initial: const WatchedFolderSettings(
        path: r'Z:\definitely\missing',
        enabled: true,
      ),
    );
    expect(find.textContaining('no longer exists'), findsOneWidget);
  });

  testWidgets('cancelling the picker changes nothing', (tester) async {
    final h = await pumpSettings(tester, pickResult: '');
    await tester.tap(find.text('Choose…'));
    await settle(tester);
    expect(h.picks, 1);
    expect(find.text('No folder chosen'), findsOneWidget);
  });
}
