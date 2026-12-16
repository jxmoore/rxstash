import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/data/batch_repository.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/batch_selection.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/receipt.dart';

import '../../receipts/edit/money_input.dart';
import '../batch_providers.dart';
import '../batch_widgets.dart';

/// How the builder picks receipts.
enum BuilderMode { pick, fill }

/// Picks unreimbursed receipts that are in no batch (#55), by hand or by
/// filling up to a dollar target with [selectForTarget].
///
/// With no [batchId] it creates a draft and pops its id; with one it adds
/// the picked receipts to that draft and pops [batchId]. Pops null when
/// cancelled.
class BatchBuilderScreen extends ConsumerStatefulWidget {
  const new({this.batchId, super.key});

  /// The draft to add to, or null to create a new one.
  final String? batchId;

  @override
  ConsumerState<BatchBuilderScreen> createState() => _BatchBuilderState();
}

class _BatchBuilderState extends ConsumerState<BatchBuilderScreen> {
  final Set<String> _selected = {};
  final TextEditingController _search = TextEditingController();
  final TextEditingController _target = TextEditingController();
  BuilderMode _mode = BuilderMode.pick;
  int? _targetCents;
  String? _targetError;
  bool _saving = false;

  bool get _adding => widget.batchId != null;

  @override
  void dispose() {
    _search.dispose();
    _target.dispose();
    super.dispose();
  }

  List<Receipt> _visible(List<Receipt> all, CategoryLookup categories) {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return all;
    bool has(String s) => s.toLowerCase().contains(q);
    return [
      for (final r in all)
        if (has(r.provider) ||
            has(r.description) ||
            has(r.notes) ||
            has(categories.labelOf(r.category)) ||
            r.tags.any(has))
          r,
    ];
  }

  void _fill(List<Receipt> available) {
    final cents = parseDollarsToCents(_target.text);
    if (cents == null || cents <= 0) {
      setState(() => _targetError = 'Enter an amount like 250.00.');
      return;
    }
    final picked = selectForTarget(available, cents);
    setState(() {
      _targetError = null;
      _targetCents = cents;
      _selected
        ..clear()
        ..addAll(picked.map((r) => r.id));
    });
  }

  void _toggle(String id) => setState(() {
    if (!_selected.remove(id)) _selected.add(id);
  });

  void _selectAll(List<Receipt> visible) => setState(() {
    final ids = visible.map((r) => r.id);
    if (ids.every(_selected.contains)) {
      _selected.removeAll(ids);
    } else {
      _selected.addAll(ids);
    }
  });

  Future<void> _confirm(List<Receipt> available) async {
    // Batch order: oldest first, like the packet.
    final ids = [
      for (final r in [...available]..sort(compareOldestFirst))
        if (_selected.contains(r.id)) r.id,
    ];
    if (ids.isEmpty) return;
    setState(() => _saving = true);
    final repo = ref.read(batchRepositoryProvider);
    try {
      final String id;
      if (_adding) {
        await repo.addReceipts(widget.batchId!, ids);
        id = widget.batchId!;
      } else {
        id = (await repo.createDraft(ids)).id;
      }
      if (mounted) Navigator.of(context).pop(id);
    } on BatchException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(availableReceiptsProvider);
    final categories = ref.watch(categoryLookupProvider);
    final available = async.value ?? const <Receipt>[];
    // Drop selections that are no longer available (e.g. joined a batch).
    final availableIds = {for (final r in available) r.id};
    final selected = _selected.where(availableIds.contains).toSet();
    final selectedCents = available
        .where((r) => selected.contains(r.id))
        .fold(0, (sum, r) => sum + r.amountCents);
    final visible = _visible(available, categories);

    final title = _adding ? 'Add receipts' : 'New batch';
    final action = _adding ? 'Add' : 'Create draft';

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): () =>
            _selectAll(visible),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(title: Text(title)),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: SegmentedButton<BuilderMode>(
                      segments: const [
                        ButtonSegment(
                          value: BuilderMode.pick,
                          icon: Icon(Icons.checklist),
                          label: Text('Pick receipts'),
                        ),
                        ButtonSegment(
                          value: BuilderMode.fill,
                          icon: Icon(Icons.savings_outlined),
                          label: Text('Fill to amount'),
                        ),
                      ],
                      selected: {_mode},
                      onSelectionChanged: (s) =>
                          setState(() => _mode = s.single),
                    ),
                  ),
                  if (_mode == BuilderMode.fill)
                    _FillPanel(
                      controller: _target,
                      error: _targetError,
                      targetCents: _targetCents,
                      selectedCents: selectedCents,
                      onFill: () => _fill(available),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: SearchBar(
                      key: const ValueKey('builder-search'),
                      controller: _search,
                      hintText: 'Search receipts',
                      leading: const Icon(Icons.search),
                      elevation: const WidgetStatePropertyAll(0),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  if (visible.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Row(
                        children: [
                          TextButton.icon(
                            onPressed: () => _selectAll(visible),
                            icon: const Icon(Icons.select_all),
                            label: Text(
                              visible.every((r) => selected.contains(r.id))
                                  ? 'Clear'
                                  : 'Select all',
                            ),
                          ),
                          const Spacer(),
                          Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: Text(
                              '${visible.length} available',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: switch (async) {
                      AsyncValue(:final error?) => Center(
                        child: Text('Couldn’t load receipts: $error'),
                      ),
                      AsyncValue(hasValue: false) => const Center(
                        child: CircularProgressIndicator(),
                      ),
                      _ when available.isEmpty => const EmptyHint(
                        icon: Icons.receipt_long_outlined,
                        title: 'Nothing to claim',
                        hint:
                            'Every unreimbursed receipt is already in a '
                            'batch, or there are none yet.',
                      ),
                      _ when visible.isEmpty => const EmptyHint(
                        icon: Icons.search_off,
                        title: 'No matches',
                        hint: 'Try a different search.',
                      ),
                      _ => ListView.builder(
                        itemCount: visible.length,
                        itemBuilder: (context, i) {
                          final r = visible[i];
                          return _PickTile(
                            receipt: r,
                            category: categories.labelOf(r.category),
                            selected: selected.contains(r.id),
                            onChanged: _saving ? null : () => _toggle(r.id),
                          );
                        },
                      ),
                    },
                  ),
                ],
              ),
            ),
          ),
          bottomNavigationBar: SafeArea(
            child: Material(
              elevation: 3,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${receiptCount(selected.length)} selected',
                            key: const ValueKey('builder-count'),
                          ),
                          MoneyText(
                            selectedCents,
                            key: const ValueKey('builder-total'),
                          ),
                        ],
                      ),
                    ),
                    FilledButton(
                      key: const ValueKey('builder-confirm'),
                      onPressed: selected.isEmpty || _saving
                          ? null
                          : () => _confirm(available),
                      child: Text(action),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FillPanel extends StatelessWidget {
  const new({
    required this.controller,
    required this.error,
    required this.targetCents,
    required this.selectedCents,
    required this.onFill,
  });

  final TextEditingController controller;
  final String? error;
  final int? targetCents;
  final int selectedCents;
  final VoidCallback onFill;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final target = targetCents;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('builder-target'),
                  controller: controller,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: moneyTextStyle(context, theme.textTheme.bodyLarge),
                  decoration: InputDecoration(
                    labelText: 'Target amount',
                    prefixText: r'$ ',
                    helperText: 'Picks the oldest receipts that fit',
                    border: const OutlineInputBorder(),
                    errorText: error,
                  ),
                  onSubmitted: (_) => onFill(),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: FilledButton.tonal(
                  key: const ValueKey('builder-fill'),
                  onPressed: onFill,
                  child: const Text('Fill'),
                ),
              ),
            ],
          ),
          if (target != null)
            Text(
              key: const ValueKey('builder-target-summary'),
              _targetSummary(selectedCents, target),
              style: theme.textTheme.bodyMedium?.tabular.copyWith(
                color: selectedCents > target ? theme.colorScheme.error : null,
              ),
            ),
        ],
      ),
    );
  }
}

/// `$240.00 of $250.00 target · $10.00 under` (or `over`, or `exact`).
String _targetSummary(int selected, int target) {
  final diff = target - selected;
  final tail = diff == 0
      ? 'exact'
      : diff > 0
      ? '${formatCents(diff)} under'
      : '${formatCents(-diff)} over';
  return '${formatCents(selected)} of ${formatCents(target)} target · $tail';
}

class _PickTile extends StatelessWidget {
  const new({
    required this.receipt,
    required this.category,
    required this.selected,
    required this.onChanged,
  });

  final Receipt receipt;
  final String category;
  final bool selected;
  final VoidCallback? onChanged;

  static final DateFormat _date = DateFormat.yMMMd();

  @override
  Widget build(BuildContext context) {
    final r = receipt;
    final description = r.description.trim();
    return CheckboxListTile(
      key: ValueKey('pick-${r.id}'),
      value: selected,
      onChanged: onChanged == null ? null : (_) => onChanged!(),
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(r.provider.isEmpty ? 'Unknown provider' : r.provider),
      subtitle: Text(
        [
          _date.format(r.serviceDate),
          if (description.isNotEmpty) description,
          category,
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      secondary: MoneyText(r.amountCents, currency: r.currency),
    );
  }
}
