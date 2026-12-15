import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/domain/receipt.dart';

/// A read-only row of thumbnails for a receipt's attachments.
class AttachmentStrip extends ConsumerWidget {
  const new({required this.receiptId, required this.attachments, super.key});

  final String receiptId;
  final List<Attachment> attachments;

  static const double height = 112;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    final store = ref.watch(imageStoreProvider).value;
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: attachments.length,
        separatorBuilder: (context, index) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final attachment = attachments[index];
          return AttachmentThumbnail(
            attachment: attachment,
            thumbnail: store?.thumbnailFor(receiptId, attachment),
          );
        },
      ),
    );
  }
}

/// One attachment: its thumbnail image, or an icon for PDFs and files
/// without a thumbnail.
class AttachmentThumbnail extends StatelessWidget {
  const new({required this.attachment, this.thumbnail, super.key});

  final Attachment attachment;
  final File? thumbnail;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isPdf = attachment.mime == 'application/pdf';
    final placeholder = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          isPdf ? Icons.picture_as_pdf_outlined : Icons.image_outlined,
          color: colors.onSurfaceVariant,
        ),
        const SizedBox(height: 4),
        Text(
          attachment.kind.label,
          style: Theme.of(context).textTheme.labelSmall,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
    final thumb = thumbnail;
    return Semantics(
      image: true,
      label: '${attachment.kind.label} attachment ${attachment.file}',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 88,
          height: AttachmentStrip.height,
          color: colors.surfaceContainerHighest,
          child: thumb == null
              ? placeholder
              : Image.file(
                  thumb,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stack) => placeholder,
                ),
        ),
      ),
    );
  }
}
