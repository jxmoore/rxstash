import 'dart:async';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/routes.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/receipt_validation.dart';
import 'package:rxstash/features/capture/new_receipt_draft.dart';
import 'package:rxstash/features/capture/quality/image_quality.dart';
import 'package:rxstash/features/capture/quality/quality_warning_dialog.dart';

import 'capture_drop_zone.dart';
import 'capture_files.dart';
import 'capture_review_strip.dart';
import 'capture_source.dart';

/// Full-screen capture flow (#13, #14): scan, photograph, pick or drop
/// files, check image quality, review the pages, then store them under a
/// new receipt id and open the new-receipt form.
class CaptureScreen extends ConsumerStatefulWidget {
  const new({this.analyzeQuality, super.key});

  /// Quality check for picked images; defaults to
  /// [analyzeImageQualityInBackground]. Replaceable in tests.
  @visibleForTesting
  final Future<QualityReport> Function(Uint8List bytes)? analyzeQuality;

  @override
  ConsumerState<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends ConsumerState<CaptureScreen> {
  final List<CapturedFile> _pages = [];

  /// A picker is open or picked files are being checked.
  bool _busy = false;

  /// An image's quality is being checked.
  bool _checking = false;

  /// Files are being written to the [ImageStore].
  bool _storing = false;
  int _stored = 0;

  /// Set when the user cancels while files are being stored.
  bool _cancelled = false;

  bool _hovering = false;

  CaptureSource get _source => ref.read(captureSourceProvider);

  @override
  Widget build(BuildContext context) {
    final source = ref.watch(captureSourceProvider);
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;

    Widget body = SafeArea(
      child: _pages.isEmpty ? _buildStart(source) : _buildReview(source),
    );
    if (source.supportsDrop) {
      body = DropTarget(
        enable: !_storing && !_busy && isCurrent,
        onDragEntered: (_) => setState(() => _hovering = true),
        onDragExited: (_) => setState(() => _hovering = false),
        onDragDone: (details) {
          setState(() => _hovering = false);
          unawaited(_onDrop(details));
        },
        child: body,
      );
    }

    return PopScope(
      canPop: !_storing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_cancel());
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Cancel',
            icon: const Icon(Icons.close),
            onPressed: _cancel,
          ),
          title: Text(_pages.isEmpty ? 'Capture' : 'Review pages'),
          bottom: _checking
              ? const PreferredSize(
                  preferredSize: Size.fromHeight(4),
                  child: LinearProgressIndicator(),
                )
              : null,
        ),
        body: body,
      ),
    );
  }

  Widget _buildStart(CaptureSource source) {
    final options = source.options;
    final enabled = !_busy;
    if (source.supportsDrop) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: CaptureDropZone(
              hovering: _hovering,
              chooseLabel: options.first.label,
              onChooseFiles: enabled ? () => _pick(options.first) : null,
            ),
          ),
        ),
      );
    }

    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(
                Icons.receipt_long_outlined,
                size: 72,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                'Capture a receipt',
                style: theme.textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'Scan finds the edges and crops for you. '
                'You can add more pages after.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 32),
              for (final (i, option) in options.indexed) ...[
                if (i > 0) const SizedBox(height: 12),
                if (i == 0)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(56),
                    ),
                    onPressed: enabled ? () => _pick(option) : null,
                    icon: Icon(option.icon),
                    label: Text(option.label),
                  )
                else
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: enabled ? () => _pick(option) : null,
                    icon: Icon(option.icon),
                    label: Text(option.label),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildReview(CaptureSource source) {
    final theme = Theme.of(context);
    final count = _pages.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Text(
            count == 1 ? '1 page' : '$count pages',
            style: theme.textTheme.titleMedium,
          ),
        ),
        CaptureReviewStrip(
          pages: List.unmodifiable(_pages),
          enabled: !_busy && !_storing,
          onRemove: (index) => setState(() => _pages.removeAt(index)),
          onAddPage: () => _addPage(source),
        ),
        if (source.supportsDrop)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _hovering
                  ? 'Release to add the files'
                  : 'Drop more images or PDFs to add pages.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: _hovering
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        const Spacer(),
        if (_storing)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Saving page ${_stored < count ? _stored + 1 : count} '
                  'of $count…',
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: count == 0 ? null : _stored / count,
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: _cancel, child: const Text('Cancel')),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _busy || _storing ? null : _continue,
                icon: const Icon(Icons.arrow_forward),
                label: const Text('Continue'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _addPage(CaptureSource source) async {
    final options = source.options;
    if (options.length == 1) return await _pick(options.first);
    final option = await showModalBottomSheet<CaptureOption>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final option in options)
              ListTile(
                leading: Icon(option.icon),
                title: Text(option.label),
                onTap: () => Navigator.of(context).pop(option),
              ),
          ],
        ),
      ),
    );
    if (option != null) await _pick(option);
  }

  /// Opens [option]'s picker, and again for as long as the user taps Retake.
  Future<void> _pick(CaptureOption option) async {
    if (_busy || _storing) return;
    setState(() => _busy = true);
    try {
      var retake = true;
      while (retake && mounted) {
        final List<CapturedFile> files;
        try {
          files = await _source.pick(option.action);
        } on Exception catch (e) {
          debugPrint('Capture picker failed: $e');
          _showMessage('Could not open "${option.label}". Please try again.');
          return;
        }
        if (files.isEmpty || !mounted) return;
        retake = await _accept(files);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onDrop(DropDoneDetails details) async {
    if (_busy || _storing || details.files.isEmpty) return;
    setState(() => _busy = true);
    var retake = false;
    try {
      final files = <CapturedFile>[];
      for (final item in details.files) {
        try {
          files.add(await capturedFromXFile(item));
        } on Exception catch (e) {
          debugPrint('Could not read dropped file ${item.path}: $e');
          files.add(CapturedFile(name: item.name, bytes: Uint8List(0)));
        }
      }
      if (!mounted) return;
      retake = await _accept(files);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    // On desktop, Retake means picking another file.
    if (retake && mounted) await _pick(_source.retakeOption);
  }

  /// Checks [files] and adds the good ones as pages. Returns whether the
  /// user asked to retake one of them.
  Future<bool> _accept(List<CapturedFile> files) async {
    var retake = false;
    final unsupported = <String>[];
    for (final file in files) {
      if (!isSupportedCapture(file)) {
        unsupported.add(file.name);
        continue;
      }
      if (!file.isPdf) {
        final report = await _analyze(file);
        if (!mounted) return false;
        if (report != null && report.hasProblem) {
          final decision = await showQualityWarning(context, report);
          if (!mounted) return false;
          if (decision == QualityDecision.retake) {
            retake = true;
            continue;
          }
        }
      }
      setState(() => _pages.add(file));
    }
    if (unsupported.isNotEmpty) _showMessage(unsupportedMessage(unsupported));
    return retake;
  }

  Future<QualityReport?> _analyze(CapturedFile file) async {
    setState(() => _checking = true);
    try {
      final analyze = widget.analyzeQuality ?? analyzeImageQualityInBackground;
      return await analyze(file.bytes);
    } on FormatException {
      return null;
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _continue() async {
    if (_pages.isEmpty || _busy || _storing) return;
    final pages = List<CapturedFile>.of(_pages);
    setState(() {
      _storing = true;
      _stored = 0;
    });

    final ImageStore store;
    try {
      store = await ref.read(imageStoreProvider.future);
    } on Object catch (e) {
      debugPrint('Image store unavailable: $e');
      _storeFailed('Could not open receipt storage. Please try again.');
      return;
    }

    final receiptId = newId();
    final attachments = <Attachment>[];
    try {
      for (final page in pages) {
        if (_cancelled) break;
        attachments.add(
          await store.addAttachment(
            receiptId: receiptId,
            bytes: page.bytes,
            originalName: page.name,
          ),
        );
        if (mounted) setState(() => _stored = attachments.length);
      }
    } on Object catch (e) {
      await store.deleteReceiptFiles(receiptId);
      _storeFailed(
        e is UnsupportedAttachmentException
            ? '"${e.originalName}" could not be read. Remove it and try again.'
            : 'Could not save the pages. Please try again.',
      );
      return;
    }

    if (_cancelled || !mounted) {
      await store.deleteReceiptFiles(receiptId);
      return;
    }
    context.go(
      Routes.newReceipt,
      extra: NewReceiptDraft(receiptId: receiptId, attachments: attachments),
    );
  }

  void _storeFailed(String message) {
    if (!mounted) return;
    setState(() => _storing = false);
    _showMessage(message);
  }

  /// Leaves the capture flow. Anything already stored is deleted by
  /// [_continue] once the file being written is done.
  Future<void> _cancel() async {
    if (_storing) _cancelled = true;
    if (!mounted) return;
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.home);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

/// Error shown when files of an unsupported type are picked or dropped.
String unsupportedMessage(List<String> names) {
  const hint = 'Use JPEG, PNG, WebP, BMP, GIF or TIFF images, or PDFs.';
  if (names.length == 1) {
    return '"${names.single}" isn\'t a supported file. $hint';
  }
  return "${names.length} files aren't supported "
      '(${names.join(', ')}). $hint';
}
