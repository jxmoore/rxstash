import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/features/receipts/edit/suggestion_list.dart';
import 'package:rxstash/features/receipts/edit/tag_normalization.dart';

/// Chip input for tags. Enter or a comma adds what was typed; suggestions
/// from [suggestions] can be picked with a tap or the arrow keys + Enter.
class TagField extends StatefulWidget {
  const new({
    required this.tags,
    required this.onChanged,
    this.suggestions = const [],
    this.onSubmitEmpty,
    this.focusNode,
    this.enabled = true,
    super.key,
  });

  final List<String> tags;
  final ValueChanged<List<String>> onChanged;

  /// Tags used before, offered while typing.
  final List<String> suggestions;

  /// Called when Enter is pressed with nothing typed (e.g. to submit the
  /// form from its last field).
  final VoidCallback? onSubmitEmpty;
  final FocusNode? focusNode;
  final bool enabled;

  @override
  State<TagField> createState() => _TagFieldState();
}

class _TagFieldState extends State<TagField> {
  final _controller = TextEditingController();
  FocusNode? _ownFocusNode;
  bool _splitting = false;
  String _lastText = '';

  /// Whether the arrow keys moved through the suggestions since the last
  /// edit. If not, Enter adds the typed text as is.
  bool _navigatedOptions = false;

  FocusNode get _focusNode =>
      widget.focusNode ?? (_ownFocusNode ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    _controller.dispose();
    _ownFocusNode?.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (_splitting || _controller.text == _lastText) return;
    _lastText = _controller.text;
    _navigatedOptions = false;
    final (finished, pending) = splitTagInput(_controller.text);
    if (finished.isEmpty && !_controller.text.contains(',')) return;
    _splitting = true;
    _lastText = pending;
    _controller.value = TextEditingValue(
      text: pending,
      selection: TextSelection.collapsed(offset: pending.length),
    );
    _splitting = false;
    _add(finished);
  }

  void _add(String raw) {
    final updated = addTags(widget.tags, raw);
    if (updated.length != widget.tags.length) widget.onChanged(updated);
  }

  void _remove(String tag) {
    widget.onChanged([...widget.tags]..remove(tag));
  }

  void _submit(String text, VoidCallback selectHighlighted) {
    if (text.trim().isEmpty) {
      widget.onSubmitEmpty?.call();
      return;
    }
    if (_navigatedOptions) {
      selectHighlighted();
    } else {
      _add(text);
      _controller.clear();
    }
    _navigatedOptions = false;
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        RawAutocomplete<String>(
          textEditingController: _controller,
          focusNode: _focusNode,
          optionsBuilder: (value) => tagSuggestions(
            widget.suggestions,
            value.text,
            current: widget.tags,
          ),
          onSelected: (tag) {
            _add(tag);
            _controller.clear();
            _navigatedOptions = false;
          },
          optionsViewBuilder: (context, onSelected, options) =>
              SuggestionList(options: options, onSelected: onSelected),
          fieldViewBuilder:
              (context, controller, focusNode, onFieldSubmitted) => Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (node, event) {
                  final key = event.logicalKey;
                  if (key == LogicalKeyboardKey.arrowDown ||
                      key == LogicalKeyboardKey.arrowUp) {
                    _navigatedOptions = true;
                  }
                  return KeyEventResult.ignored;
                },
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  enabled: widget.enabled,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: 'Tags',
                    hintText: 'Type a tag, then Enter or comma',
                    border: OutlineInputBorder(),
                  ),
                  // Keep focus after Enter so several tags can be typed.
                  onEditingComplete: () {},
                  onSubmitted: (text) => _submit(text, onFieldSubmitted),
                ),
              ),
        ),
        if (widget.tags.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final tag in widget.tags)
                InputChip(
                  label: Text(tag),
                  isEnabled: widget.enabled,
                  onDeleted: () => _remove(tag),
                  deleteButtonTooltipMessage: 'Remove $tag',
                ),
            ],
          ),
        ],
      ],
    );
  }
}
