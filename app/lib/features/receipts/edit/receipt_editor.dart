import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxstash/ai/ai_settings.dart';
import 'package:rxstash/ai/suggestion_service.dart';
import 'package:rxstash/ai/suggestions.dart';
import 'package:rxstash/app/breakpoints.dart';
import 'package:rxstash/app/routes.dart';
import 'package:rxstash/data/duplicate_matcher.dart';
import 'package:rxstash/data/local/image_store.dart';
import 'package:rxstash/data/providers.dart';
import 'package:rxstash/domain/enums.dart';
import 'package:rxstash/domain/receipt.dart';
import 'package:rxstash/domain/receipt_validation.dart';
import 'package:rxstash/features/capture/capture_source.dart';
import 'package:rxstash/features/capture/new_receipt_draft.dart';
import 'package:rxstash/features/receipts/duplicates/duplicate_dialog.dart';
import 'package:rxstash/features/receipts/edit/ai_prefill.dart';
import 'package:rxstash/features/receipts/edit/money_input.dart';
import 'package:rxstash/features/receipts/edit/receipt_form_values.dart';
import 'package:rxstash/features/receipts/edit/service_date_field.dart';
import 'package:rxstash/features/receipts/edit/suggested_field.dart';
import 'package:rxstash/features/receipts/edit/suggestion_images.dart';
import 'package:rxstash/features/receipts/edit/suggestion_list.dart';
import 'package:rxstash/features/receipts/edit/suggestions.dart';
import 'package:rxstash/features/receipts/edit/tag_field.dart';
import 'package:rxstash/features/receipts/pages/page_strip.dart';
import 'package:rxstash/features/receipts/pages/receipt_pages.dart';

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

  /// The receipt's pages. For a saved receipt, page changes are written
  /// at once (like on the detail screen); for a new one they are kept
  /// here and saved with the receipt.
  late List<Attachment> _attachments;

  /// A new receipt whose files are already in the store (from a draft or
  /// added here), to delete if it is discarded.
  late bool _ownsFiles = widget.isNew && widget.draft != null;

  /// Pages are being added, removed or reordered.
  bool _pagesBusy = false;

  /// The duplicate check before saving is running.
  bool _checkingDuplicates = false;

  /// Receipts already shown as possible duplicates (after capture), so
  /// saving doesn't ask about them again.
  final Set<String> _acknowledgedDuplicates = {};

  /// Fields filled from on-device suggestions (#46), for a new receipt.
  final PrefillTracker _prefill = PrefillTracker();
  PrefillStatus _prefillStatus = PrefillStatus.idle;
  StreamSubscription<ReceiptSuggestions>? _prefillSub;
  SuggestionImages? _prefillImages;

  /// Set while a suggestion is written into a field, so the change isn't
  /// taken for the user's.
  bool _writingSuggestion = false;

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
    _attachments =
        original?.attachments ?? widget.draft?.attachments ?? const [];
    if (widget.isNew && _attachments.any((a) => a.phash != null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkCapture());
    }
    if (widget.isNew && _attachments.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _startPrefill());
    }
  }

  /// Reads the new receipt's pages in the background and fills the fields
  /// the user hasn't touched with suggestions (#46). The form stays usable
  /// meanwhile; nothing is saved until the user presses Save.
  Future<void> _startPrefill() async {
    if (!mounted) return;
    try {
      // So "off" is honoured even right after launch.
      await ref.read(aiSettingsProvider.future);
    } on Object catch (e) {
      debugPrint('AI settings unavailable: $e');
    }
    if (!mounted || _done) return;
    final SuggestionService service;
    try {
      service = ref.read(suggestionServiceProvider);
    } on Object catch (e) {
      debugPrint('Suggestions unavailable: $e');
      return;
    }
    if (!service.isEnabled) return;
    setState(() => _prefillStatus = PrefillStatus.reading);
    final images = await ref
        .read(suggestionImageSourceProvider)
        .prepare(_id, _attachments);
    if (!mounted || _done || images.paths.isEmpty) {
      await images.dispose();
      if (mounted) setState(() => _prefillStatus = PrefillStatus.idle);
      return;
    }
    _prefillImages = images;
    var emissions = 0;
    void finish() {
      _prefillImages = null;
      unawaited(images.dispose());
      if (mounted) setState(() => _prefillStatus = PrefillStatus.idle);
    }

    _prefillSub = service
        .suggestProgressively(images.paths)
        .listen(
          (suggestions) {
            emissions++;
            _applySuggestions(suggestions);
            if (!mounted) return;
            setState(() {
              _prefillStatus = emissions == 1 && service.hasSlowSuggesters
                  ? PrefillStatus.refining
                  : PrefillStatus.idle;
            });
          },
          onDone: finish,
          onError: (Object e) {
            debugPrint('Suggestions failed: $e');
            finish();
          },
          cancelOnError: true,
        );
  }

  /// The values [PrefillTracker] compares, from form [values].
  Map<String, Object?> _prefillValues(ReceiptFormValues values) => {
    PrefillFields.serviceDate: values.serviceDate,
    PrefillFields.provider: values.provider.trim(),
    PrefillFields.description: values.description.trim(),
    PrefillFields.amountCents: values.amountCents,
    PrefillFields.category: values.category,
  };

  /// [s] in the form's terms, leaving out values the form can't take
  /// (future dates, unknown or hidden categories, non-positive amounts).
  Map<String, ProposedValue> _proposals(ReceiptSuggestions s) {
    final out = <String, ProposedValue>{};
    if (s.serviceDate case final d?) {
      final date = DateTime.utc(d.value.year, d.value.month, d.value.day);
      if (!date.isAfter(todayAsServiceDate()) &&
          date.year >= firstServiceDate.year) {
        out[PrefillFields.serviceDate] = ProposedValue(date, d.source);
      }
    }
    for (final (field, suggestion) in [
      (PrefillFields.provider, s.provider),
      (PrefillFields.description, s.description),
    ]) {
      final text = suggestion?.value.trim() ?? '';
      if (text.isNotEmpty) {
        out[field] = ProposedValue(text, suggestion!.source);
      }
    }
    if (s.amountCents case final a? when a.value > 0) {
      out[PrefillFields.amountCents] = ProposedValue(a.value, a.source);
    }
    if (s.categoryId case final c?) {
      final visible = ref.read(categoryLookupProvider).visible;
      if (visible.any((cat) => cat.id == c.value)) {
        out[PrefillFields.category] = ProposedValue(c.value, c.source);
      }
    }
    return out;
  }

  void _applySuggestions(ReceiptSuggestions suggestions) {
    if (!mounted || _saving || _done) return;
    _prefill
        .offer(
          proposed: _proposals(suggestions),
          current: _prefillValues(_values),
          initial: _prefillValues(_initial),
          llmModelId: suggestions.llmModelId,
        )
        .forEach(_writeField);
    setState(() {});
  }

  /// Puts [value] (in [PrefillTracker] terms) into [field] without
  /// counting it as the user's edit.
  void _writeField(String field, Object? value) {
    _writingSuggestion = true;
    try {
      switch (field) {
        case PrefillFields.serviceDate:
          if (value is DateTime) {
            _serviceDate = value;
            _clearError(serviceDateField);
          }
        case PrefillFields.provider:
          _provider.text = value is String ? value : '';
        case PrefillFields.description:
          _description.text = value is String ? value : '';
        case PrefillFields.amountCents:
          _amount.text = value is int ? formatCentsForInput(value) : '';
        case PrefillFields.category:
          if (value is String) _category = value;
      }
    } finally {
      _writingSuggestion = false;
    }
  }

  void _acceptSuggestion(String field) =>
      setState(() => _prefill.accept(field));

  void _acceptAllSuggestions() => setState(_prefill.acceptAll);

  /// Puts back what [field] held before the suggestion.
  void _dismissSuggestion(String field) {
    final applied = _prefill.dismiss(field);
    if (applied != null) _writeField(field, applied.previous);
    setState(() {});
  }

  /// Right after capture, warns about receipts with a near-identical
  /// image (the other fields aren't filled in yet).
  Future<void> _checkCapture() async {
    if (!mounted) return;
    final probe = _values.toNewReceipt(
      id: _id,
      now: DateTime.now().toUtc(),
      attachments: _attachments,
    );
    final matches = await _findDuplicates(probe);
    if (matches.isEmpty || !mounted || _done) return;
    final choice = await showDuplicateDialog(
      context,
      matches,
      continueLabel: 'Continue',
      showCancel: false,
    );
    if (!mounted) return;
    _acknowledgedDuplicates.addAll(matches.map((m) => m.receipt.id));
    if (choice case OpenExisting(:final receiptId)) {
      await _openExisting(receiptId);
    }
  }

  Future<List<DuplicateMatch>> _findDuplicates(Receipt candidate) async {
    try {
      return await ref
          .read(receiptRepositoryProvider)
          .findDuplicateCandidates(candidate);
    } on Object catch (e) {
      debugPrint('Duplicate check failed: $e');
      return const [];
    }
  }

  /// Discards this new receipt (and its files) and opens [receiptId].
  Future<void> _openExisting(String receiptId) async {
    setState(() => _done = true);
    final store = _ownsFiles ? await ref.read(imageStoreProvider.future) : null;
    if (mounted) context.go(Routes.receiptDetail(receiptId));
    await store?.deleteReceiptFiles(_id);
  }

  Future<void> _deleteOwnFiles() async {
    if (!_ownsFiles) return;
    final store = await ref.read(imageStoreProvider.future);
    await store.deleteReceiptFiles(_id);
  }

  TextEditingController _textController(String text, String? field) {
    final controller = TextEditingController(text: text);
    var last = text;
    controller.addListener(() {
      if (controller.text == last) return;
      last = controller.text;
      setState(() {
        if (field == null) return;
        _clearError(field);
        if (!_writingSuggestion) _prefill.userEdited(field);
      });
    });
    return controller;
  }

  @override
  void dispose() {
    unawaited(_prefillSub?.cancel());
    unawaited(_prefillImages?.dispose());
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

  bool get _hasDraftFiles => _ownsFiles;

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
    if (_saving || _done || _pagesBusy) return;
    final values = _values;
    final original = widget.original;
    final candidate = original == null
        ? values
              .toNewReceipt(
                id: _id,
                now: DateTime.now().toUtc(),
                attachments: _attachments,
              )
              .copyWith(ai: _prefill.aiInfo(_prefillValues(values)))
        : values.applyTo(original).copyWith(attachments: _attachments);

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
      _errors = const {};
      _otherErrors = const [];
    });
    if (original == null && !await _confirmNotDuplicate(candidate)) return;
    if (!mounted) return;
    setState(() => _saving = true);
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

  /// Warns about receipts that [candidate] may duplicate (#56). Returns
  /// whether to go on saving.
  Future<bool> _confirmNotDuplicate(Receipt candidate) async {
    if (_checkingDuplicates) return false;
    _checkingDuplicates = true;
    try {
      final matches = [
        for (final m in await _findDuplicates(candidate))
          if (!_acknowledgedDuplicates.contains(m.receipt.id)) m,
      ];
      if (matches.isEmpty) return true;
      if (!mounted) return false;
      final choice = await showDuplicateDialog(context, matches);
      switch (choice) {
        case SaveAnyway():
          return true;
        case OpenExisting(:final receiptId):
          if (mounted) await _openExisting(receiptId);
          return false;
        case CancelSave():
          return false;
      }
    } finally {
      _checkingDuplicates = false;
    }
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
    await _deleteOwnFiles();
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

  Future<void> _changePages(
    Future<void> Function(ReceiptPages pages) action,
  ) async {
    if (_pagesBusy) return;
    setState(() => _pagesBusy = true);
    try {
      await action(await ReceiptPages.of(ref));
    } on Object catch (e) {
      debugPrint('Page change failed: $e');
      if (mounted) showPagesMessage(context, 'Couldn’t change the pages.');
    } finally {
      if (mounted) setState(() => _pagesBusy = false);
    }
  }

  Future<void> _addPages() async {
    final files = await pickPages(context, ref.read(captureSourceProvider));
    if (files.isNotEmpty && mounted) await _addFiles(files);
  }

  Future<void> _addFiles(List<CapturedFile> files) =>
      _changePages((pages) async {
        final List<Attachment> added;
        if (widget.isNew) {
          _ownsFiles = true;
          added = await pages.storeFiles(_id, files);
        } else {
          added = await pages.addToReceipt(_id, files);
        }
        if (mounted) setState(() => _attachments = [..._attachments, ...added]);
      });

  Future<void> _removePage(Attachment attachment) async {
    final number = _attachments.indexOf(attachment) + 1;
    final confirmed = await confirmRemovePage(
      context,
      number: number,
      saved: !widget.isNew,
    );
    if (!confirmed || !mounted) return;
    await _changePages((pages) async {
      if (!widget.isNew) {
        await pages.repository.removeAttachment(_id, attachment.file);
      }
      if (mounted) {
        setState(
          () => _attachments = [
            for (final a in _attachments)
              if (a.file != attachment.file) a,
          ],
        );
      }
      // Only once the page is gone from the receipt.
      await pages.deleteFiles(_id, [attachment]);
    });
  }

  Future<void> _reorderPages(List<Attachment> ordered) async {
    final previous = _attachments;
    setState(() => _attachments = ordered);
    if (widget.isNew) return;
    await _changePages((pages) async {
      try {
        await pages.repository.reorderAttachments(_id, [
          for (final a in ordered) a.file,
        ]);
      } on Object {
        if (mounted) setState(() => _attachments = previous);
        rethrow;
      }
    });
  }

  Widget _buildForm(BuildContext context) {
    final attachments = _attachments;
    final tagSuggestions =
        ref.watch(knownTagsProvider).value ?? const <String>[];
    final knownProviders =
        ref.watch(knownProvidersProvider).value ?? const <String>[];
    final enabled = !_saving;

    InputDecoration decorate(String field, InputDecoration base) =>
        _prefill.isPending(field) ? suggestedDecoration(context, base) : base;
    Widget suggested(String field, String label, Widget child) =>
        SuggestedField(
          field: field,
          label: label,
          suggested: _prefill.isPending(field) && enabled,
          source: _prefill.appliedTo(field)?.source,
          onAccept: () => _acceptSuggestion(field),
          onDismiss: () => _dismissSuggestion(field),
          child: child,
        );

    final dateInput = suggested(
      PrefillFields.serviceDate,
      'Service date',
      ServiceDateField(
        value: _serviceDate,
        errorText: _errors[serviceDateField],
        enabled: enabled,
        decorate: (base) => decorate(PrefillFields.serviceDate, base),
        onChanged: (date) => setState(() {
          _serviceDate = date;
          _clearError(serviceDateField);
          _prefill.userEdited(PrefillFields.serviceDate);
        }),
      ),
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
      decoration: decorate(
        PrefillFields.amountCents,
        InputDecoration(
          labelText: 'Amount',
          hintText: '0.00',
          prefixText: r'$ ',
          border: const OutlineInputBorder(),
          errorText: _errors[amountField],
        ),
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
            decoration: decorate(
              PrefillFields.provider,
              InputDecoration(
                labelText: 'Provider',
                hintText: 'Pharmacy, clinic, doctor…',
                border: const OutlineInputBorder(),
                errorText: _errors[providerField],
              ),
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
      decoration: decorate(
        PrefillFields.description,
        InputDecoration(
          labelText: 'Description',
          hintText: 'What it was for',
          border: const OutlineInputBorder(),
          errorText: _errors[descriptionField],
        ),
      ),
    );
    final categoryInput = DropdownButtonFormField<String>(
      key: const Key('receipt-category'),
      initialValue: _category,
      isExpanded: true,
      decoration: decorate(
        PrefillFields.category,
        const InputDecoration(
          labelText: 'Category',
          border: OutlineInputBorder(),
        ),
      ),
      items: [
        for (final c in ref.watch(categoryLookupProvider).choicesFor(_category))
          DropdownMenuItem(value: c.id, child: Text(c.label)),
      ],
      onChanged: enabled
          ? (c) => setState(() {
              _category = c ?? _category;
              _prefill.userEdited(PrefillFields.category);
            })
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
                    PageStrip(
                      receiptId: _id,
                      attachments: attachments,
                      enabled: enabled && !_pagesBusy,
                      onAdd: _addPages,
                      onDrop: _addFiles,
                      onRemove: _removePage,
                      onReorder: _reorderPages,
                    ),
                    const SizedBox(height: 16),
                    if (_prefillStatus != PrefillStatus.idle ||
                        _prefill.pending.isNotEmpty) ...[
                      PrefillBanner(
                        status: _prefillStatus,
                        pendingCount: _prefill.pending.length,
                        onAcceptAll: enabled ? _acceptAllSuggestions : null,
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (_otherErrors.isNotEmpty) ...[
                      _ErrorBanner(messages: _otherErrors),
                      const SizedBox(height: 16),
                    ],
                    pair(
                      dateInput,
                      suggested(
                        PrefillFields.amountCents,
                        'Amount',
                        amountInput,
                      ),
                    ),
                    const SizedBox(height: 16),
                    pair(
                      suggested(
                        PrefillFields.provider,
                        'Provider',
                        providerInput,
                      ),
                      suggested(
                        PrefillFields.description,
                        'Description',
                        descriptionInput,
                      ),
                    ),
                    const SizedBox(height: 16),
                    pair(
                      suggested(
                        PrefillFields.category,
                        'Category',
                        categoryInput,
                      ),
                      paymentInput,
                    ),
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
