import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/theme.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/category.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/export/builders/export_common.dart';
import 'package:rxstash/features/export/export_job.dart';
import 'package:rxstash/features/export/export_runner.dart';
import 'package:rxstash/features/export/export_saver.dart';
import 'package:rxstash/features/export/export_scope.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';

/// Export receipts as a ZIP (images + CSV + JSON), a CSV, or a PDF bundle
/// (#36, #37). Pushed full screen at `Routes.export`.
///
/// [selectedIds], when given (bulk actions pass them as the route's
/// `extra`), offers exporting just those receipts.
class ExportScreen extends ConsumerStatefulWidget {
  const new({super.key, this.selectedIds});

  final List<String>? selectedIds;

  @override
  ConsumerState<ExportScreen> createState() => _ExportScreenState();
}

enum _Phase { idle, running, done }

class _ExportScreenState extends ConsumerState<ExportScreen> {
  late ExportScope _scope = ExportScope(
    selectedIds: widget.selectedIds,
    useSelection: widget.selectedIds?.isNotEmpty ?? false,
  );
  ExportFormat _format = ExportFormat.zip;

  _Phase _phase = _Phase.idle;
  ExportTask? _task;
  StreamSubscription<ExportProgress>? _progressSub;
  ExportProgress? _progress;
  ExportResult? _result;

  @override
  void dispose() {
    _task?.cancel();
    unawaited(_progressSub?.cancel());
    super.dispose();
  }

  bool get _running => _phase == _Phase.running;

  /// [_scope] with a tax year filled in: the newest year with receipts.
  ExportScope _effectiveScope(List<int> years) {
    if (_scope.year != null) return _scope;
    return _scope.copyWith(year: years.firstOrNull ?? DateTime.now().year);
  }

  void _update(ExportScope scope) => setState(() {
    _scope = scope;
    if (_phase == _Phase.done) _phase = _Phase.idle;
  });

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1990),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: _scope.from != null && _scope.to != null
          ? DateTimeRange(start: _scope.from!, end: _scope.to!)
          : DateTimeRange(start: DateTime(now.year), end: now),
    );
    if (picked == null) return;
    _update(
      _scope.copyWith(
        period: ExportPeriod.dateRange,
        from: picked.start,
        to: picked.end,
      ),
    );
  }

  Future<void> _export(ExportScope scope, List<Receipt> receipts) async {
    if (_running || receipts.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final saver = ref.read(exportSaverProvider);
    final runner = ref.read(exportRunnerProvider);
    final lookup = ref.read(categoryLookupProvider);

    setState(() {
      _phase = _Phase.running;
      _progress = null;
      _result = null;
    });

    try {
      final store = await ref.read(imageStoreProvider.future);
      final dir = await saver.prepareWorkDir();
      final job = ExportJob(
        format: _format,
        receipts: receipts,
        categoryLabels: {for (final c in lookup.all) c.id: c.label},
        imageBaseDir: store.baseDir.path,
        outputDir: dir.path,
        fileStem: 'rxstash-${scope.fileLabel}',
        subtitle: _scopeDescription(scope, lookup),
        fontPath: _format == ExportFormat.pdf ? findSystemPdfFont() : null,
      );
      if (!mounted) return;
      final task = runner.start(job);
      _task = task;
      _progressSub = task.progress.listen((p) {
        if (mounted) setState(() => _progress = p);
      });
      final result = await task.result;
      if (!mounted) return;
      setState(() {
        _phase = _Phase.done;
        _result = result;
      });
      if (result.missingFiles.isNotEmpty) {
        final n = result.missingFiles.length;
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '$n attachment file${n == 1 ? ' was' : 's were'} missing '
              'and left out.',
            ),
          ),
        );
      }
      await _deliver(result, auto: true);
    } on ExportCancelledException {
      if (!mounted) return;
      setState(() => _phase = _Phase.idle);
      messenger.showSnackBar(const SnackBar(content: Text('Export cancelled')));
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _phase = _Phase.idle);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e is ExportFailedException ? '$e' : 'Export failed: $e',
          ),
        ),
      );
    } finally {
      _task = null;
      unawaited(_progressSub?.cancel());
      _progressSub = null;
    }
  }

  /// Hands the file to the user: the share sheet on Android, the save
  /// dialog elsewhere.
  Future<void> _deliver(ExportResult result, {bool auto = false}) async {
    final saver = ref.read(exportSaverProvider);
    if (saver.shareFirst && saver.canShare) {
      await _share(result);
    } else if (saver.canSave) {
      await _save(result);
    } else if (!auto && saver.canShare) {
      await _share(result);
    }
  }

  Future<void> _save(ExportResult result) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final saved = await ref.read(exportSaverProvider).save(result);
      if (saved) {
        messenger.showSnackBar(
          SnackBar(content: Text('Saved ${result.fileName}')),
        );
      }
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not save: $e')));
    }
  }

  Future<void> _share(ExportResult result, [BuildContext? anchor]) async {
    final messenger = ScaffoldMessenger.of(context);
    final box = anchor?.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    try {
      await ref.read(exportSaverProvider).share(result, origin: origin);
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not share: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final receiptsAsync = ref.watch(allReceiptsProvider);
    final years = ref.watch(receiptYearsProvider);
    final lookup = ref.watch(categoryLookupProvider);

    final scope = _effectiveScope(years);
    final all = receiptsAsync.value ?? const <Receipt>[];
    final selected = scope.apply(all);
    final summary = ExportSummary.of(selected);

    final body = receiptsAsync.isLoading && !receiptsAsync.hasValue
        ? const Center(child: CircularProgressIndicator())
        : _buildForm(context, scope, years, lookup, selected, summary);

    return PopScope(
      canPop: !_running,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _running) _task?.cancel();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
              _export(scope, selected),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: AppBar(title: const Text('Export')),
            body: body,
          ),
        ),
      ),
    );
  }

  Widget _buildForm(
    BuildContext context,
    ExportScope scope,
    List<int> years,
    CategoryLookup lookup,
    List<Receipt> selected,
    ExportSummary summary,
  ) {
    final theme = Theme.of(context);
    final locked = _running;
    final bySelection = scope.bySelection;
    final filtersEnabled = !locked && !bySelection;
    final selectedIds = widget.selectedIds;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            if (selectedIds != null)
              Card.outlined(
                margin: const EdgeInsets.only(bottom: 8),
                child: SwitchListTile(
                  key: const Key('export-use-selection'),
                  title: Text(
                    'Only the ${selectedIds.length} selected '
                    'receipt${selectedIds.length == 1 ? '' : 's'}',
                  ),
                  subtitle: const Text(
                    'Turn off to choose by year, status and category',
                  ),
                  value: _scope.useSelection,
                  onChanged: locked
                      ? null
                      : (v) => _update(_scope.copyWith(useSelection: v)),
                ),
              ),
            _SectionTitle('Period', enabled: filtersEnabled),
            SegmentedButton<ExportPeriod>(
              key: const Key('export-period'),
              segments: [
                for (final p in ExportPeriod.values)
                  ButtonSegment(value: p, label: Text(p.label)),
              ],
              selected: {scope.period},
              onSelectionChanged: filtersEnabled
                  ? (s) {
                      if (s.single == ExportPeriod.dateRange &&
                          _scope.from == null) {
                        unawaited(_pickRange());
                      } else {
                        _update(_scope.copyWith(period: s.single));
                      }
                    }
                  : null,
            ),
            const SizedBox(height: 12),
            if (scope.period == ExportPeriod.taxYear)
              DropdownButtonFormField<int>(
                key: const Key('export-year'),
                initialValue: scope.year,
                decoration: const InputDecoration(
                  labelText: 'Tax year',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final y in {
                    ...years,
                    ?scope.year,
                  }.toList()..sort((a, b) => b.compareTo(a)))
                    DropdownMenuItem(value: y, child: Text('$y')),
                ],
                onChanged: filtersEnabled
                    ? (y) => _update(_scope.copyWith(year: y))
                    : null,
              ),
            if (scope.period == ExportPeriod.dateRange)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton.icon(
                  key: const Key('export-range'),
                  icon: const Icon(Icons.date_range_outlined),
                  label: Text(_rangeLabel(scope)),
                  onPressed: filtersEnabled ? _pickRange : null,
                ),
              ),
            _SectionTitle('Status', enabled: filtersEnabled),
            SegmentedButton<ExportStatusScope>(
              key: const Key('export-status'),
              segments: [
                for (final s in ExportStatusScope.values)
                  ButtonSegment(value: s, label: Text(s.label)),
              ],
              selected: {scope.status},
              onSelectionChanged: filtersEnabled
                  ? (s) => _update(_scope.copyWith(status: s.single))
                  : null,
            ),
            _SectionTitle('Categories', enabled: filtersEnabled),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilterChip(
                  key: const Key('export-category-all'),
                  label: const Text('All'),
                  selected: scope.categories.isEmpty,
                  onSelected: filtersEnabled
                      ? (_) => _update(_scope.copyWith(categories: const {}))
                      : null,
                ),
                for (final c in [
                  ...lookup.visible,
                  for (final id in scope.categories)
                    if (!lookup.visible.any((v) => v.id == id)) lookup.byId(id),
                ])
                  FilterChip(
                    key: ValueKey('export-category-${c.id}'),
                    label: Text(c.label),
                    selected: scope.categories.contains(c.id),
                    onSelected: filtersEnabled
                        ? (on) => _update(
                            _scope.copyWith(
                              categories: on
                                  ? {..._scope.categories, c.id}
                                  : ({..._scope.categories}..remove(c.id)),
                            ),
                          )
                        : null,
                  ),
              ],
            ),
            _SectionTitle('Format', enabled: !locked),
            SegmentedButton<ExportFormat>(
              key: const Key('export-format'),
              segments: [
                for (final f in ExportFormat.values)
                  ButtonSegment(value: f, label: Text(f.label)),
              ],
              selected: {_format},
              onSelectionChanged: locked
                  ? null
                  : (s) => setState(() {
                      _format = s.single;
                      if (_phase == _Phase.done) _phase = _Phase.idle;
                    }),
            ),
            const SizedBox(height: 8),
            Text(
              _format.description,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            _PreviewCard(summary: summary, format: _format),
            const SizedBox(height: 16),
            ..._buildAction(context, scope, selected, summary),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildAction(
    BuildContext context,
    ExportScope scope,
    List<Receipt> selected,
    ExportSummary summary,
  ) {
    final theme = Theme.of(context);
    switch (_phase) {
      case _Phase.running:
        final p = _progress;
        return [
          LinearProgressIndicator(
            key: const Key('export-progress'),
            value: p == null || p.total == 0 ? null : p.fraction,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  p == null
                      ? 'Preparing…'
                      : 'Exporting ${p.done} of ${p.total}…',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              TextButton(
                key: const Key('export-cancel'),
                onPressed: () => _task?.cancel(),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ];
      case _Phase.done:
        final result = _result!;
        final saver = ref.watch(exportSaverProvider);
        return [
          Card.filled(
            child: ListTile(
              leading: const Icon(Icons.check_circle_outline),
              title: Text(result.fileName),
              subtitle: Text(_formatSize(result.sizeBytes)),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              if (saver.canShare)
                Builder(
                  builder: (anchor) => OutlinedButton.icon(
                    key: const Key('export-share'),
                    icon: const Icon(Icons.share_outlined),
                    label: const Text('Share'),
                    onPressed: () => _share(result, anchor),
                  ),
                ),
              if (saver.canSave)
                OutlinedButton.icon(
                  key: const Key('export-save'),
                  icon: const Icon(Icons.download_outlined),
                  label: Text(saver.shareFirst ? 'Save to device' : 'Save…'),
                  onPressed: () => _save(result),
                ),
              FilledButton(
                key: const Key('export-again'),
                onPressed: () => setState(() => _phase = _Phase.idle),
                child: const Text('Export again'),
              ),
            ],
          ),
        ];
      case _Phase.idle:
        return [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Tooltip(
              message: 'Ctrl+Enter',
              child: FilledButton.icon(
                key: const Key('export-start'),
                icon: const Icon(Icons.ios_share),
                label: Text('Export ${_format.label}'),
                onPressed: summary.count == 0
                    ? null
                    : () => _export(scope, selected),
              ),
            ),
          ),
        ];
    }
  }

  static String _rangeLabel(ExportScope scope) {
    final f = DateFormat.yMMMd();
    if (scope.from == null && scope.to == null) return 'Choose dates';
    return '${scope.from == null ? '…' : f.format(scope.from!)} – '
        '${scope.to == null ? '…' : f.format(scope.to!)}';
  }

  static String _scopeDescription(ExportScope scope, CategoryLookup lookup) {
    if (scope.bySelection) return 'Selected receipts';
    final parts = <String>[
      switch (scope.period) {
        ExportPeriod.taxYear => 'Tax year ${scope.year}',
        ExportPeriod.allTime => 'All time',
        ExportPeriod.dateRange =>
          '${scope.from == null ? 'start' : formatIsoDate(scope.from!)} to '
              '${scope.to == null ? 'today' : formatIsoDate(scope.to!)}',
      },
      if (scope.status != ExportStatusScope.all) scope.status.label,
      if (scope.categories.isNotEmpty)
        scope.categories.map(lookup.labelOf).join(', '),
    ];
    return parts.join(', ');
  }

  static String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes bytes';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class _SectionTitle extends StatelessWidget {
  const new(this.text, {required this.enabled});

  final String text;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 8),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: enabled
              ? theme.colorScheme.primary
              : theme.colorScheme.onSurface.withValues(alpha: 0.38),
        ),
      ),
    );
  }
}

/// Count and total of what will be exported.
class _PreviewCard extends StatelessWidget {
  const new({required this.summary, required this.format});

  final ExportSummary summary;
  final ExportFormat format;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (summary.count == 0) {
      return Card.outlined(
        key: const Key('export-preview'),
        child: ListTile(
          leading: const Icon(Icons.search_off),
          title: const Text('No receipts match'),
          subtitle: const Text('Try another year, status or category.'),
          textColor: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }
    final files = switch (format) {
      ExportFormat.csv => null,
      ExportFormat.zip => _plural(summary.attachmentCount, 'attachment'),
      ExportFormat.pdf => _plural(summary.attachmentCount, 'attachment page'),
    };
    return Card.filled(
      key: const Key('export-preview'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _plural(summary.count, 'receipt'),
                    key: const Key('export-count'),
                    style: theme.textTheme.titleMedium,
                  ),
                  if (files != null)
                    Text(
                      files,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            Text(
              formatCents(summary.totalCents),
              key: const Key('export-total'),
              style: moneyTextStyle(context, theme.textTheme.titleLarge),
            ),
          ],
        ),
      ),
    );
  }

  static String _plural(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';
}
