import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/app/breakpoints.dart';
import 'package:rxstash/app/routes.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/receipt_validation.dart';
import 'package:rxstash/features/capture/new_receipt_draft.dart';
import 'package:rxstash/features/receipts/edit/attachment_strip.dart';
import 'package:rxstash/features/receipts/edit/money_input.dart';
import 'package:rxstash/features/receipts/edit/receipt_form_values.dart';
import 'package:rxstash/features/receipts/edit/service_date_field.dart';
import 'package:rxstash/features/receipts/edit/suggestion_list.dart';
import 'package:rxstash/features/receipts/edit/suggestions.dart';
import 'package:rxstash/features/receipts/edit/tag_field.dart';

/// Widest the form gets on large windows.
const double maxFormWidth = 720;

/// Form width from which fields are laid out in pairs (wide windows only).
const double twoColumnMinWidth = 560;

/// The receipt form. With an [original] it edits that receipt; otherwise
/// it creates a new one, holding the files of [draft] if given.
class ReceiptEditor extends ConsumerStatefulWidget {
  const new({this.original, this.draft, super.key});

  /// The receipt being edited, or null for a new one.
  final Receipt? original;

  /// Files captured for a new receipt.
  final NewReceiptDraft? draft;

  bool get isNew => original == null;

  @override
  ConsumerState<ReceiptEditor> createState() => _ReceiptEditorState();
}

class _ReceiptEditorState extends ConsumerState<ReceiptEditor> {
  late final String _id =
      widget.original?.id ?? widget.draft?.receiptId ?? newId();
  late final ReceiptFormValues _initial;

  late DateTime _serviceDate;
  late String _category;
  late PaymentMethod _paymentMethod;
  late List<String> _tags;
  late final TextEditingController _provider;
  late final TextEditingController _description;
  late final TextEditingController _amount;
  late final TextEditingController _notes;
  final _amountFocus = FocusNode(debugLabel: 'amount');
  final _descriptionFocus = FocusNode(debugLabel: 'description');
  final _providerFocus = FocusNode(debugLabel: 'provider');

  /// Errors shown under fields, by [ValidationError.field].
  Map<String, String> _errors = const {};

  /// Errors about fields this form doesn't show (e.g. reimbursement).
  List<String> _otherErrors = const [];
  bool _saving = false;

  /// Set once saved or discarded, so leaving needs no confirmation.
  bool _done = false;

  @override
  void initState() {
    super.initState();
    final original = widget.original;
    _initial = original == null
        ? ReceiptFormValues(serviceDate: todayAsServiceDate())
        : ReceiptFormValues.fromReceipt(original);
    _serviceDate = _initial.serviceDate;
    _category = _initial.category;
    _paymentMethod = _initial.paymentMethod;
    _tags = _initial.tags;
    _provider = _textController(_initial.provider, providerField);
    _description = _textController(_initial.description, descriptionField);
    _amount = _textController(_initial.amountText, amountField);
    _notes = _textController(_initial.notes, null);
    _amountFocus.addListener(_reformatAmount);
  }

  TextEditingController _textController(String text, String? field) {
    final controller = TextEditingController(text: text);
    var last = text;
    controller.addListener(() {
      if (controller.text == last) return;
      last = controller.text;
      setState(() {
        if (field != null) _clearError(field);
      });
    });
    return controller;
  }

  @override
  void dispose() {
    _provider.dispose();
    _description.dispose();
    _amount.dispose();
    _notes.dispose();
    _amountFocus.dispose();
    _descriptionFocus.dispose();
    _providerFocus.dispose();
    super.dispose();
  }

  ReceiptFormValues get _values => ReceiptFormValues(
    serviceDate: _serviceDate,
    provider: _provider.text,
    description: _description.text,
    category: _category,
    amountText: _amount.text,
    paymentMethod: _paymentMethod,
    tags: _tags,
    notes: _notes.text,
  );

  bool get _hasDraftFiles => widget.isNew && widget.draft != null;

  bool get _needsConfirmToLeave =>
      !_done && (_hasDraftFiles || _values != _initial);

  void _clearError(String field) {
    if (!_errors.containsKey(field)) return;
    _errors = {..._errors}..remove(field);
  }

  /// Shows the amount as `1,234.50` once the user leaves the field.
  void _reformatAmount() {
    if (_amountFocus.hasFocus) return;
    final cents = parseDollarsToCents(_amount.text);
    if (cents == null) return;
    final formatted = formatCentsForInput(cents);
    if (formatted != _amount.text) _amount.text = formatted;
  }

  Future<void> _save() async {
    if (_saving || _done) return;
    final values = _values;
    final original = widget.original;
    final candidate = original == null
        ? values.toNewReceipt(
            id: _id,
            now: DateTime.now().toUtc(),
            attachments: widget.draft?.attachments ?? const [],
          )
        : values.applyTo(original);

    final errors = validateForm(values, candidate);
    if (errors.isNotEmpty) {
      setState(() {
        _errors = {
          for (final e in errors)
            if (formFields.contains(e.field)) e.field: e.message,
        };
        _otherErrors = [
          for (final e in errors)
            if (!formFields.contains(e.field)) e.message,
        ];
      });
      return;
    }

    setState(() {
      _saving = true;
      _errors = const {};
      _otherErrors = const [];
    });
    try {
      await ref.read(receiptRepositoryProvider).save(candidate);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Couldn’t save: $error')));
      return;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _done = true;
    });
    context.go(Routes.receiptDetail(candidate.id));
  }

  /// Asks before throwing work away; deletes a draft's files when a new
  /// receipt is discarded. Returns whether the form may close.
  Future<bool> _confirmLeave() async {
    if (!_needsConfirmToLeave) return true;
    final isNew = widget.isNew;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isNew ? 'Discard this receipt?' : 'Discard changes?'),
        content: Text(
          _hasDraftFiles
              ? 'The receipt and its captured files will be deleted.'
              : isNew
              ? 'What you entered won’t be saved.'
              : 'Your changes won’t be saved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (discard != true || !mounted) return false;
    if (_hasDraftFiles) {
      final store = await ref.read(imageStoreProvider.future);
      await store.deleteReceiptFiles(widget.draft!.receiptId);
    }
    if (!mounted) return false;
    setState(() => _done = true);
    return true;
  }

  Future<void> _cancel() async {
    if (_saving) return;
    if (await _confirmLeave() && mounted) _leave();
  }

  void _leave() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      // Navigator.pop is not blocked by PopScope, unlike maybePop.
      router.pop();
    } else {
      router.go(widget.isNew ? Routes.receipts : Routes.receiptDetail(_id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.isNew ? 'New receipt' : 'Edit receipt';
    return PopScope<Object?>(
      canPop: !_needsConfirmToLeave,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || _saving) return;
        if (await _confirmLeave() && mounted) _leave();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
          const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _save,
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: AppBar(
              leading: IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Cancel',
                onPressed: _cancel,
              ),
              title: Text(title),
              actions: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _saving
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox.square(
                            dimension: 24,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : TextButton(
                          key: const Key('receipt-save-action'),
                          onPressed: _save,
                          child: const Text('Save'),
                        ),
                ),
              ],
            ),
            body: SafeArea(child: _buildForm(context)),
          ),
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final attachments =
        widget.original?.attachments ??
        widget.draft?.attachments ??
        const <Attachment>[];
    final tagSuggestions =
        ref.watch(knownTagsProvider).value ?? const <String>[];
    final knownProviders =
        ref.watch(knownProvidersProvider).value ?? const <String>[];
    final enabled = !_saving;

    final dateInput = ServiceDateField(
      value: _serviceDate,
      errorText: _errors[serviceDateField],
      enabled: enabled,
      onChanged: (date) => setState(() {
        _serviceDate = date;
        _clearError(serviceDateField);
      }),
    );
    final amountInput = TextField(
      key: const Key('receipt-amount'),
      controller: _amount,
      focusNode: _amountFocus,
      enabled: enabled,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textInputAction: TextInputAction.next,
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'[0-9.,$ ]')),
      ],
      decoration: InputDecoration(
        labelText: 'Amount',
        hintText: '0.00',
        prefixText: r'$ ',
        border: const OutlineInputBorder(),
        errorText: _errors[amountField],
      ),
    );
    final providerInput = RawAutocomplete<String>(
      textEditingController: _provider,
      focusNode: _providerFocus,
      optionsBuilder: (value) =>
          providerSuggestions(knownProviders, value.text),
      optionsViewBuilder: (context, onSelected, options) =>
          SuggestionList(options: options, onSelected: onSelected),
      onSelected: (_) => _descriptionFocus.requestFocus(),
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) =>
          TextField(
            key: const Key('receipt-provider'),
            controller: controller,
            focusNode: focusNode,
            enabled: enabled,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: 'Provider',
              hintText: 'Pharmacy, clinic, doctor…',
              border: const OutlineInputBorder(),
              errorText: _errors[providerField],
            ),
            onEditingComplete: () {
              onFieldSubmitted();
              _descriptionFocus.requestFocus();
            },
          ),
    );
    final descriptionInput = TextField(
      key: const Key('receipt-description'),
      controller: _description,
      focusNode: _descriptionFocus,
      enabled: enabled,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: 'Description',
        hintText: 'What it was for',
        border: const OutlineInputBorder(),
        errorText: _errors[descriptionField],
      ),
    );
    final categoryInput = DropdownButtonFormField<String>(
      key: const Key('receipt-category'),
      initialValue: _category,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Category',
        border: OutlineInputBorder(),
      ),
      items: [
        for (final c in ref.watch(categoryLookupProvider).choicesFor(_category))
          DropdownMenuItem(value: c.id, child: Text(c.label)),
      ],
      onChanged: enabled
          ? (c) => setState(() => _category = c ?? _category)
          : null,
    );
    final paymentInput = DropdownButtonFormField<PaymentMethod>(
      key: const Key('receipt-payment'),
      initialValue: _paymentMethod,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Paid with',
        border: OutlineInputBorder(),
      ),
      items: [
        for (final m in PaymentMethod.values)
          DropdownMenuItem(value: m, child: Text(m.label)),
      ],
      onChanged: enabled
          ? (m) => setState(() => _paymentMethod = m ?? _paymentMethod)
          : null,
    );
    final notesInput = TextField(
      key: const Key('receipt-notes'),
      controller: _notes,
      enabled: enabled,
      keyboardType: TextInputType.multiline,
      textCapitalization: TextCapitalization.sentences,
      minLines: 3,
      maxLines: 8,
      decoration: const InputDecoration(
        labelText: 'Notes',
        alignLabelWithHint: true,
        border: OutlineInputBorder(),
      ),
    );
    final tagInput = TagField(
      key: const Key('receipt-tags'),
      tags: _tags,
      suggestions: tagSuggestions,
      enabled: enabled,
      onChanged: (tags) => setState(() => _tags = tags),
      onSubmitEmpty: _save,
    );
    final saveButton = FilledButton.icon(
      key: const Key('receipt-save'),
      onPressed: _saving ? null : _save,
      icon: const Icon(Icons.check),
      label: Text(_saving ? 'Saving…' : 'Save receipt'),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final twoColumns =
            Breakpoints.isWide(context) &&
            constraints.maxWidth >= twoColumnMinWidth;

        Widget pair(Widget a, Widget b) => twoColumns
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: a),
                  const SizedBox(width: 16),
                  Expanded(child: b),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [a, const SizedBox(height: 16), b],
              );

        return FocusTraversalGroup(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: maxFormWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (attachments.isNotEmpty) ...[
                      AttachmentStrip(receiptId: _id, attachments: attachments),
                      const SizedBox(height: 16),
                    ],
                    if (_otherErrors.isNotEmpty) ...[
                      _ErrorBanner(messages: _otherErrors),
                      const SizedBox(height: 16),
                    ],
                    pair(dateInput, amountInput),
                    const SizedBox(height: 16),
                    pair(providerInput, descriptionInput),
                    const SizedBox(height: 16),
                    pair(categoryInput, paymentInput),
                    const SizedBox(height: 16),
                    notesInput,
                    const SizedBox(height: 16),
                    tagInput,
                    const SizedBox(height: 24),
                    Align(
                      alignment: twoColumns
                          ? Alignment.centerRight
                          : Alignment.center,
                      child: twoColumns
                          ? saveButton
                          : SizedBox(width: double.infinity, child: saveButton),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const new({required this.messages});

  final List<String> messages;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final message in messages)
            Text(message, style: TextStyle(color: colors.onErrorContainer)),
        ],
      ),
    );
  }
}
