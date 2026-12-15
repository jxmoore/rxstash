import 'package:rxstash/domain/receipt.dart';

/// Hand-off from capture/import (#13, #14) to the new-receipt form (#15).
///
/// Capture generates [receiptId] with `newId()`, stores the files with
/// `ImageStore.addAttachment(receiptId: ...)`, then opens
/// `Routes.newReceipt` with this draft as the go_router `extra`.
/// The form saves the receipt under the same id, so the files are already
/// in the right folder. If the form is cancelled, it should call
/// `ImageStore.deleteReceiptFiles(receiptId)`.
class NewReceiptDraft {
  const new({required this.receiptId, this.attachments = const []});

  final String receiptId;
  final List<Attachment> attachments;
}
