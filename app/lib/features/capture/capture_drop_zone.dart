import 'package:material_ui/material_ui.dart';

/// Large target shown on desktop before any file is added. The drag and
/// drop itself is handled by the `DropTarget` around the whole screen;
/// [hovering] highlights the zone while files are dragged over the window.
class CaptureDropZone extends StatelessWidget {
  const new({
    required this.hovering,
    required this.onChooseFiles,
    this.chooseLabel = 'Choose files',
    super.key,
  });

  final bool hovering;
  final VoidCallback? onChooseFiles;
  final String chooseLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      constraints: const BoxConstraints(minHeight: 280),
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: hovering ? scheme.primaryContainer : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: hovering ? scheme.primary : scheme.outlineVariant,
          width: 2,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.upload_file, size: 64, color: scheme.primary),
          const SizedBox(height: 16),
          Text(
            'Drop receipt images or PDFs here',
            style: theme.textTheme.titleLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            'JPEG, PNG, WebP, BMP, GIF, TIFF or PDF',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: onChooseFiles,
            icon: const Icon(Icons.folder_open_outlined),
            label: Text(chooseLabel),
          ),
        ],
      ),
    );
  }
}
