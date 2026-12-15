import 'package:material_ui/material_ui.dart';

import 'capture_source.dart';

/// Horizontal strip of the captured pages, each with a remove button, and
/// an "Add another page" tile at the end.
class CaptureReviewStrip extends StatelessWidget {
  const new({
    required this.pages,
    required this.onRemove,
    required this.onAddPage,
    this.enabled = true,
    super.key,
  });

  final List<CapturedFile> pages;
  final ValueChanged<int> onRemove;
  final VoidCallback onAddPage;
  final bool enabled;

  static const double tileWidth = 140;
  static const double tileHeight = 190;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: tileHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: pages.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          if (index == pages.length) {
            return SizedBox(
              width: tileWidth,
              child: OutlinedButton(
                onPressed: enabled ? onAddPage : null,
                style: OutlinedButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add),
                    SizedBox(height: 8),
                    Text('Add another page', textAlign: TextAlign.center),
                  ],
                ),
              ),
            );
          }
          return _PageTile(
            page: pages[index],
            number: index + 1,
            onRemove: enabled ? () => onRemove(index) : null,
          );
        },
      ),
    );
  }
}

class _PageTile extends StatelessWidget {
  const new({required this.page, required this.number, this.onRemove});

  final CapturedFile page;
  final int number;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final preview = page.isPdf
        ? ColoredBox(
            color: scheme.surfaceContainerHighest,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.picture_as_pdf_outlined,
                      size: 40,
                      color: scheme.primary,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      page.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          )
        : Image.memory(
            page.bytes,
            fit: BoxFit.cover,
            cacheWidth: (CaptureReviewStrip.tileWidth * 2).round(),
            errorBuilder: (_, _, _) =>
                const Center(child: Icon(Icons.broken_image_outlined)),
          );

    return SizedBox(
      width: CaptureReviewStrip.tileWidth,
      child: Card(
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Semantics(label: 'Page $number: ${page.name}', child: preview),
            Positioned(
              left: 8,
              bottom: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.surface.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  child: Text('Page $number'),
                ),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton.filledTonal(
                tooltip: 'Remove page $number',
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
