import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/routes.dart';
import 'package:rxstash/domain/imported_file.dart';

import 'inbox_controller.dart';
import 'inbox_item.dart';

/// Files shared to the app or found in the watched folder, waiting to
/// become receipts (#57, #58). Each can become a receipt or be dismissed;
/// several selected files can become one receipt with several pages.
class InboxScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends ConsumerState<InboxScreen> {
  /// Selected items, by hash.
  final Set<String> _selected = {};
  bool _busy = false;

  bool get _selecting => _selected.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(inboxProvider);
    // Forget selections of items that left the Inbox.
    _selected.retainAll(items.map((i) => i.sha256));
    final selectedItems = [
      for (final item in items)
        if (_selected.contains(item.sha256)) item,
    ];

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): () =>
            setState(() => _selected.addAll(items.map((i) => i.sha256))),
        const SingleActivator(LogicalKeyboardKey.delete): () {
          if (selectedItems.isNotEmpty) _dismiss(selectedItems);
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_selecting) setState(_selected.clear);
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: _selecting
              ? AppBar(
                  leading: IconButton(
                    tooltip: 'Clear selection',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(_selected.clear),
                  ),
                  title: Text('${_selected.length} selected'),
                  actions: [
                    IconButton(
                      tooltip: 'Select all',
                      icon: const Icon(Icons.select_all),
                      onPressed: () => setState(
                        () => _selected.addAll(items.map((i) => i.sha256)),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Dismiss selected',
                      icon: const Icon(Icons.delete_sweep_outlined),
                      onPressed: _busy ? null : () => _dismiss(selectedItems),
                    ),
                  ],
                )
              : AppBar(title: const Text('Inbox')),
          body: Column(
            children: [
              if (_busy) const LinearProgressIndicator(),
              Expanded(
                child: items.isEmpty
                    ? const _EmptyInbox()
                    : ListView.builder(
                        itemCount: items.length,
                        itemBuilder: (context, index) {
                          final item = items[index];
                          return _InboxTile(
                            item: item,
                            selected: _selected.contains(item.sha256),
                            selecting: _selecting,
                            enabled: !_busy,
                            onToggle: () => _toggle(item),
                            onCreate: () => _create([item]),
                            onDismiss: () => _dismiss([item]),
                          );
                        },
                      ),
              ),
            ],
          ),
          bottomNavigationBar: _selecting
              ? SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: FilledButton.icon(
                      icon: const Icon(Icons.note_add_outlined),
                      label: Text(
                        selectedItems.length == 1
                            ? 'Create receipt'
                            : 'Combine ${selectedItems.length} files into '
                                  'one receipt',
                      ),
                      onPressed: _busy ? null : () => _create(selectedItems),
                    ),
                  ),
                )
              : null,
        ),
      ),
    );
  }

  void _toggle(InboxItem item) => setState(() {
    if (!_selected.remove(item.sha256)) _selected.add(item.sha256);
  });

  Future<void> _create(List<InboxItem> items) async {
    if (_busy || items.isEmpty) return;
    setState(() => _busy = true);
    try {
      final draft = await ref.read(inboxProvider.notifier).createReceipt(items);
      if (!mounted) return;
      context.go(Routes.newReceipt, extra: draft);
    } on InboxImportException catch (e) {
      _showMessage(e.message);
    } on Object catch (e) {
      debugPrint('Inbox import failed: $e');
      _showMessage('Could not create the receipt. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _dismiss(List<InboxItem> items) {
    if (_busy || items.isEmpty) return;
    final inbox = ref.read(inboxProvider.notifier)..hide(items);
    setState(() => _selected.removeAll(items.map((i) => i.sha256)));
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    final reason = messenger
        .showSnackBar(
          SnackBar(
            content: Text(
              items.length == 1
                  ? 'Dismissed "${items.single.name}"'
                  : 'Dismissed ${items.length} files',
            ),
            action: SnackBarAction(label: 'Undo', onPressed: () {}),
            // Time out so the dismissal is saved; a SnackBar with an action
            // would otherwise stay until closed.
            persist: false,
          ),
        )
        .closed;
    unawaited(
      reason.then((r) async {
        if (r == SnackBarClosedReason.action) {
          inbox.undoDismiss(items);
        } else {
          await inbox.commitDismiss(items);
        }
      }),
    );
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

class _InboxTile extends StatelessWidget {
  const new({
    required this.item,
    required this.selected,
    required this.selecting,
    required this.enabled,
    required this.onToggle,
    required this.onCreate,
    required this.onDismiss,
  });

  final InboxItem item;
  final bool selected;
  final bool selecting;
  final bool enabled;
  final VoidCallback onToggle;
  final VoidCallback onCreate;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final source = switch (item.source) {
      ImportSource.share => 'Shared',
      ImportSource.watched => 'Watched folder',
      ImportSource.manual => 'Added',
    };
    final modified = DateFormat.yMMMd().add_jm().format(item.modified);
    return ListTile(
      key: ValueKey(item.sha256),
      enabled: enabled,
      selected: selected,
      leading: selecting
          ? Checkbox(value: selected, onChanged: (_) => onToggle())
          : _Thumbnail(item: item),
      title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '$source · ${formatFileSize(item.size)} · $modified',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      // Tap selects (to combine several files into one receipt).
      onTap: onToggle,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Create receipt',
            icon: const Icon(Icons.note_add_outlined),
            onPressed: enabled ? onCreate : null,
          ),
          IconButton(
            tooltip: 'Dismiss',
            icon: const Icon(Icons.close),
            onPressed: enabled ? onDismiss : null,
          ),
        ],
      ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const new({required this.item});

  final InboxItem item;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fallback = Icon(
      item.isPdf ? Icons.picture_as_pdf_outlined : Icons.image_outlined,
      color: colors.onSurfaceVariant,
    );
    final thumb = item.thumbnail;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 48,
        height: 48,
        color: colors.surfaceContainerHighest,
        alignment: Alignment.center,
        child: thumb == null
            ? fallback
            : Image.file(
                thumb,
                width: 48,
                height: 48,
                fit: BoxFit.cover,
                cacheWidth: 96,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}

class _EmptyInbox extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDesktop = defaultTargetPlatform == TargetPlatform.windows;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.inbox_outlined,
              size: 48,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text('Nothing waiting', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              isDesktop
                  ? 'Turn on a watched folder to pick up new scans. Files '
                        'you already imported or dismissed are not shown '
                        'again.'
                  : 'Share a receipt photo or PDF to RxStash from any app. '
                        'Files you already imported or dismissed are not '
                        'shown again.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (isDesktop) ...[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                icon: const Icon(Icons.folder_open_outlined),
                label: const Text('Watched folder'),
                onPressed: () => context.go(Routes.settingsImport),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
