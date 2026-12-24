import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:form_engine/form_engine.dart' as engine;
import 'package:go_router/go_router.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/l10n/tool_strings.dart';
import 'package:pdf_craft/models/fillable_field.dart';
import 'package:pdf_craft/models/request/fill_flatten.dart';
import 'package:pdf_craft/models/request/get_form_fields.dart';
import 'package:pdf_craft/pages/annotate/signature_sheet.dart';
import 'package:pdf_craft/routes.dart';
import 'package:pdf_craft/services/forms/autofill_profile.dart';
import 'package:pdf_craft/services/forms/profile_matcher.dart';
import 'package:pdf_craft/singletons/ads_singleton.dart';
import 'package:pdf_craft/singletons/notification_service.dart';
import 'package:pdf_craft/state/pdf-state/pdf_bloc.dart';
import 'package:pdf_craft/theme/app_spacing.dart';
import 'package:pdf_craft/utils/http_states.dart';
import 'package:pdf_craft/utils/image_fit.dart';
import 'package:pdf_craft/utils/tool_result_handler.dart';
import 'package:pdf_craft/utils/tool_view_mixin.dart';
import 'package:pdf_craft/widgets/tool_error_state.dart';
import 'package:pdf_craft/widgets/tool_pane.dart';

/// Fills an existing PDF form on the phone.
///
/// Mobile readers mostly ignore a form's scripts, so formats, calculations, conditions and
/// required fields did nothing for someone filling on Android. Here each field gets the input
/// it needs (number pad, date picker, choices, signature pad), totals compute live, fields
/// appear and disappear with the answers they depend on, and required fields are checked before
/// the file is written. The result can stay fillable or be flattened.
class FillFormView extends StatefulWidget {
  final File file;
  const FillFormView({super.key, required this.file});

  @override
  State<FillFormView> createState() => _FillFormViewState();
}

class _FillFormViewState extends State<FillFormView> with ToolResultHandler, ToolViewMixin {
  List<FillableField>? _fields;
  bool _loadFailed = false;
  engine.FormRuntime? _runtime;
  final Map<String, String> _values = {};

  /// What each field held in the PDF; only fields that differ from it are sent back.
  final Map<String, String> _initial = {};
  final Map<String, ProfileMatch?> _matches = {};
  final Map<String, Uint8List> _signatures = {};
  final Map<String, TextEditingController> _text = {};
  final Map<String, GlobalKey> _keys = {};
  final _outName = TextEditingController();
  bool _flatten = true;
  bool _showErrors = false;

  @override
  void initState() {
    super.initState();
    AdsSingleton().dispatch(LoadInterstitialAd());
    resetToolState([HttpStates.fillFormFields, HttpStates.fillFlatten]);
    AutofillProfile().load();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadFields());
  }

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    _outName.dispose();
    super.dispose();
  }

  Future<void> _loadFields() async {
    setState(() => _loadFailed = false);
    final upload = await readForUpload(widget.file);
    if (upload == null || !mounted) return;
    runTool((token) => GetFormFieldsEvent(
        getFormFields: GetFormFields(file: upload),
        stateKey: HttpStates.fillFormFields,
        cancelToken: token));
  }

  void _onFieldsLoaded(List raw) {
    final fields = raw
        .whereType<Map>()
        .map((e) => FillableField.fromJson(e.cast<String, dynamic>()))
        .where((f) => f.name.isNotEmpty && f.kind != FillKind.button)
        .toList()
      ..sort(FillableField.readingOrder);
    for (final f in fields) {
      _values[f.name] = f.kind == FillKind.checkbox && f.initialValue.isEmpty ? 'Off' : f.initialValue;
      _initial[f.name] = _values[f.name]!;
      _matches[f.name] = ProfileMatcher.match(f.name, f.tooltip);
      _keys[f.name] = GlobalKey();
      if (f.isTyped || f.kind == FillKind.date || (f.kind == FillKind.dropdown && f.editable)) {
        _text[f.name] = TextEditingController(text: f.initialValue);
      }
    }
    setState(() {
      _fields = fields;
      _runtime = engine.FormRuntime(engine.FormSchema(fields: [for (final f in fields) f.toEngine()]));
    });
  }

  Map<String, String> get _computed => _runtime?.applyCalculations(_values) ?? _values;

  void _set(String name, String value) => setState(() => _values[name] = value);

  // ── Autofill ──────────────────────────────────────────────────────────────────

  /// Fills empty visible fields that match the profile. Never overwrites what the user typed.
  void _fillFromProfile() {
    final profile = AutofillProfile().values;
    var filled = 0;
    for (final f in _visibleFields(_computed)) {
      if (f.readOnly || f.isCalculated) continue;
      if ((_values[f.name] ?? '').isNotEmpty) continue;
      if (!f.isTyped && f.kind != FillKind.date) continue;
      final match = _matches[f.name];
      if (match == null) continue;
      var value = ProfileMatcher.valueFor(match, profile);
      if (value == null) continue;
      if (f.kind == FillKind.date) {
        final dob = DateMask.parse(value, 'dd/mm/yyyy');
        if (dob == null) continue;
        value = DateMask.format(dob, f.dateFormat);
      }
      if (f.maxLength != null && value.length > f.maxLength!) continue;
      _values[f.name] = value;
      _text[f.name]?.text = value;
      filled++;
    }
    setState(() {});
    NotificationService.showSnackbar(
      text: filled == 0 ? L10n.current.fillProfileNothing : L10n.current.fillProfileFilled(filled),
      kind: filled == 0 ? SnackKind.info : SnackKind.success,
    );
  }

  // ── Save ──────────────────────────────────────────────────────────────────────

  Future<void> _save() async {
    final runtime = _runtime;
    if (runtime == null) return;
    final values = _computed;
    final issues = runtime.validate(values);
    final visible = _visibleFields(values);
    final unsigned = visible.where(_needsSignature);
    if (issues.isNotEmpty || unsigned.isNotEmpty) {
      setState(() => _showErrors = true);
      final first = issues.isNotEmpty ? issues.first.fieldId : unsigned.first.name;
      final ctx = _keys[first]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 300), alignment: 0.2);
      }
      NotificationService.showSnackbar(
          text: L10n.current.fillFixFields(issues.length + unsigned.length), kind: SnackKind.warning);
      return;
    }
    final upload = await readForUpload(widget.file);
    if (upload == null || !mounted) return;
    final name = _outName.text.trim();
    // Untouched fields are left as the PDF has them, and a hidden field keeps its original value:
    // an answer to a question that no longer applies must not end up on the page.
    runTool((token) => FillFlattenEvent(
          cancelToken: token,
          fillFlatten: FillFlatten(
            outFileName: name.isEmpty ? null : name,
            values: {
              for (final f in visible)
                if (f.kind != FillKind.signature && (values[f.name] ?? '') != _initial[f.name])
                  f.name: values[f.name] ?? '',
            },
            signatures: Map.of(_signatures),
            flatten: _flatten,
            file: upload,
          ),
        ));
  }

  List<FillableField> _visibleFields(Map<String, String> values) {
    final visible = _runtime?.visibleFields(values).map((f) => f.id).toSet() ?? const <String>{};
    return [for (final f in _fields ?? const <FillableField>[]) if (visible.contains(f.name)) f];
  }

  bool _needsSignature(FillableField f) =>
      f.kind == FillKind.signature && f.required && !f.readOnly && !_signatures.containsKey(f.name);

  String? _errorFor(FillableField f, Map<String, engine.ValidationIssue> issues, AppLocalizations l) {
    if (!_showErrors) return null;
    if (f.kind == FillKind.signature) return _needsSignature(f) ? l.fillErrRequired : null;
    final issue = issues[f.name];
    if (issue == null) return null;
    return switch (issue.problem) {
      engine.ValidationProblem.required => l.fillErrRequired,
      engine.ValidationProblem.tooShort => l.fillErrTooShort(issue.limit as int),
      engine.ValidationProblem.tooLong => l.fillErrTooLong(issue.limit as int),
      engine.ValidationProblem.notANumber => l.fillErrNumber,
      engine.ValidationProblem.notAnEmail => l.fillErrEmail,
      engine.ValidationProblem.belowMinimum => l.fillErrMin('${issue.limit}'),
      engine.ValidationProblem.aboveMaximum => l.fillErrMax('${issue.limit}'),
      engine.ValidationProblem.pattern => l.fillErrFormat,
    };
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(ToolStrings.name(context, 'fill-pdf')),
        actions: [
          if (_fields?.isNotEmpty == true)
            IconButton(
              tooltip: l.fillFromProfile,
              icon: const Icon(Icons.person_pin_outlined),
              onPressed: _onProfileTap,
            ),
        ],
      ),
      body: ToolPane(
        child: BlocConsumer<PdfBloc, PdfState>(
          listenWhen: (p, c) =>
              p.httpStates[HttpStates.fillFormFields] != c.httpStates[HttpStates.fillFormFields] ||
              p.httpStates[HttpStates.fillFlatten] != c.httpStates[HttpStates.fillFlatten],
          buildWhen: (p, c) => p.httpStates[HttpStates.fillFlatten] != c.httpStates[HttpStates.fillFlatten],
          listener: (context, state) {
            final load = state.httpStates[HttpStates.fillFormFields];
            if (load?.done == true && _fields == null) {
              final raw = load?.extras?['fields'];
              _onFieldsLoaded(raw is List ? raw : const []);
              resetToolState([HttpStates.fillFormFields]);
            } else if (load?.error != null && _fields == null) {
              setState(() => _loadFailed = true);
              resetToolState([HttpStates.fillFormFields]);
            }
            final fill = state.httpStates[HttpStates.fillFlatten];
            if (fill?.done == true || fill?.error != null) {
              handleToolState(fill, successMessage: l.toolDone);
              resetToolState([HttpStates.fillFlatten]);
            }
          },
          builder: (context, state) => Stack(children: [
            _body(context),
            processingOverlay(state.httpStates[HttpStates.fillFlatten], label: l.fillSaving),
          ]),
        ),
      ),
    );
  }

  Future<void> _onProfileTap() async {
    if (AutofillProfile().isEmpty) {
      await GoRouter.of(context).pushNamed(AppRoutes.autofillProfileRoute.name);
      if (!mounted || AutofillProfile().isEmpty) return;
    }
    _fillFromProfile();
  }

  Widget _body(BuildContext context) {
    final l = L10n.of(context);
    if (_loadFailed) return ToolErrorState(message: l.fillLoadFailed, onRetry: _loadFields);
    final fields = _fields;
    if (fields == null) return const Center(child: CircularProgressIndicator());
    if (fields.isEmpty) return _noFields(context);

    final values = _computed;
    final visible = _visibleFields(values);
    // Validated once per build, not once per field.
    final issues = <String, engine.ValidationIssue>{
      if (_showErrors)
        for (final i in _runtime!.validate(values).reversed) i.fieldId: i,
    };
    final required = visible.where((f) => f.required && !f.readOnly).toList();
    final done = required
        .where((f) => f.kind == FillKind.signature
            ? _signatures.containsKey(f.name)
            : (values[f.name] ?? '').trim().isNotEmpty && values[f.name] != 'Off')
        .length;

    final children = <Widget>[];
    int? page;
    for (final f in visible) {
      if (f.page != page && fields.map((x) => x.page).toSet().length > 1) {
        page = f.page;
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
          child: Text(l.fillPageHeader((f.page ?? 0) + 1),
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700)),
        ));
      }
      children.add(KeyedSubtree(
        key: _keys[f.name],
        child: Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: _fieldInput(context, f, values, issues),
        ),
      ));
    }

    return Column(children: [
      if (required.isNotEmpty) _progress(context, done, required.length),
      Expanded(
        // Every field is built, not lazily: "scroll to the first error" needs the field's context
        // even when it is far off screen.
        child: AutofillGroup(
          child: SingleChildScrollView(
            padding: AppSpacing.screenPadding,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ...children,
              const Divider(height: 24),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _flatten,
                title: Text(l.fillFlattenTitle),
                subtitle: Text(_flatten ? l.fillFlattenOn : l.fillFlattenOff),
                onChanged: (v) => setState(() => _flatten = v),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _outName,
                decoration: InputDecoration(
                    labelText: l.outputFileNameOptional, border: const OutlineInputBorder()),
              ),
              const SizedBox(height: 80),
            ]),
          ),
        ),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              icon: const Icon(Icons.save_alt_outlined),
              label: Text(l.fillSave),
              onPressed: _save,
            ),
          ),
        ),
      ),
    ]);
  }

  Widget _progress(BuildContext context, int done, int total) {
    final theme = Theme.of(context);
    final l = L10n.of(context);
    return Container(
      width: double.infinity,
      color: theme.colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(done == total ? l.fillRequiredDone : l.fillRequiredLeft(total - done, total),
            style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        LinearProgressIndicator(value: total == 0 ? 1 : done / total, minHeight: 4),
      ]),
    );
  }

  Widget _noFields(BuildContext context) {
    final l = L10n.of(context);
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: AppSpacing.screenPadding,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.ballot_outlined, size: 48, color: theme.colorScheme.primary),
          const SizedBox(height: 12),
          Text(l.fillNoFields, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(l.fillNoFieldsBody,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 16),
          FilledButton.icon(
            icon: const Icon(Icons.dynamic_form_outlined),
            label: Text(ToolStrings.name(context, 'fill-form')),
            onPressed: () => GoRouter.of(context).pushReplacementNamed(
              AppRoutes.formPdfRoute.name,
              extra: {'files': <File>[widget.file]},
            ),
          ),
        ]),
      ),
    );
  }

  Widget _fieldInput(BuildContext context, FillableField f, Map<String, String> values,
      Map<String, engine.ValidationIssue> issues) {
    final l = L10n.of(context);
    final theme = Theme.of(context);
    final error = _errorFor(f, issues, l);
    final label = f.required ? '${f.label} *' : f.label;
    final enabled = !f.readOnly && !f.isCalculated;

    switch (f.kind) {
      case FillKind.checkbox:
        return _framed(
          error,
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(label),
            value: values[f.name] != 'Off' && (values[f.name] ?? '').isNotEmpty,
            onChanged: enabled ? (v) => _set(f.name, v == true ? f.onValue : 'Off') : null,
          ),
        );
      case FillKind.radio:
        return _framed(
          error,
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
            RadioGroup<String>(
              groupValue: values[f.name],
              onChanged: (v) => enabled && v != null ? _set(f.name, v) : null,
              child: Column(children: [
                for (var i = 0; i < f.options.length; i++)
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    enabled: enabled,
                    value: f.valueAt(i),
                    title: Text(FillableField.humanize(f.options[i])),
                  ),
              ]),
            ),
          ]),
        );
      case FillKind.dropdown:
        if (f.editable) break;
        final current = values[f.name] ?? '';
        final options = [for (var i = 0; i < f.options.length; i++) (f.valueAt(i), f.options[i])];
        return DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: options.any((o) => o.$1 == current) ? current : null,
          decoration: InputDecoration(labelText: label, errorText: error, border: const OutlineInputBorder()),
          items: [
            for (final o in options) DropdownMenuItem(value: o.$1, child: Text(o.$2, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: enabled ? (v) => _set(f.name, v ?? '') : null,
        );
      case FillKind.listbox:
        final chosen = (values[f.name] ?? '').split('\n').where((v) => v.isNotEmpty).toSet();
        return _framed(
          error,
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (var i = 0; i < f.options.length; i++)
                FilterChip(
                  label: Text(f.options[i], overflow: TextOverflow.ellipsis),
                  selected: chosen.contains(f.valueAt(i)),
                  onSelected: !enabled
                      ? null
                      : (on) {
                          final next = f.multiSelect ? {...chosen} : <String>{};
                          on ? next.add(f.valueAt(i)) : next.remove(f.valueAt(i));
                          _set(f.name, next.join('\n'));
                        },
                ),
            ]),
          ]),
        );
      case FillKind.date:
        return TextField(
          readOnly: true,
          enabled: enabled,
          controller: _text[f.name],
          decoration: InputDecoration(
            labelText: label,
            hintText: f.dateFormat,
            errorText: error,
            border: const OutlineInputBorder(),
            suffixIcon: const Icon(Icons.calendar_today_outlined),
          ),
          onTap: () => _pickDate(f),
        );
      case FillKind.signature:
        return _signatureInput(context, f, label, error);
      default:
        break;
    }
    return _textInput(f, label, error, values, enabled);
  }

  Widget _textInput(
      FillableField f, String label, String? error, Map<String, String> values, bool enabled) {
    final controller = _text[f.name] ??= TextEditingController();
    if (f.isCalculated) controller.text = values[f.name] ?? '';
    final match = _matches[f.name];
    final allowsDecimal = f.decimals == null || f.decimals! > 0;
    return TextField(
      controller: controller,
      enabled: enabled,
      obscureText: f.password,
      maxLength: f.maxLength,
      maxLines: f.kind == FillKind.multiline && !f.password ? 4 : 1,
      minLines: 1,
      keyboardType: switch (f.kind) {
        FillKind.number => TextInputType.numberWithOptions(decimal: allowsDecimal, signed: true),
        FillKind.email => TextInputType.emailAddress,
        FillKind.phone => TextInputType.phone,
        FillKind.multiline => TextInputType.multiline,
        _ => TextInputType.text,
      },
      inputFormatters: f.kind == FillKind.number
          ? [FilteringTextInputFormatter.allow(RegExp(allowsDecimal ? r'[0-9.,\-]' : r'[0-9,\-]'))]
          : null,
      autofillHints: switch (match?.field) {
        ProfileField.email => const [AutofillHints.email],
        ProfileField.phone => const [AutofillHints.telephoneNumber],
        ProfileField.fullName => const [AutofillHints.name],
        ProfileField.pinCode => const [AutofillHints.postalCode],
        ProfileField.address => const [AutofillHints.fullStreetAddress],
        ProfileField.city => const [AutofillHints.addressCity],
        _ => null,
      },
      textInputAction: f.kind == FillKind.multiline ? TextInputAction.newline : TextInputAction.next,
      decoration: InputDecoration(
        labelText: label,
        errorText: error,
        helperText: f.isCalculated ? L10n.of(context).fillCalculated : null,
        border: const OutlineInputBorder(),
        counterText: f.comb ? null : '',
        suffixIcon: f.kind == FillKind.dropdown && enabled ? _choicesMenu(f, controller) : null,
      ),
      onChanged: (v) => _set(f.name, v),
    );
  }

  /// An editable dropdown takes free text, but its choices are still one tap away.
  Widget _choicesMenu(FillableField f, TextEditingController controller) => PopupMenuButton<String>(
        icon: const Icon(Icons.arrow_drop_down),
        tooltip: L10n.of(context).fillChooseOption,
        itemBuilder: (_) => [
          for (var i = 0; i < f.options.length; i++)
            PopupMenuItem(value: f.valueAt(i), child: Text(f.options[i], overflow: TextOverflow.ellipsis)),
        ],
        onSelected: (v) {
          controller.text = v;
          _set(f.name, v);
        },
      );

  Future<void> _pickDate(FillableField f) async {
    final now = DateTime.now();
    final first = DateTime(1900);
    final last = DateTime(now.year + 50);
    final current = DateMask.parse(_values[f.name] ?? '', f.dateFormat) ?? now;
    final picked = await showDatePicker(
      context: context,
      initialDate: current.isBefore(first) ? first : (current.isAfter(last) ? last : current),
      firstDate: first,
      lastDate: last,
    );
    if (picked == null) return;
    final text = DateMask.format(picked, f.dateFormat);
    _text[f.name]?.text = text;
    _set(f.name, text);
  }

  Widget _signatureInput(BuildContext context, FillableField f, String label, String? error) {
    final theme = Theme.of(context);
    final l = L10n.of(context);
    final png = _signatures[f.name];
    return _framed(
      error,
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        // Ink, not a Container, so the tap ripple shows on the paper-white pad.
        Ink(
          height: 88,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: theme.colorScheme.outline),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: f.readOnly ? null : () => _sign(f),
            child: Center(child: png == null
                ? Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.draw_outlined, color: Colors.black54),
                    const SizedBox(width: 8),
                    Text(l.fillTapToSign, style: const TextStyle(color: Colors.black54)),
                  ])
                : Padding(padding: const EdgeInsets.all(8), child: Image.memory(png, fit: BoxFit.contain))),
          ),
        ),
        if (png != null)
          TextButton.icon(
            icon: const Icon(Icons.delete_outline, size: 18),
            label: Text(l.fillRemoveSignature),
            onPressed: () => setState(() => _signatures.remove(f.name)),
          ),
      ]),
    );
  }

  Future<void> _sign(FillableField f) async {
    final picked = await SignatureSheet.show(context);
    // A signature saved before imports were scaled down can still be a full-size photo.
    final png = picked == null ? null : await ImageFit.within(picked, ImageFit.signature);
    if (png != null && mounted) setState(() => _signatures[f.name] = png);
  }

  /// Puts an error under a control that has no decoration of its own.
  Widget _framed(String? error, Widget child) {
    if (error == null) return child;
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      child,
      Padding(
        padding: const EdgeInsets.only(left: 12, top: 2),
        child: Text(error, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
      ),
    ]);
  }
}
