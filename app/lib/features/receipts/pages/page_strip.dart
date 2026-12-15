import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/capture/capture_source.dart';
import 'package:rxstash/features/receipts/pages/pdf_preview.dart';
import 'package:rxstash/features/receipts/pages/receipt_pages.dart';

/// Whether [attachment] is a PDF (shown as a file tile, not an image).
bool isPdfAttachment(Attachment attachment) =>
    attachment.mime == 'application/pdf' ||
    attachment.file.toLowerCase().endsWith('.pdf');

/// A row of page thumbnails for a receipt's attachments (#35).
///
/// Tap a page to select it. With the callbacks set, pages can be dragged
/// to reorder them (long-press first on touch screens), removed with their
/// close button, and added with the trailing "Add page" tile or, where the
/// capture source supports it, by dropping files on the strip.
class PageStrip extends ConsumerStatefulWidget {
  const new({
    required this.receiptId,
    required this.attachments,
    this.selectedIndex,
    this.onSelect,
    this.onAdd,
    this.onDrop,
    this.onRemove,
    this.onReorder,
    this.enabled = true,
    super.key,
  });

  final String receiptId;
  final List<Attachment> attachments;

  /// Highlighted page, if any.
  final int? selectedIndex;
  final ValueChanged<int>? onSelect;

  /// Opens the page picker.
  final VoidCallback? onAdd;

  /// Files dropped on the strip (desktop), already checked for support.
  final ValueChanged<List<CapturedFile>>? onDrop;

  /// Removes a page (the caller confirms).
  final ValueChanged<Attachment>? onRemove;

  /// Called with the attachments in their new order.
  final ValueChanged<List<Attachment>>? onReorder;

  final bool enabled;

  static const double tileWidth = 88;
  static const double height = 112;

  @override
  ConsumerState<PageStrip> createState() => _PageStripState();
}

class _PageStripState extends ConsumerState<PageStrip> {
  bool _hovering = false;

  void _reorder(int oldIndex, int newIndex) {
    final pages = [...widget.attachments];
    final moved = pages.removeAt(oldIndex);
    pages.insert(newIndex, moved);
    widget.onReorder?.call(pages);
  }

  bool get _isDesktop => switch (defaultTargetPlatform) {
    TargetPlatform.windows ||
    TargetPlatform.linux ||
    TargetPlatform.macOS => true,
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final store = ref.watch(imageStoreProvider).value;
    final attachments = widget.attachments;
    final count = attachments.length;
    final reorderable = widget.enabled && widget.onReorder != null && count > 1;

    Widget tile(int i) {
      final a = attachments[i];
      Widget child = _PageTile(
        attachment: a,
        number: i + 1,
        count: count,
        thumbnail: store?.thumbnailFor(widget.receiptId, a),
        pdfPath: isPdfAttachment(a) && store != null
            ? store.fileFor(widget.receiptId, a).path
            : null,
        selected: i == widget.selectedIndex,
        onTap: widget.onSelect == null ? null : () => widget.onSelect!(i),
        onRemove: widget.enabled && widget.onRemove != null
            ? () => widget.onRemove!(a)
            : null,
      );
      if (reorderable) {
        child = _isDesktop
            ? ReorderableDragStartListener(index: i, child: child)
            : ReorderableDelayedDragStartListener(index: i, child: child);
      }
      return Padding(
        key: ValueKey('page-${a.file}'),
        padding: const EdgeInsets.only(right: 8),
        child: child,
      );
    }

    final addTile = widget.onAdd == null
        ? null
        : _AddPageTile(onTap: widget.enabled ? widget.onAdd : null);

    Widget strip = SizedBox(
      height: PageStrip.height,
      child: ReorderableListView.builder(
        scrollDirection: Axis.horizontal,
        buildDefaultDragHandles: false,
        itemCount: count,
        onReorderItem: reorderable ? _reorder : (_, _) {},
        itemBuilder: (context, i) => tile(i),
        footer: addTile,
      ),
    );

    final onDrop = widget.onDrop;
    final source = ref.watch(captureSourceProvider);
    if (onDrop != null && source.supportsDrop) {
      strip = DropTarget(
        enable: widget.enabled,
        onDragEntered: (_) => setState(() => _hovering = true),
        onDragExited: (_) => setState(() => _hovering = false),
        onDragDone: (details) {
          setState(() => _hovering = false);
          unawaited(
            droppedPages(context, details).then((files) {
              if (files.isNotEmpty) onDrop(files);
            }),
          );
        },
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _hovering
                  ? Theme.of(context).colorScheme.primary
                  : Colors.transparent,
              width: 2,
            ),
          ),
          child: strip,
        ),
      );
    }
    return strip;
  }
}

class _PageTile extends StatelessWidget {
  const new({
    required this.attachment,
    required this.number,
    required this.count,
    required this.thumbnail,
    required this.pdfPath,
    required this.selected,
    required this.onTap,
    required this.onRemove,
  });

  final Attachment attachment;
  final int number;
  final int count;
  final File? thumbnail;
  final String? pdfPath;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: onTap != null,
      selected: selected,
      label: 'Page $number of $count, ${attachment.kind.label}',
      child: SizedBox(
        width: PageStrip.tileWidth,
        height: PageStrip.height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: selected ? colors.primary : colors.outlineVariant,
                  width: selected ? 3 : 1,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Material(
                  color: colors.surfaceContainerHighest,
                  child: InkWell(
                    onTap: onTap,
                    child: AttachmentThumbnail(
                      attachment: attachment,
                      thumbnail: thumbnail,
                      pdfPath: pdfPath,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 4,
              bottom: 4,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surface.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    child: Text(
                      '$number',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                ),
              ),
            ),
            if (onRemove != null)
              Positioned(
                top: 0,
                right: 0,
                child: IconButton.filledTonal(
                  tooltip: 'Remove page $number',
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  constraints: const BoxConstraints.tightFor(
                    width: 32,
                    height: 32,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: onRemove,
                  icon: const Icon(Icons.close),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AddPageTile extends StatelessWidget {
  const new({required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'Add page',
      child: SizedBox(
        width: PageStrip.tileWidth,
        height: PageStrip.height,
        child: OutlinedButton(
          key: const Key('add-page'),
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          onPressed: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.add_photo_alternate_outlined, color: colors.primary),
              const SizedBox(height: 4),
              const Text('Add page', textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}

/// One attachment: its thumbnail image, a rendered first page for PDFs
/// (when [pdfPath] is given and rendering works), or an icon.
class AttachmentThumbnail extends ConsumerWidget {
  const new({
    required this.attachment,
    this.thumbnail,
    this.pdfPath,
    super.key,
  });

  final Attachment attachment;
  final File? thumbnail;
  final String? pdfPath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final isPdf = isPdfAttachment(attachment);
    final path = pdfPath;
    final preview = isPdf && path != null
        ? ref.watch(pdfPreviewProvider(path)).value
        : null;
    final pages = preview?.pageCount;
    final placeholder = Padding(
      padding: const EdgeInsets.all(4),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            isPdf ? Icons.picture_as_pdf_outlined : Icons.image_outlined,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(height: 4),
          Text(
            isPdf && pages != null
                ? pages == 1
                      ? 'PDF, 1 page'
                      : 'PDF, $pages pages'
                : attachment.kind.label,
            style: Theme.of(context).textTheme.labelSmall,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
    final thumb = thumbnail;
    final png = preview?.thumbnailPng;
    final Widget content;
    if (thumb != null) {
      content = Image.file(
        thumb,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stack) => placeholder,
      );
    } else if (png != null) {
      content = Image.memory(
        png,
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        errorBuilder: (context, error, stack) => placeholder,
      );
    } else {
      content = placeholder;
    }
    return Semantics(
      image: true,
      label: '${attachment.kind.label} attachment ${attachment.file}',
      child: SizedBox.expand(child: content),
    );
  }
}
