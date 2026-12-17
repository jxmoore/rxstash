import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../inbox/inbox_controller.dart';

/// Settings tab: a menu of sub-screens. Each entry is owned by its issue.
class SettingsScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final isDesktop = defaultTargetPlatform == TargetPlatform.windows;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          const _Header('Organize'),
          ListTile(
            leading: const Icon(Icons.sell_outlined),
            title: const Text('Tags'),
            subtitle: const Text('Rename, merge and delete tags'),
            onTap: () => context.go(Routes.settingsTags),
          ),
          ListTile(
            leading: const Icon(Icons.category_outlined),
            title: const Text('Categories'),
            subtitle: const Text('Edit the category list'),
            onTap: () => context.go(Routes.settingsCategories),
          ),
          const _Header('Data'),
          ListTile(
            leading: const Icon(Icons.ios_share_outlined),
            title: const Text('Export and backup'),
            subtitle: const Text('ZIP with CSV, or a PDF bundle'),
            onTap: () => context.push(Routes.export),
          ),
          const _InboxTile(),
          if (isDesktop)
            ListTile(
              leading: const Icon(Icons.folder_open_outlined),
              title: const Text('Watched folder'),
              subtitle: const Text('Pick up new scans automatically'),
              onTap: () => context.go(Routes.settingsImport),
            ),
          const _Header('Suggestions'),
          ListTile(
            leading: const Icon(Icons.auto_awesome_outlined),
            title: const Text('On-device suggestions'),
            subtitle: const Text('Text recognition and the local AI model'),
            onTap: () => context.go(Routes.settingsAi),
          ),
          const _Header('Coming later'),
          const ListTile(
            leading: Icon(Icons.cloud_outlined),
            title: Text('OneDrive sync'),
            subtitle: Text('M4'),
            enabled: false,
          ),
        ],
      ),
    );
  }
}

/// Inbox entry with a badge counting pending files (#57, #58).
class _InboxTile extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(pendingInboxCountProvider);
    return ListTile(
      leading: Badge(
        isLabelVisible: pending > 0,
        label: Text('$pending'),
        child: const Icon(Icons.inbox_outlined),
      ),
      title: const Text('Import inbox'),
      subtitle: Text(
        pending == 0
            ? 'Files waiting to become receipts'
            : '$pending ${pending == 1 ? 'file' : 'files'} waiting',
      ),
      onTap: () => context.push(Routes.inbox),
    );
  }
}

class _Header extends StatelessWidget {
  const new(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}
