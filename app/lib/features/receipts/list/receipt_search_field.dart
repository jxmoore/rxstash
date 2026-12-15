import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/features/receipts/list/receipt_list_providers.dart';

/// Search box for the receipt list. Updates the filter's query after typing
/// pauses for [debounce].
class ReceiptSearchField extends ConsumerStatefulWidget {
  const new({super.key});

  /// Pause after the last keystroke before searching.
  static const Duration debounce = Duration(milliseconds: 250);

  @override
  ConsumerState<ReceiptSearchField> createState() => _ReceiptSearchFieldState();
}

class _ReceiptSearchFieldState extends ConsumerState<ReceiptSearchField> {
  late final TextEditingController _controller = TextEditingController(
    text: ref.read(receiptFilterProvider).query,
  );
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _timer?.cancel();
    _timer = Timer(ReceiptSearchField.debounce, () => _apply(text));
    setState(() {}); // Show or hide the clear button.
  }

  void _apply(String text) =>
      ref.read(receiptFilterProvider.notifier).setQuery(text);

  void _clear() {
    _timer?.cancel();
    _controller.clear();
    _apply('');
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // Follow outside changes, e.g. "Clear filters" in the empty state.
    ref.listen(receiptFilterProvider.select((f) => f.query), (_, query) {
      if (query.isEmpty && _controller.text.trim().isNotEmpty) {
        _timer?.cancel();
        _controller.clear();
        setState(() {});
      }
    });

    return SearchBar(
      controller: _controller,
      hintText: 'Search receipts',
      elevation: const WidgetStatePropertyAll(0),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 16),
      ),
      leading: const Icon(Icons.search),
      trailing: [
        if (_controller.text.isNotEmpty)
          IconButton(
            tooltip: 'Clear search',
            icon: const Icon(Icons.close),
            onPressed: _clear,
          ),
      ],
      onChanged: _onChanged,
      onSubmitted: (text) {
        _timer?.cancel();
        _apply(text);
      },
    );
  }
}
