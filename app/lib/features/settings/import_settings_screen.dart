import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app_settings_store.dart';

/// Opens a folder picker; returns the chosen path or null if cancelled.
typedef FolderPicker = Future<String?> Function();

Future<String?> _pickFolder() async {
  final uri = await FilePicker.pickDirectory(
    dialogTitle: 'Choose a folder to watch for receipts',
  );
  return uri?.toFilePath(
    windows: defaultTargetPlatform == TargetPlatform.windows,
  );
}

/// The folder picker used by [ImportSettingsScreen]. Override in tests.
final Provider<FolderPicker> folderPickerProvider = Provider<FolderPicker>(
  (ref) => _pickFolder,
);

/// Choose a folder to watch for new receipt files (Windows, #58).
class ImportSettingsScreen extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(watchedFolderSettingsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Watched folder')),
      body: switch (settings) {
        AsyncData(:final value) => _Form(settings: value),
        AsyncError() => const Center(
          child: Text('Could not load the import settings.'),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _Form extends ConsumerWidget {
  const new({required this.settings});

  final WatchedFolderSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final path = settings.path;
    final missing = path != null && !Directory(path).existsSync();
    final notifier = ref.read(watchedFolderSettingsProvider.notifier);

    Future<void> choose() async {
      final picked = await ref.read(folderPickerProvider)();
      if (picked == null || picked.isEmpty) return;
      // Choosing the first folder turns watching on.
      await notifier.change(
        (current) => current.copyWith(
          path: picked,
          enabled: current.enabled || current.path == null,
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Text(
            'New images and PDFs saved in this folder, for example by a '
            'scanner, appear in the Inbox while RxStash is running. Files '
            'are never moved or deleted.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.folder_outlined),
          title: const Text('Folder'),
          subtitle: Text(
            path ?? 'No folder chosen',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: OutlinedButton(
            onPressed: choose,
            child: Text(path == null ? 'Choose…' : 'Change…'),
          ),
        ),
        if (missing)
          ListTile(
            leading: Icon(
              Icons.warning_amber_outlined,
              color: theme.colorScheme.error,
            ),
            title: Text(
              'This folder no longer exists. Choose another one.',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        SwitchListTile(
          secondary: const Icon(Icons.visibility_outlined),
          title: const Text('Watch this folder'),
          subtitle: const Text('Pick up new files automatically'),
          value: settings.enabled && path != null,
          onChanged: path == null
              ? null
              : (on) => notifier.change((s) => s.copyWith(enabled: on)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.account_tree_outlined),
          title: const Text('Include subfolders'),
          value: settings.includeSubfolders,
          onChanged: (on) =>
              notifier.change((s) => s.copyWith(includeSubfolders: on)),
        ),
      ],
    );
  }
}
