import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/breakpoints.dart';
import 'package:rxstash/app/category_icons.dart';
import 'package:rxstash/data/category_repository.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/features/settings/confirm_dialog.dart';

/// Live receipt count per category id.
final StreamProvider<Map<String, int>> categoryUsageProvider =
    StreamProvider<Map<String, int>>(
      (ref) => ref.watch(categoryRepositoryProvider).watchUsage(),
    );

/// Edit the category list (#32): reorder, add, rename, change icon, hide
/// and remove. Hidden categories are listed dimmed in their own section.
class CategoriesScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends ConsumerState<CategoriesScreen> {
  /// Visible order after a drag, shown until the database catches up.
  List<CategoryDef>? _dragged;

  CategoryRepository get _repo => ref.read(categoryRepositoryProvider);

  /// Runs [action] and shows its message, or the error.
  Future<void> _run(
    Future<String?> Function() action, {
    VoidCallback? undo,
  }) async {
    try {
      final message = await action();
      if (message != null && mounted) {
        showMessage(
          context,
          message,
          action: undo == null
              ? null
              : SnackBarAction(label: 'Undo', onPressed: undo),
        );
      }
    } on Object catch (error) {
      if (mounted) showMessage(context, 'Couldn’t update categories: $error');
    }
  }

  Future<void> _reorder(
    List<CategoryDef> visible,
    List<CategoryDef> hidden,
    int oldIndex,
    int target,
  ) async {
    if (target == oldIndex) return;
    final order = [...visible];
    order.insert(target, order.removeAt(oldIndex));
    setState(() => _dragged = order);
    await _run(() async {
      // Hidden categories keep their relative order, after the visible ones.
      await _repo.reorder([
        for (final c in [...order, ...hidden]) c.id,
      ]);
      return null;
    });
  }

  Future<void> _add(List<CategoryDef> all) async {
    final result = await showDialog<_CategoryEdit>(
      context: context,
      builder: (context) => _CategoryDialog(existing: all),
    );
    if (result == null || !mounted) return;
    await _run(() async {
      final added = await _repo.add(result.label, iconName: result.iconName);
      return 'Added “${added.label}”';
    });
  }

  Future<void> _edit(CategoryDef category, List<CategoryDef> all) async {
    final result = await showDialog<_CategoryEdit>(
      context: context,
      builder: (context) => _CategoryDialog(existing: all, category: category),
    );
    if (result == null || !mounted) return;
    await _run(() async {
      if (result.label != category.label) {
        await _repo.rename(category.id, result.label);
      }
      if (result.iconName != category.iconName) {
        await _repo.setIcon(category.id, result.iconName);
      }
      return null;
    });
  }

  Future<void> _setHidden(CategoryDef category, {required bool hidden}) =>
      _run(() async {
        await _repo.setHidden(category.id, hidden: hidden);
        return hidden
            ? 'Hid “${category.label}”'
            : '“${category.label}” is shown again';
      }, undo: () => _repo.setHidden(category.id, hidden: !hidden));

  Future<void> _remove(CategoryDef category, int uses) async {
    final ok = await confirmAction(
      context,
      title: 'Remove “${category.label}”?',
      message: uses > 0
          ? 'It is used by ${receiptCount(uses)}, so it will be hidden '
                'instead. Those receipts keep it.'
          : 'No receipts use it, so it will be deleted.',
      action: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      final removal = await _repo.remove(category.id);
      if (!mounted) return;
      switch (removal) {
        case CategoryRemoval.deleted:
          showMessage(context, 'Deleted “${category.label}”');
        case CategoryRemoval.hidden:
          showMessage(
            context,
            '“${category.label}” is in use, so it was hidden instead',
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () => _repo.setHidden(category.id, hidden: false),
            ),
          );
      }
    } on Object catch (error) {
      if (mounted) showMessage(context, 'Couldn’t remove: $error');
    }
  }

  Future<void> _act(
    _CategoryAction action,
    CategoryDef category,
    List<CategoryDef> all,
    int uses,
  ) => switch (action) {
    _CategoryAction.edit => _edit(category, all),
    _CategoryAction.hide => _setHidden(category, hidden: true),
    _CategoryAction.show => _setHidden(category, hidden: false),
    _CategoryAction.remove => _remove(category, uses),
  };

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(categoriesProvider);
    final usage = ref.watch(categoryUsageProvider).value ?? const {};
    final all = categories.value ?? const <CategoryDef>[];
    var visible = [
      for (final c in all)
        if (!c.hidden) c,
    ];
    final hidden = [
      for (final c in all)
        if (c.hidden) c,
    ];
    final dragged = _dragged;
    if (dragged != null) {
      if (listEquals(_ids(dragged), _ids(visible))) {
        _dragged = null;
      } else if (dragged.length == visible.length) {
        visible = dragged;
      }
    }
    final handles =
        Breakpoints.isWide(context) ||
        defaultTargetPlatform == TargetPlatform.windows;

    return Scaffold(
      appBar: AppBar(title: const Text('Categories')),
      floatingActionButton: categories.hasValue
          ? FloatingActionButton.extended(
              key: const ValueKey('add-category'),
              onPressed: () => _add(all),
              icon: const Icon(Icons.add),
              label: const Text('Add category'),
              tooltip: 'Add a category',
            )
          : null,
      body: switch (categories) {
        AsyncError(:final error) => Center(
          child: Text('Couldn’t load categories: $error'),
        ),
        _ when !categories.hasValue => const Center(
          child: CircularProgressIndicator(),
        ),
        _ => CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: _SectionHeader(
                title: 'Shown',
                hint: handles
                    ? 'Drag the handles to reorder.'
                    : 'Long-press and drag to reorder.',
              ),
            ),
            SliverReorderableList(
              itemCount: visible.length,
              onReorderItem: (from, to) => _reorder(visible, hidden, from, to),
              proxyDecorator: (child, index, animation) =>
                  Material(elevation: 4, child: child),
              itemBuilder: (context, i) {
                final c = visible[i];
                final tile = _tile(
                  c,
                  all,
                  usage[c.id] ?? 0,
                  handle: handles
                      ? ReorderableDragStartListener(
                          index: i,
                          child: const Tooltip(
                            message: 'Drag to reorder',
                            child: Padding(
                              padding: EdgeInsets.all(8),
                              child: Icon(Icons.drag_handle),
                            ),
                          ),
                        )
                      : null,
                );
                return KeyedSubtree(
                  key: ValueKey('category-${c.id}'),
                  child: handles
                      ? tile
                      : ReorderableDelayedDragStartListener(
                          index: i,
                          child: tile,
                        ),
                );
              },
            ),
            if (hidden.isNotEmpty) ...[
              const SliverToBoxAdapter(
                child: _SectionHeader(
                  title: 'Hidden',
                  hint:
                      'Left out of pickers and filters. Receipts that use '
                      'them keep them.',
                ),
              ),
              SliverList.list(
                children: [
                  for (final c in hidden)
                    Opacity(
                      key: ValueKey('category-${c.id}'),
                      opacity: 0.6,
                      child: _tile(c, all, usage[c.id] ?? 0),
                    ),
                ],
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 96)),
          ],
        ),
      },
    );
  }

  static List<String> _ids(List<CategoryDef> list) => [
    for (final c in list) c.id,
  ];

  Widget _tile(
    CategoryDef c,
    List<CategoryDef> all,
    int uses, {
    Widget? handle,
  }) {
    final subtitle = [
      receiptCount(uses),
      if (c.builtIn) 'Built in',
    ].join(' · ');
    return ListTile(
      leading: Icon(categoryDefIcon(c)),
      title: Text(c.label),
      subtitle: Text(subtitle),
      onTap: () => _edit(c, all),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PopupMenuButton<_CategoryAction>(
            key: ValueKey('category-menu-${c.id}'),
            tooltip: 'Category actions',
            onSelected: (action) => _act(action, c, all, uses),
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: _CategoryAction.edit,
                child: ListTile(
                  leading: Icon(Icons.edit_outlined),
                  title: Text('Rename or change icon'),
                ),
              ),
              if (c.hidden)
                const PopupMenuItem(
                  value: _CategoryAction.show,
                  child: ListTile(
                    leading: Icon(Icons.visibility_outlined),
                    title: Text('Show'),
                  ),
                )
              else
                const PopupMenuItem(
                  value: _CategoryAction.hide,
                  child: ListTile(
                    leading: Icon(Icons.visibility_off_outlined),
                    title: Text('Hide'),
                  ),
                ),
              // Built-in categories can only be hidden.
              if (!c.builtIn)
                const PopupMenuItem(
                  value: _CategoryAction.remove,
                  child: ListTile(
                    leading: Icon(Icons.delete_outline),
                    title: Text('Remove'),
                  ),
                ),
            ],
          ),
          ?handle,
        ],
      ),
    );
  }
}

enum _CategoryAction { edit, hide, show, remove }

class _SectionHeader extends StatelessWidget {
  const new({required this.title, required this.hint});

  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 2,
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          Text(
            hint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// What the add/edit dialog returns.
typedef _CategoryEdit = ({String label, String? iconName});

/// Adds a category, or edits [category]: a label and an icon from
/// [categoryIconChoices].
class _CategoryDialog extends StatefulWidget {
  const new({required this.existing, this.category});

  final List<CategoryDef> existing;
  final CategoryDef? category;

  @override
  State<_CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<_CategoryDialog> {
  late final TextEditingController _label = TextEditingController(
    text: widget.category?.label ?? '',
  );
  late String? _icon = widget.category == null
      ? categoryIconChoices.keys.first
      : widget.category!.iconName;

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  String? get _error {
    final label = _label.text.trim();
    if (label.isEmpty) return 'Enter a name';
    final lower = label.toLowerCase();
    final taken = widget.existing.any(
      (c) => c.id != widget.category?.id && c.label.toLowerCase() == lower,
    );
    return taken ? 'Another category already has this name' : null;
  }

  void _submit() {
    if (_error != null) return;
    Navigator.of(context).pop((label: _label.text.trim(), iconName: _icon));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final editing = widget.category != null;
    final error = _label.text.isEmpty ? null : _error;
    return AlertDialog(
      title: Text(editing ? 'Edit category' : 'New category'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              TextField(
                key: const ValueKey('category-label-field'),
                controller: _label,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Name',
                  errorText: error,
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _submit(),
              ),
              Text('Icon', style: Theme.of(context).textTheme.labelLarge),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final MapEntry(key: name, value: icon)
                      in categoryIconChoices.entries)
                    IconButton(
                      key: ValueKey('icon-$name'),
                      tooltip: name.replaceAll('_', ' '),
                      isSelected: _icon == name,
                      style: IconButton.styleFrom(
                        backgroundColor: _icon == name
                            ? scheme.primaryContainer
                            : null,
                        foregroundColor: _icon == name
                            ? scheme.onPrimaryContainer
                            : null,
                      ),
                      icon: Icon(icon),
                      onPressed: () => setState(() => _icon = name),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('category-save'),
          onPressed: _error == null ? _submit : null,
          child: Text(editing ? 'Save' : 'Add'),
        ),
      ],
    );
  }
}
