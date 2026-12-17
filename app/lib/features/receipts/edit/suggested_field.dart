import 'package:material_ui/material_ui.dart';
import 'package:rxstash/ai/suggestions.dart';

/// [base] styled as holding a suggestion that awaits review: a tinted
/// fill and a coloured outline.
InputDecoration suggestedDecoration(
  BuildContext context,
  InputDecoration base,
) {
  final colors = Theme.of(context).colorScheme;
  return base.copyWith(
    filled: true,
    fillColor: colors.tertiaryContainer.withValues(alpha: 0.35),
    enabledBorder: OutlineInputBorder(
      borderSide: BorderSide(color: colors.tertiary, width: 1.5),
    ),
    focusedBorder: OutlineInputBorder(
      borderSide: BorderSide(color: colors.tertiary, width: 2),
    ),
  );
}

/// A form field, with a row under it while it holds a suggestion that
/// hasn't been reviewed: "Suggested — check it", plus accept and dismiss.
class SuggestedField extends StatelessWidget {
  const new({
    required this.field,
    required this.label,
    required this.child,
    required this.suggested,
    required this.onAccept,
    required this.onDismiss,
    this.source,
    super.key,
  });

  /// Field name, used in widget keys (`suggestion-<field>`).
  final String field;

  /// The field's label, for tooltips ("Accept suggested amount").
  final String label;
  final Widget child;

  /// Whether the field holds a suggestion to review.
  final bool suggested;
  final SuggestionSource? source;
  final VoidCallback onAccept;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    // Always a Column with the field first, so the field keeps its state
    // (and focus) when the suggestion row comes and goes.
    if (!suggested) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [child],
      );
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final lower = label.toLowerCase();
    final text = source == SuggestionSource.llm
        ? 'Suggested by local AI — check it'
        : 'Suggested — check it';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        child,
        Padding(
          key: Key('suggestion-$field'),
          padding: const EdgeInsets.only(left: 12, top: 2),
          child: Row(
            children: [
              ExcludeSemantics(
                child: Icon(
                  Icons.auto_awesome,
                  size: 16,
                  color: colors.tertiary,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Semantics(
                  label: '$label: $text',
                  excludeSemantics: true,
                  child: Text(
                    text,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.tertiary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              IconButton(
                key: Key('suggestion-accept-$field'),
                tooltip: 'Accept suggested $lower',
                visualDensity: VisualDensity.compact,
                iconSize: 20,
                color: colors.tertiary,
                icon: const Icon(Icons.check),
                onPressed: onAccept,
              ),
              IconButton(
                key: Key('suggestion-dismiss-$field'),
                tooltip: 'Dismiss suggested $lower',
                visualDensity: VisualDensity.compact,
                iconSize: 20,
                icon: const Icon(Icons.close),
                onPressed: onDismiss,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Where reading the receipt for suggestions has got to.
enum PrefillStatus {
  /// Not running (never started, or finished).
  idle,

  /// OCR and the fast parser are running.
  reading,

  /// Fast suggestions are in; the local AI is still working.
  refining,
}

/// A slim banner above the form about suggestions: what is happening
/// while the receipt is read, then how many fields to check, with
/// "Accept all". Deliberately static (no spinner): the user can type
/// meanwhile, and the text says when the local AI is still at work.
class PrefillBanner extends StatelessWidget {
  const new({
    required this.status,
    required this.pendingCount,
    required this.onAcceptAll,
    super.key,
  });

  final PrefillStatus status;
  final int pendingCount;
  final VoidCallback? onAcceptAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final busy = status != PrefillStatus.idle;
    if (!busy && pendingCount == 0) return const SizedBox.shrink();

    final String message;
    if (status == PrefillStatus.reading) {
      message = 'Reading receipt…';
    } else if (status == PrefillStatus.refining) {
      message = pendingCount == 0
          ? 'Local AI is still reading the receipt…'
          : 'Check the suggested fields. Local AI is still refining them…';
    } else {
      message = pendingCount == 1
          ? 'Check the suggested field before saving.'
          : 'Check the $pendingCount suggested fields before saving.';
    }

    return Container(
      key: const Key('prefill-banner'),
      decoration: BoxDecoration(
        color: colors.tertiaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: Icon(
                    busy ? Icons.document_scanner_outlined : Icons.auto_awesome,
                    size: 18,
                    color: colors.onTertiaryContainer,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Text(
                        message,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onTertiaryContainer,
                        ),
                      ),
                    ),
                  ),
                ),
                if (pendingCount > 1 && onAcceptAll != null)
                  TextButton(
                    key: const Key('prefill-accept-all'),
                    onPressed: onAcceptAll,
                    child: const Text('Accept all'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
