import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/features/capture/new_receipt_draft.dart';
import 'package:rxstash/features/receipts/edit/receipt_editor.dart';

/// Create or edit a receipt's metadata. A null [receiptId] means new.
class ReceiptEditScreen extends ConsumerStatefulWidget {
  const new({this.receiptId, this.draft, super.key});

  final String? receiptId;

  /// Files captured or imported for a new receipt (see [NewReceiptDraft]).
  final NewReceiptDraft? draft;

  bool get isNew => receiptId == null;

  @override
  ConsumerState<ReceiptEditScreen> createState() => _ReceiptEditScreenState();
}

class _ReceiptEditScreenState extends ConsumerState<ReceiptEditScreen> {
  Future<Receipt?>? _loading;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ReceiptEditScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.receiptId != widget.receiptId) _load();
  }

  void _load() {
    final id = widget.receiptId;
    _loading = id == null
        ? null
        : ref.read(receiptRepositoryProvider).getReceipt(id);
  }

  @override
  Widget build(BuildContext context) {
    final loading = _loading;
    if (loading == null) {
      return ReceiptEditor(key: ValueKey(widget.draft), draft: widget.draft);
    }
    return FutureBuilder<Receipt?>(
      future: loading,
      builder: (context, snapshot) {
        final receipt = snapshot.data;
        if (receipt != null) {
          return ReceiptEditor(key: ValueKey(receipt.id), original: receipt);
        }
        final Widget body;
        if (snapshot.hasError) {
          body = Text('Couldn’t load this receipt: ${snapshot.error}');
        } else if (snapshot.connectionState == ConnectionState.done) {
          body = const Text('This receipt doesn’t exist or was deleted.');
        } else {
          // Loading is near-instant; a static placeholder avoids a spinner
          // flash (and never-settling animations in widget tests).
          body = const SizedBox.shrink();
        }
        return Scaffold(
          appBar: AppBar(title: const Text('Edit receipt')),
          body: Center(
            child: Padding(padding: const EdgeInsets.all(24), child: body),
          ),
        );
      },
    );
  }
}
