import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/routes.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/data/receipt_repository.dart';
import 'package:rxstash/features/receipts/edit/tag_normalization.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';
import 'package:rxstash/features/settings/confirm_dialog.dart';

/// Every tag in use with its receipt count, live.
final StreamProvider<List<TagUsage>> tagUsageProvider =
    StreamProvider<List<TagUsage>>(
      (ref) => ref.watch(receiptRepositoryProvider).watchTagUsage(),
    );

/// Rename, merge and delete tags (#31).
///
/// Tap a tag to see its receipts. Long-press (or "Select", or Ctrl+A) to
/// select several and merge them. Each row's menu, also on right-click,
/// renames or deletes it.
class TagsScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<TagsScreen> createState() => _TagsScreenState();
}

class _TagsScreenState extends ConsumerState<TagsScreen> {
  final TextEditingController _search = TextEditingController();
  String _query = '';
  bool _selecting = false;
  final Set<String> _selected = {};

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  ReceiptRepository get _repo => ref.read(receiptRepositoryProvider);

  List<TagUsage> get _all => ref.read(tagUsageProvider).value ?? const [];

  List<TagUsage> _visible(List<TagUsage> all) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return all;
    return [
      for (final t in all)
        if (t.tag.toLowerCase().contains(q)) t,
    ];
  }

  void _toggle(String tag) => setState(() {
    if (!_selected.remove(tag)) _selected.add(tag);
    _selecting = true;
  });

  void _selectAll() => setState(() {
    _selecting = true;
    _selected.addAll([for (final t in _visible(_all)) t.tag]);
  });

  void _endSelection() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  void _open(String tag) {
    ref.read(receiptFilterProvider.notifier).showOnly(tags: {tag});
    context.go(Routes.receipts);
  }

  Future<void> _rename(TagUsage usage) async {
    final raw = await showDialog<String>(
      context: context,
      builder: (context) => _RenameTagDialog(tag: usage.tag),
    );
    if (raw == null || !mounted) return;
    final to = normalizeTag(raw);
    if (to == null || to == usage.tag) return;

    final existing = _all.where((t) => t.tag == to).firstOrNull;
    if (existing != null) {
      final ok = await confirmAction(
        context,
        title: 'Merge into “$to”?',
        message:
            '“$to” already exists (${receiptCount(existing.count)}). '
            'Renaming “${usage.tag}” merges the two: '
            '${receiptCount(usage.count)} will be tagged “$to” instead.',
        action: 'Merge',
      );
      if (!ok || !mounted) return;
    }
    await _run(() async {
      final n = await _repo.renameTag(usage.tag, to);
      return existing != null
          ? 'Merged “${usage.tag}” into “$to” on ${receiptCount(n)}'
          : 'Renamed “${usage.tag}” to “$to” on ${receiptCount(n)}';
    });
  }

  Future<void> _delete(TagUsage usage) async {
    final ok = await confirmAction(
      context,
      title: 'Delete “${usage.tag}”?',
      message:
          'The tag will be removed from ${receiptCount(usage.count)}. '
          'The receipts themselves are kept.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _run(() async {
      final n = await _repo.deleteTag(usage.tag);
      return 'Deleted “${usage.tag}” from ${receiptCount(n)}';
    });
  }

  Future<void> _merge() async {
    final tags = [
      for (final t in _all)
        if (_selected.contains(t.tag)) t,
    ];
    if (tags.length < 2) return;
    final target = await showDialog<String>(
      context: context,
      builder: (context) => _MergeTagsDialog(tags: tags),
    );
    if (target == null || !mounted) return;
    await _run(() async {
      final n = await _repo.mergeTags([for (final t in tags) t.tag], target);
      return 'Merged ${tags.length} tags into “$target” on ${receiptCount(n)}';
    });
    if (mounted) _endSelection();
  }

  /// Runs [action] and shows the message it returns, or the error.
  Future<void> _run(Future<String> Function() action) async {
    try {
      final message = await action();
      if (mounted) showMessage(context, message);
    } on Object catch (error) {
      if (mounted) showMessage(context, 'Couldn’t update tags: $error');
    }
  }

  Future<void> _showMenuAt(TagUsage usage, Offset position) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final choice = await showMenu<_TagAction>(
      context: context,
      position: RelativeRect.fromRect(
        position & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: _menuItems(),
    );
    if (choice != null) await _act(choice, usage);
  }

  Future<void> _act(_TagAction action, TagUsage usage) => switch (action) {
    _TagAction.rename => _rename(usage),
    _TagAction.select => Future.sync(() => _toggle(usage.tag)),
    _TagAction.delete => _delete(usage),
  };

  static List<PopupMenuEntry<_TagAction>> _menuItems() => const [
    PopupMenuItem(
      value: _TagAction.rename,
      child: ListTile(
        leading: Icon(Icons.edit_outlined),
        title: Text('Rename'),
      ),
    ),
    PopupMenuItem(
      value: _TagAction.select,
      child: ListTile(
        leading: Icon(Icons.checklist),
        title: Text('Select to merge'),
      ),
    ),
    PopupMenuItem(
      value: _TagAction.delete,
      child: ListTile(
        leading: Icon(Icons.delete_outline),
        title: Text('Delete'),
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final usage = ref.watch(tagUsageProvider);
    final all = usage.value ?? const <TagUsage>[];
    final visible = _visible(all);
    // Drop selections of tags that went away (merged, deleted elsewhere).
    if (usage.hasValue) {
      _selected.retainWhere((tag) => all.any((t) => t.tag == tag));
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyA, control: true):
            _selectAll,
        const SingleActivator(LogicalKeyboardKey.escape): _endSelection,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: _selecting ? _selectionBar() : _normalBar(all),
          body: switch (usage) {
            AsyncError(:final error) => Center(
              child: Text('Couldn’t load tags: $error'),
            ),
            AsyncData() || AsyncLoading(hasValue: true) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (all.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: SearchBar(
                      key: const ValueKey('tag-search'),
                      controller: _search,
                      hintText: 'Search tags',
                      elevation: const WidgetStatePropertyAll(0),
                      padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 16),
                      ),
                      leading: const Icon(Icons.search),
                      trailing: [
                        if (_query.isNotEmpty)
                          IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() {
                              _search.clear();
                              _query = '';
                            }),
                          ),
                      ],
                      onChanged: (text) => setState(() => _query = text),
                    ),
                  ),
                Expanded(
                  child: all.isEmpty
                      ? const _EmptyHint(
                          icon: Icons.sell_outlined,
                          title: 'No tags yet',
                          hint:
                              'Add tags such as “kids” or “dental plan” '
                              'when you edit a receipt.',
                        )
                      : visible.isEmpty
                      ? const _EmptyHint(
                          icon: Icons.search_off,
                          title: 'No matching tags',
                          hint: 'Try a different search.',
                        )
                      : ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (context, i) => _tile(visible[i]),
                        ),
                ),
              ],
            ),
            _ => const Center(child: CircularProgressIndicator()),
          },
        ),
      ),
    );
  }

  PreferredSizeWidget _normalBar(List<TagUsage> all) => AppBar(
    title: const Text('Tags'),
    actions: [
      if (all.length >= 2)
        IconButton(
          tooltip: 'Select tags to merge',
          icon: const Icon(Icons.checklist),
          onPressed: () => setState(() => _selecting = true),
        ),
      const SizedBox(width: 4),
    ],
  );

  PreferredSizeWidget _selectionBar() => AppBar(
    leading: IconButton(
      tooltip: 'Cancel selection',
      icon: const Icon(Icons.close),
      onPressed: _endSelection,
    ),
    title: Text('${_selected.length} selected'),
    actions: [
      IconButton(
        tooltip: 'Select all',
        icon: const Icon(Icons.select_all),
        onPressed: _selectAll,
      ),
      IconButton(
        key: const ValueKey('tags-merge'),
        tooltip: _selected.length < 2 ? 'Select two or more to merge' : 'Merge',
        icon: const Icon(Icons.merge),
        onPressed: _selected.length < 2 ? null : _merge,
      ),
      const SizedBox(width: 4),
    ],
  );

  Widget _tile(TagUsage usage) {
    final selected = _selected.contains(usage.tag);
    return GestureDetector(
      key: ValueKey('tag-${usage.tag}'),
      onSecondaryTapUp: _selecting
          ? null
          : (details) => _showMenuAt(usage, details.globalPosition),
      child: ListTile(
        selected: selected,
        leading: _selecting
            ? Checkbox(value: selected, onChanged: (_) => _toggle(usage.tag))
            : const Icon(Icons.sell_outlined),
        title: Text(usage.tag),
        subtitle: Text(receiptCount(usage.count)),
        onTap: _selecting ? () => _toggle(usage.tag) : () => _open(usage.tag),
        onLongPress: () => _toggle(usage.tag),
        trailing: _selecting
            ? null
            : PopupMenuButton<_TagAction>(
                key: ValueKey('tag-menu-${usage.tag}'),
                tooltip: 'Tag actions',
                itemBuilder: (_) => _menuItems(),
                onSelected: (action) => _act(action, usage),
              ),
      ),
    );
  }
}

enum _TagAction { rename, select, delete }

class _EmptyHint extends StatelessWidget {
  const new({required this.icon, required this.title, required this.hint});

  final IconData icon;
  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.onSurfaceVariant),
            Text(title, style: theme.textTheme.titleMedium),
            Text(
              hint,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks for a tag's new name; pops the raw text (normalized by the caller).
class _RenameTagDialog extends StatefulWidget {
  const new({required this.tag});

  final String tag;

  @override
  State<_RenameTagDialog> createState() => _RenameTagDialogState();
}

class _RenameTagDialogState extends State<_RenameTagDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.tag,
  )..selection = TextSelection(baseOffset: 0, extentOffset: widget.tag.length);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _valid => normalizeTag(_controller.text) != null;

  void _submit() {
    if (_valid) Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Rename “${widget.tag}”'),
      content: TextField(
        key: const ValueKey('rename-tag-field'),
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: 'New name',
          errorText: _valid ? null : 'Enter a name',
        ),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _valid ? _submit : null,
          child: const Text('Rename'),
        ),
      ],
    );
  }
}

/// Picks which of [tags] the others merge into; pops the target tag.
class _MergeTagsDialog extends StatefulWidget {
  const new({required this.tags});

  final List<TagUsage> tags;

  @override
  State<_MergeTagsDialog> createState() => _MergeTagsDialogState();
}

class _MergeTagsDialogState extends State<_MergeTagsDialog> {
  // Default to the most used tag.
  late String _target =
      (widget.tags.toList()..sort((a, b) => b.count.compareTo(a.count)))
          .first
          .tag;

  @override
  Widget build(BuildContext context) {
    final others = widget.tags.where((t) => t.tag != _target);
    final affected = others.fold(0, (sum, t) => sum + t.count);
    return AlertDialog(
      title: Text('Merge ${widget.tags.length} tags'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Keep which tag?'),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final t in widget.tags)
                    ListTile(
                      key: ValueKey('merge-target-${t.tag}'),
                      leading: Icon(
                        t.tag == _target
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                      ),
                      title: Text(t.tag),
                      subtitle: Text(receiptCount(t.count)),
                      selected: t.tag == _target,
                      onTap: () => setState(() => _target = t.tag),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Up to ${receiptCount(affected)} will be tagged “$_target” '
              'instead.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('merge-confirm'),
          onPressed: () => Navigator.of(context).pop(_target),
          child: const Text('Merge'),
        ),
      ],
    );
  }
}
