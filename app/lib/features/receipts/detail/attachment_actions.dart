import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/domain/receipt.dart';

import 'attachment_viewer.dart';
import 'file_actions.dart';

/// Open / Share / Save a copy buttons for one attachment (#19).
class AttachmentActions extends ConsumerWidget {
  const new({required this.receipt, required this.item, super.key});

  final Receipt receipt;
  final ResolvedAttachment item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actions = ref.watch(fileActionsProvider);
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: () => openAttachment(context, actions, item),
          icon: const Icon(Icons.open_in_new),
          label: const Text('Open original'),
        ),
        if (actions.canShare)
          Builder(
            builder: (context) => OutlinedButton.icon(
              onPressed: () => _share(context, actions),
              icon: const Icon(Icons.share_outlined),
              label: const Text('Share'),
            ),
          ),
        if (actions.canSaveCopy)
          OutlinedButton.icon(
            onPressed: () => _save(context, actions),
            icon: const Icon(Icons.download_outlined),
            label: const Text('Save a copy'),
          ),
      ],
    );
  }

  Future<void> _share(BuildContext context, FileActions actions) async {
    if (!_checkExists(context, item)) return;
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null || !box.hasSize
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    try {
      await actions.share(
        item.file.path,
        mime: item.attachment.mime,
        fileName: suggestedFileName(receipt, item.attachment),
        origin: origin,
      );
    } on Object {
      if (context.mounted) _snack(context, 'Couldn’t share this file.');
    }
  }

  Future<void> _save(BuildContext context, FileActions actions) async {
    if (!_checkExists(context, item)) return;
    try {
      final saved = await actions.saveCopy(
        item.file.path,
        mime: item.attachment.mime,
        fileName: suggestedFileName(receipt, item.attachment),
      );
      if (saved && context.mounted) _snack(context, 'Copy saved.');
    } on Object {
      if (context.mounted) _snack(context, 'Couldn’t save a copy.');
    }
  }
}

/// Opens [item] in the system viewer, reporting problems in a snack bar.
Future<void> openAttachment(
  BuildContext context,
  FileActions actions,
  ResolvedAttachment item,
) async {
  if (!_checkExists(context, item)) return;
  String? error;
  try {
    error = await actions.open(item.file.path);
  } on Object {
    error = 'No app could open this file.';
  }
  if (error != null && context.mounted) {
    _snack(context, 'Couldn’t open the file: $error');
  }
}

bool _checkExists(BuildContext context, ResolvedAttachment item) {
  if (item.file.existsSync()) return true;
  _snack(context, 'This file isn’t on this device yet.');
  return false;
}

void _snack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
