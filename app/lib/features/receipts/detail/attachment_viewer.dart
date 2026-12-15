import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/receipts/pages/page_strip.dart';
import 'package:rxstash/features/receipts/pages/pdf_preview.dart';

export 'package:rxstash/features/receipts/pages/page_strip.dart'
    show isPdfAttachment;

/// An attachment together with its file on disk.
typedef ResolvedAttachment = ({Attachment attachment, File file});

/// Pages through a receipt's attachments. Images are zoomable and open full
/// screen on tap; PDFs are a tile that calls [onOpenPdf].
class AttachmentViewer extends StatefulWidget {
  const new({
    required this.attachments,
    required this.onPageChanged,
    required this.onOpenPdf,
    this.index = 0,
    this.height = 360,
    super.key,
  });

  /// The page to show. Changing it moves the viewer there.
  final int index;

  final List<ResolvedAttachment> attachments;

  /// Called with the index of the attachment now shown.
  final ValueChanged<int> onPageChanged;

  /// Opens a PDF attachment in the system viewer.
  final ValueChanged<ResolvedAttachment> onOpenPdf;

  final double height;

  @override
  State<AttachmentViewer> createState() => _AttachmentViewerState();
}

class _AttachmentViewerState extends State<AttachmentViewer> {
  late final PageController _pages = PageController(initialPage: _index);
  late int _index = widget.index.clamp(0, widget.attachments.length - 1);
  bool _zoomed = false;

  @override
  void didUpdateWidget(AttachmentViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != oldWidget.index && widget.index != _index) {
      _goTo(widget.index);
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _goTo(int index) {
    // Fire and forget: the animation needs no follow-up.
    _pages.animateToPage(
      index,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  Future<void> _openFullScreen(int index) async {
    final images = [
      for (final a in widget.attachments)
        if (!isPdfAttachment(a.attachment)) a,
    ];
    final start = images.indexOf(widget.attachments[index]);
    if (start < 0) return;
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) =>
            FullScreenImageViewer(images: images, initialIndex: start),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.attachments.length;
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        SizedBox(
          height: widget.height,
          child: Stack(
            children: [
              PageView.builder(
                controller: _pages,
                physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
                itemCount: count,
                onPageChanged: (i) {
                  setState(() {
                    _index = i;
                    _zoomed = false;
                  });
                  widget.onPageChanged(i);
                },
                itemBuilder: (context, i) {
                  final item = widget.attachments[i];
                  if (isPdfAttachment(item.attachment)) {
                    return PdfTile(
                      attachment: item.attachment,
                      file: item.file,
                      onOpen: () => widget.onOpenPdf(item),
                    );
                  }
                  return GestureDetector(
                    onTap: () => _openFullScreen(i),
                    child: ZoomableImage(
                      file: item.file,
                      semanticLabel: 'Attachment ${i + 1} of $count',
                      onZoomChanged: (zoomed) {
                        if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
                      },
                    ),
                  );
                },
              ),
              if (count > 1) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: _index > 0
                      ? IconButton.filledTonal(
                          tooltip: 'Previous attachment',
                          onPressed: () => _goTo(_index - 1),
                          icon: const Icon(Icons.chevron_left),
                        )
                      : const SizedBox.shrink(),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: _index < count - 1
                      ? IconButton.filledTonal(
                          tooltip: 'Next attachment',
                          onPressed: () => _goTo(_index + 1),
                          icon: const Icon(Icons.chevron_right),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ),
        if (count > 1)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Page ${_index + 1} of $count',
              key: const Key('page-label'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelLarge
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
          ),
      ],
    );
  }
}

/// An image file in an [InteractiveViewer]. Panning is only enabled once
/// zoomed in, so a surrounding [PageView] can still be swiped.
class ZoomableImage extends StatefulWidget {
  const new({
    required this.file,
    this.onZoomChanged,
    this.semanticLabel,
    this.dark = false,
    super.key,
  });

  final File file;
  final ValueChanged<bool>? onZoomChanged;
  final String? semanticLabel;

  /// Use light-on-dark colors for the missing-image message.
  final bool dark;

  @override
  State<ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<ZoomableImage> {
  final TransformationController _transform = TransformationController();
  bool _zoomed = false;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _onInteractionEnd(ScaleEndDetails details) {
    final zoomed = _transform.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed == _zoomed) return;
    setState(() => _zoomed = zoomed);
    widget.onZoomChanged?.call(zoomed);
  }

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      transformationController: _transform,
      panEnabled: _zoomed,
      maxScale: 6,
      onInteractionEnd: _onInteractionEnd,
      child: Center(
        child: Image.file(
          widget.file,
          fit: BoxFit.contain,
          semanticLabel: widget.semanticLabel,
          errorBuilder: (context, error, stackTrace) =>
              _MissingImage(dark: widget.dark),
        ),
      ),
    );
  }
}

class _MissingImage extends StatelessWidget {
  const new({required this.dark});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    final color = dark
        ? Colors.white70
        : Theme.of(context).colorScheme.onSurfaceVariant;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.broken_image_outlined, size: 48, color: color),
        const SizedBox(height: 8),
        Text('Image not available', style: TextStyle(color: color)),
      ],
    );
  }
}

/// A PDF attachment: a rendered first page (or an icon), the file name,
/// the page count when known, and an Open button.
class PdfTile extends ConsumerWidget {
  const new({
    required this.attachment,
    required this.onOpen,
    this.file,
    super.key,
  });

  final Attachment attachment;
  final VoidCallback onOpen;

  /// The stored PDF, for the preview; none shows just the icon.
  final File? file;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final path = file?.path;
    final preview = path == null
        ? null
        : ref.watch(pdfPreviewProvider(path)).value;
    final png = preview?.thumbnailPng;
    final pages = preview?.pageCount;
    final icon = Icon(
      Icons.picture_as_pdf_outlined,
      size: 56,
      color: theme.colorScheme.primary,
    );
    return Center(
      child: Card(
        margin: const EdgeInsets.all(16),
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (png != null)
                  Flexible(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Image.memory(
                        png,
                        key: const Key('pdf-thumbnail'),
                        fit: BoxFit.contain,
                      ),
                    ),
                  )
                else
                  icon,
                const SizedBox(height: 8),
                Text(attachment.file, style: theme.textTheme.titleMedium),
                Text(
                  [
                    attachment.kind.label,
                    if (pages == 1)
                      '1 page'
                    else if (pages != null)
                      '$pages pages',
                  ].join(' · '),
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  onPressed: onOpen,
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Open PDF'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-screen, zoomable view of a receipt's images.
class FullScreenImageViewer extends StatefulWidget {
  const new({required this.images, this.initialIndex = 0, super.key});

  final List<ResolvedAttachment> images;
  final int initialIndex;

  @override
  State<FullScreenImageViewer> createState() => _FullScreenImageViewerState();
}

class _FullScreenImageViewerState extends State<FullScreenImageViewer> {
  late final PageController _pages = PageController(
    initialPage: widget.initialIndex,
  );
  late int _index = widget.initialIndex;
  bool _zoomed = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _goTo(int index) {
    // Fire and forget: the animation needs no follow-up.
    _pages.animateToPage(
      index,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.images.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(count > 1 ? '${_index + 1} of $count' : 'Receipt image'),
        actions: [
          if (count > 1) ...[
            IconButton(
              tooltip: 'Previous image',
              onPressed: _index > 0 ? () => _goTo(_index - 1) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            IconButton(
              tooltip: 'Next image',
              onPressed: _index < count - 1 ? () => _goTo(_index + 1) : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ],
      ),
      body: PageView.builder(
        controller: _pages,
        physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
        itemCount: count,
        onPageChanged: (i) => setState(() {
          _index = i;
          _zoomed = false;
        }),
        itemBuilder: (context, i) => ZoomableImage(
          file: widget.images[i].file,
          dark: true,
          semanticLabel: 'Image ${i + 1} of $count',
          onZoomChanged: (zoomed) => setState(() => _zoomed = zoomed),
        ),
      ),
    );
  }
}
