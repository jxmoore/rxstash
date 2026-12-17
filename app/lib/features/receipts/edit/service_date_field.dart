import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/features/receipts/edit/receipt_form_values.dart';

/// Earliest service date the picker offers.
final DateTime firstServiceDate = DateTime(2000);

/// Shows the service date and opens a date picker on tap, Enter or Space.
/// Future dates can't be picked.
class ServiceDateField extends StatelessWidget {
  const new({
    required this.value,
    required this.onChanged,
    this.errorText,
    this.focusNode,
    this.enabled = true,
    this.decorate,
    super.key,
  });

  /// The date, as a UTC midnight.
  final DateTime value;

  /// Called with the picked date as a UTC midnight.
  final ValueChanged<DateTime> onChanged;
  final String? errorText;
  final FocusNode? focusNode;
  final bool enabled;

  /// Restyles the field's decoration (e.g. as a suggestion).
  final InputDecoration Function(InputDecoration base)? decorate;

  Future<void> _pick(BuildContext context) async {
    final today = todayAsServiceDate();
    final last = DateTime(today.year, today.month, today.day);
    var initial = DateTime(value.year, value.month, value.day);
    if (initial.isAfter(last)) initial = last;
    if (initial.isBefore(firstServiceDate)) initial = firstServiceDate;

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: firstServiceDate,
      lastDate: last,
      helpText: 'Service date',
    );
    if (picked != null) {
      onChanged(DateTime.utc(picked.year, picked.month, picked.day));
    }
  }

  InputDecoration get _decoration {
    final base = InputDecoration(
      labelText: 'Service date',
      border: const OutlineInputBorder(),
      errorText: errorText,
      enabled: enabled,
      suffixIcon: const Icon(Icons.calendar_today_outlined),
    );
    return decorate?.call(base) ?? base;
  }

  @override
  Widget build(BuildContext context) {
    final text = DateFormat.yMMMd().format(value);
    return Semantics(
      button: true,
      label: 'Service date, $text',
      excludeSemantics: true,
      child: InkWell(
        focusNode: focusNode,
        onTap: enabled ? () => _pick(context) : null,
        borderRadius: BorderRadius.circular(4),
        child: InputDecorator(decoration: _decoration, child: Text(text)),
      ),
    );
  }
}
