/// The per-field properties sheet: name, appearance, rules and logic.
library;

import 'package:flutter/material.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:form_engine/form_engine.dart' as engine;
import 'package:pdf_craft/pages/form-editor/editor_field.dart';
import 'package:pdf_craft/pages/form-editor/form_field_type.dart';
import 'package:pdf_craft/pages/form-editor/field_type_change.dart';
import 'package:pdf_craft/pages/form-editor/geometry_editor.dart';
import 'package:pdf_craft/pages/form-editor/options_editor.dart';

/// Properties editor for a single field, opened as a modal sheet. Owns its own
/// controllers (created from the field) so switching fields always shows the
/// correct values, and writes edits straight back to the [field].
class FieldInspector extends StatefulWidget {
  final EditorField field;

  /// [field]'s rectangle in PDF points, and a setter for it.
  ///
  /// Geometry lives with the host, which owns the page size the conversion needs; the sheet
  /// only presents it and hands edits back.
  final Rect rectInPoints;
  final ValueChanged<Rect> onRectChanged;

  /// The other fields on this page and their sizes in points, so one can be copied.
  final Map<String, Size> sizesOfOtherFields;

  /// Adds a sibling option to the selected field's group. The new option is linked but
  /// positioned freely, so it can be dragged next to whatever the document prints there.
  final void Function(EditorField source) onAddOption;

  /// How many options already share a group, so the sheet can say so.
  final int Function(String group) optionsInGroup;

  /// The group's letter as shown on the canvas badge, so the author can connect the two.
  final String Function(String group) groupLetter;

  /// The current page's size in points, needed to re-square a field that becomes a toggle.
  final Size? pagePoints;

  /// The other fields sharing a group, so a radio group's captions can seed a dropdown's options.
  final Iterable<EditorField> Function(String group) groupSiblings;

  /// Told after a type change so the host can rebuild the canvas and its group colours.
  final VoidCallback onTypeChanged;

  /// Dismisses the editor.
  ///
  /// The inspector no longer assumes it is in a modal sheet: on a tablet it is a docked panel
  /// beside the canvas, where there is nothing to pop.
  final VoidCallback onClose;

  /// Whether the editor is docked rather than presented as a sheet. A docked panel supplies its
  /// own header and needs no Done button at the foot of a long scroll.
  final bool docked;

  /// Turns a field name typed by the author into a stable reference, resolved against the
  /// layout as it stands *now*. Doing this on entry rather than on save is what makes a
  /// later rename harmless.
  final engine.FieldRef Function(String name) resolve;

  /// Called before any property changes, with a key naming the property, so the host can take
  /// one undo snapshot per property being edited rather than one per keystroke.
  final ValueChanged<String> onBeforeEdit;

  const FieldInspector({super.key, 
    required this.field,
    required this.rectInPoints,
    required this.onRectChanged,
    required this.sizesOfOtherFields,
    required this.resolve,
    required this.onBeforeEdit,
    required this.onAddOption,
    required this.optionsInGroup,
    required this.groupLetter,
    required this.pagePoints,
    required this.groupSiblings,
    required this.onTypeChanged,
    required this.onClose,
    this.docked = false,
  });

  @override
  State<FieldInspector> createState() => _FieldInspectorState();
}

class _FieldInspectorState extends State<FieldInspector> {
  late final _name = TextEditingController(text: widget.field.name);
  late final _group = TextEditingController(text: widget.field.group);
  late final _export = TextEditingController(text: widget.field.exportValue);
  late final _value = TextEditingController(text: widget.field.value);
  late final _fontSize = TextEditingController(text: widget.field.fontSize > 0 ? widget.field.fontSize.toStringAsFixed(0) : '');
  late final _label = TextEditingController(text: widget.field.label);
  late final _labelSize = TextEditingController(
      text: widget.field.labelSize > 0 ? widget.field.labelSize.toStringAsFixed(0) : '');
  late final _tooltip = TextEditingController(text: widget.field.tooltip);
  late final _maxLength = TextEditingController(text: widget.field.maxLength > 0 ? '${widget.field.maxLength}' : '');
  late final _pattern = TextEditingController(text: widget.field.validationPattern);
  late final _minValue = TextEditingController(text: widget.field.minValue);
  late final _maxValue = TextEditingController(text: widget.field.maxValue);
  late final _minLength = TextEditingController(text: widget.field.minLength);
  late final _condField = TextEditingController(text: widget.field.conditionField);
  late final _condValue = TextEditingController(text: widget.field.conditionValue);
  late final _calcFields = TextEditingController(text: widget.field.calcFields);
  late final _borderWidth = TextEditingController(
      text: widget.field.appearance.borderWidth?.toStringAsFixed(1) ?? '');
  late final _buttonTarget = TextEditingController(text: widget.field.buttonTarget);
  late final _caption = TextEditingController(text: widget.field.caption);

  @override
  void dispose() {
    _name.dispose();
    _group.dispose();
    _export.dispose();
    _value.dispose();
    _fontSize.dispose();
    _label.dispose();
    _labelSize.dispose();
    _tooltip.dispose();
    _maxLength.dispose();
    _pattern.dispose();
    _minValue.dispose();
    _maxValue.dispose();
    _minLength.dispose();
    _condField.dispose();
    _condValue.dispose();
    _calcFields.dispose();
    _borderWidth.dispose();
    _buttonTarget.dispose();
    _caption.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final f = widget.field;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      // The sheet grew well past a phone screen once rules and logic moved in, so it scrolls
      // rather than overflowing. Everything below Basics is also collapsed, because a capped
      // sheet full of one long scroll is no easier to use than an uncapped one.
      child: SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        // The type was read-only text, so "I meant a checkbox, not a radio" meant deleting the
        // field and placing a new one — losing its name, geometry, label and rules with it.
        Row(children: [
          Icon(f.type.icon, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonFormField<FieldType>(
              initialValue: f.type,
              isExpanded: true,
              decoration: InputDecoration(
                isDense: true,
                labelText: L10n.of(context).fieldChangeType,
                border: const OutlineInputBorder(),
              ),
              items: [
                for (final group in typeChangeGroups)
                  for (final t in group)
                    DropdownMenuItem(
                      value: t,
                      child: Row(children: [
                        Icon(t.icon, size: 16),
                        const SizedBox(width: 8),
                        Text(t.localizedLabel(context)),
                      ]),
                    ),
              ],
              onChanged: (t) => t == null ? null : _changeType(t),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        _field(_name, L10n.of(context).fieldName, (v) => setState(() => f.name = v),
            error: f.type.isGrouped ? null : _nameError(f.name)),
        if (f.type.groupable) ...[
          _field(_group, L10n.of(context).fieldGroupName, (v) => setState(() => f.group = v),
              error: f.type.isGrouped ? _nameError(f.group) : null),
          // The widget's on-state: for a radio, one option's value becomes the field's
          // value; for a checkbox it is what the box exports when ticked. The API has always
          // read it for both — only the editor was withholding it, leaving every box
          // hardcoded to "Yes".
          if (f.type.isGrouped || f.type.isToggle)
            _field(_export, L10n.of(context).optionValue, (v) => f.exportValue = v,
                hint: L10n.of(context).optionValueHint),
          Row(children: [
            Expanded(
              child: Text(
                  L10n.of(context).groupBadgeAndCount(
                      widget.groupLetter(f.group), widget.optionsInGroup(f.group)),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(fontWeight: FontWeight.w600)),
            ),
            TextButton.icon(
              icon: const Icon(Icons.add, size: 18),
              label: Text(L10n.of(context).addOptionToGroup),
              onPressed: () => widget.onAddOption(f),
            ),
          ]),
        ],
        if (f.type.hasOptions) ...[
          OptionsEditor(
            options: f.options,
            values: f.optionValues,
            // The default has to stay one of the options; a renamed or removed choice left it
            // naming something the PDF no longer offers.
            onChanged: (options, values) => _edit('options', () {
              f.options = options;
              f.optionValues = values;
              if (!options.contains(f.value)) f.value = '';
            }),
          ),
        ],
        // A choice field's default has to be one of its own options. As a free-text box a typo
        // failed silently inside the backend's `catch (Exception ignore)`, so the form simply
        // opened with nothing selected and no explanation.
        if (f.type.hasOptions)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: DropdownButtonFormField<String>(
              // Rebuilt when the options change, so a cleared default shows as cleared.
              key: ValueKey(Object.hashAll(f.options)),
              isExpanded: true,
              initialValue: f.options.contains(f.value) ? f.value : null,
              decoration: InputDecoration(
                isDense: true,
                labelText: L10n.of(context).defaultValue,
                border: const OutlineInputBorder(),
              ),
              items: [
                DropdownMenuItem(value: '', child: Text(L10n.of(context).none)),
                for (final o in f.options)
                  DropdownMenuItem(value: o, child: Text(o, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => _edit('value', () => f.value = v ?? ''),
            ),
          )
        else if (f.type.hasValue)
          _field(_value, L10n.of(context).defaultValue, (v) => f.value = v),
        if (f.type.isToggle)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(f.type == FieldType.radio ? L10n.of(context).selectedByDefault : L10n.of(context).checkedByDefault),
            value: f.checked,
            onChanged: (v) => _edit('checked', () {
              // A radio group has one value, so only one option can start selected.
              if (v && f.type.isGrouped) {
                for (final sibling in widget.groupSiblings(f.group)) {
                  sibling.checked = false;
                }
              }
              f.checked = v;
            }),
          ),
        const SizedBox(height: 4),
        if (f.type != FieldType.pushbutton) ...[
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(L10n.of(context).required),
          value: f.required,
          onChanged: (v) => _edit('required', () => f.required = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(L10n.of(context).fieldReadOnly),
          value: f.readOnly,
          onChanged: (v) => _edit('readOnly', () => f.readOnly = v),
        ),
        ],
        if (f.type == FieldType.listbox)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(L10n.of(context).fieldMultiSelect),
            value: f.multiSelect,
            onChanged: (v) => _edit('multiSelect', () => f.multiSelect = v),
          ),

        _section(theme, 'appearance', L10n.of(context).sectionAppearance, [
          if (f.type.hasValue) ...[
            // Presets for the sizes a form actually uses; the box stays for anything else. A bare
            // "0 = auto" number field gave no clue what a sensible value looked like.
            Wrap(spacing: 6, children: [
              for (final size in <double>[0, 8, 10, 12, 14])
                ChoiceChip(
                  label: Text(size == 0
                      ? L10n.of(context).fontSizeAutoPreset
                      : size.toStringAsFixed(0)),
                  selected: f.fontSize == size,
                  onSelected: (_) => _edit('fontSize', () {
                    f.fontSize = size;
                    _fontSize.text = size > 0 ? size.toStringAsFixed(0) : '';
                  }),
                ),
            ]),
            const SizedBox(height: 8),
            _field(_fontSize, L10n.of(context).fontSizeAuto, (v) => f.fontSize = double.tryParse(v) ?? 0,
                keyboard: TextInputType.number),
          ],
          if (f.type == FieldType.date)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: DropdownButtonFormField<String>(
                initialValue: f.dateFormat,
                decoration: InputDecoration(
                    isDense: true,
                    labelText: L10n.of(context).dateFormatLabel,
                    border: const OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'dd/mm/yyyy', child: Text('dd/mm/yyyy')),
                  DropdownMenuItem(value: 'mm/dd/yyyy', child: Text('mm/dd/yyyy')),
                  DropdownMenuItem(value: 'yyyy-mm-dd', child: Text('yyyy-mm-dd')),
                ],
                onChanged: (v) => _edit(
                    'dateFormat', () => f.dateFormat = v ?? EditorField.defaultDateFormat),
              ),
            ),
          // A caption drawn on the page, unlike the tooltip below it, which is /TU: hover help
          // that never reaches paper and that most mobile readers do not show at all. A radio
          // group is the case that needs it — three identical circles say nothing about which is
          // "Savings" and which is "Current".
          _field(_label, L10n.of(context).fieldLabel, (v) => setState(() => f.label = v),
              hint: L10n.of(context).fieldLabelHint),
          // Position and size only matter once there is something to draw, so they appear with
          // the text rather than sitting empty above it.
          if (f.label.isNotEmpty) ...[
            Text(L10n.of(context).fieldLabelPosition, style: theme.textTheme.bodySmall),
            const SizedBox(height: 4),
            SegmentedButton<engine.LabelPosition>(
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                    value: engine.LabelPosition.right, label: Text(L10n.of(context).labelRight)),
                ButtonSegment(
                    value: engine.LabelPosition.left, label: Text(L10n.of(context).labelLeft)),
                ButtonSegment(
                    value: engine.LabelPosition.above, label: Text(L10n.of(context).labelAbove)),
                ButtonSegment(
                    value: engine.LabelPosition.below, label: Text(L10n.of(context).labelBelow)),
              ],
              selected: {f.labelPosition},
              onSelectionChanged: (sel) => _edit('labelPosition', () => f.labelPosition = sel.first),
            ),
            const SizedBox(height: 10),
            // Presets for the sizes a form actually uses, with the box for anything else — the
            // same pattern as font size, so a bare number field is never the only way in.
            Wrap(spacing: 6, children: [
              for (final size in <double>[7, 8, 9, 10, 12])
                ChoiceChip(
                  label: Text(size.toStringAsFixed(0)),
                  selected: (f.labelSize == 0 ? 9 : f.labelSize) == size,
                  onSelected: (_) => _edit('labelSize', () {
                    f.labelSize = size;
                    _labelSize.text = size.toStringAsFixed(0);
                  }),
                ),
            ]),
            const SizedBox(height: 8),
            _field(_labelSize, L10n.of(context).fieldLabelSize,
                (v) => setState(() => f.labelSize = double.tryParse(v) ?? 0),
                keyboard: TextInputType.number),
          ],
          _field(_tooltip, L10n.of(context).fieldTooltip, (v) => f.tooltip = v),
          // Text fields only: /MaxLen and the comb flag exist on PDTextField and have no
          // equivalent on a choice or button field.
          if (f.type.hasValue && !f.type.hasOptions) ...[
            _field(_maxLength, L10n.of(context).fieldMaxLength,
                (v) => f.maxLength = int.tryParse(v) ?? 0, keyboard: TextInputType.number),
            // Comb needs a character cap and a single line — offering it otherwise would let the
            // user set a flag the PDF spec makes the backend drop.
            if (f.maxLength > 0 && f.type != FieldType.multiline)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(L10n.of(context).fieldComb),
                value: f.comb,
                onChanged: (v) => _edit('comb', () => f.comb = v),
              ),
          ],
          // Alignment, unlike max length, *does* apply to a dropdown or list box: PDChoice
          // extends PDVariableText, so /Q and /DA are both honoured. It used to be hidden for
          // them only because the API's choice branch never applied it.
          if (f.type.hasValue) ...[
            const SizedBox(height: 4),
            Text(L10n.of(context).fieldAlignment, style: theme.textTheme.bodySmall),
            const SizedBox(height: 4),
            SegmentedButton<engine.TextAlignment>(
              segments: [
                ButtonSegment(value: engine.TextAlignment.left, label: Text(L10n.of(context).alignLeft)),
                ButtonSegment(value: engine.TextAlignment.center, label: Text(L10n.of(context).alignCenter)),
                ButtonSegment(value: engine.TextAlignment.right, label: Text(L10n.of(context).alignRight)),
              ],
              selected: {f.alignment},
              onSelectionChanged: (sel) => _edit('alignment', () => f.alignment = sel.first),
            ),
          ],
        ]),

        // Colours and the border, all of which the API hardcoded until now while the canvas
        // painter previewed styling the output could not carry.
        _section(theme, 'style', L10n.of(context).sectionStyle, [
          _colorRow(theme, L10n.of(context).fieldBorderColor, f.appearance.borderColor,
              (v) => _edit('appearance', () => f.appearance = f.appearance.copyWith(borderColor: () => v))),
          _colorRow(theme, L10n.of(context).fieldBackgroundColor, f.appearance.backgroundColor,
              (v) => _edit('appearance', () => f.appearance = f.appearance.copyWith(backgroundColor: () => v)),
              allowTransparent: true),
          if (f.type.hasValue)
            _colorRow(theme, L10n.of(context).fieldTextColor, f.appearance.textColor,
                (v) => _edit('appearance', () => f.appearance = f.appearance.copyWith(textColor: () => v))),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<engine.BorderStyleName>(
                isExpanded: true,
                initialValue: f.appearance.borderStyle,
                decoration: InputDecoration(
                    isDense: true,
                    labelText: L10n.of(context).fieldBorderStyle,
                    border: const OutlineInputBorder()),
                items: [
                  for (final style in engine.BorderStyleName.values)
                    DropdownMenuItem(value: style, child: Text(_borderStyleLabel(context, style))),
                ],
                onChanged: (v) => _edit('appearance', () => f.appearance =
                    f.appearance.copyWith(borderStyle: v ?? engine.BorderStyleName.solid)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _field(_borderWidth, L10n.of(context).fieldBorderWidth,
                  (v) => setState(() => f.appearance =
                      f.appearance.copyWith(borderWidth: () => double.tryParse(v))),
                  keyboard: TextInputType.number),
            ),
          ]),
        ]),

        // Flags that change behaviour without changing the value. None of these could be
        // expressed before: setPrinted(true) was forced on every widget, so a screen-only
        // field was impossible.
        _section(theme, 'behaviour', L10n.of(context).sectionBehaviour, [
          _flag(L10n.of(context).fieldNoExport, f.behaviour.noExport,
              (v) => f.behaviour = f.behaviour.copyWith(noExport: v)),
          if (f.type.hasValue && !f.type.hasOptions) ...[
            _flag(L10n.of(context).fieldPassword, f.behaviour.password,
                (v) => f.behaviour = f.behaviour.copyWith(password: v)),
            _flag(L10n.of(context).fieldNoScroll, f.behaviour.doNotScroll,
                (v) => f.behaviour = f.behaviour.copyWith(doNotScroll: v)),
          ],
          if (f.type.hasValue)
            _flag(L10n.of(context).fieldNoSpellCheck, f.behaviour.doNotSpellCheck,
                (v) => f.behaviour = f.behaviour.copyWith(doNotSpellCheck: v)),
          if (f.type == FieldType.dropdown)
            _flag(L10n.of(context).fieldEditableCombo, f.behaviour.editable,
                (v) => f.behaviour = f.behaviour.copyWith(editable: v)),
          if (f.type.hasOptions)
            _flag(L10n.of(context).fieldSortOptions, f.behaviour.sortOptions,
                (v) => f.behaviour = f.behaviour.copyWith(sortOptions: v)),
          _flag(L10n.of(context).fieldNoPrint, f.behaviour.noPrint,
              (v) => f.behaviour = f.behaviour.copyWith(noPrint: v)),
          _flag(L10n.of(context).fieldHidden, f.behaviour.hidden,
              (v) => f.behaviour = f.behaviour.copyWith(hidden: v)),
        ]),

        if (f.type == FieldType.pushbutton)
          _section(theme, 'button', L10n.of(context).sectionButton, [
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: f.buttonAction.isEmpty ? 'reset' : f.buttonAction,
              decoration: InputDecoration(
                  isDense: true,
                  labelText: L10n.of(context).buttonActionLabel,
                  border: const OutlineInputBorder()),
              items: [
                DropdownMenuItem(value: 'reset', child: Text(L10n.of(context).buttonActionReset)),
                DropdownMenuItem(value: 'print', child: Text(L10n.of(context).buttonActionPrint)),
                DropdownMenuItem(value: 'submit', child: Text(L10n.of(context).buttonActionSubmit)),
                DropdownMenuItem(value: 'uri', child: Text(L10n.of(context).buttonActionUri)),
              ],
              onChanged: (v) => _edit('buttonAction', () => f.buttonAction = v ?? 'reset'),
            ),
            const SizedBox(height: 10),
            // Only submit and uri need somewhere to go; print and reset act on the document.
            if (f.buttonAction == 'submit' || f.buttonAction == 'uri')
              _field(_buttonTarget, L10n.of(context).buttonTargetLabel,
                  (v) => f.buttonTarget = v, keyboard: TextInputType.url),
            _field(_caption, L10n.of(context).buttonCaptionLabel, (v) => f.caption = v),
          ]),

        _section(theme, 'rules', L10n.of(context).sectionRules, [
          // A number field could not be bounded from the UI at all, even though the runtime has
          // always enforced min/max. Shown only for numbers, where a bound means something.
          if (f.type == FieldType.number) ...[
            // The backend formatted every number to two decimals with a thousands separator, so
            // a PIN or an account number rendered as "123,456.00" and nothing could stop it.
            Row(children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  isExpanded: true,
                  initialValue: f.decimalPlaces ?? 0,
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: L10n.of(context).fieldDecimals,
                    helperText: L10n.of(context).fieldDecimalsHint,
                    helperMaxLines: 2,
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    for (final d in [0, 1, 2, 3, 4])
                      DropdownMenuItem(value: d, child: Text('$d')),
                  ],
                  onChanged: (v) => _edit('decimalPlaces', () => f.decimalPlaces = v ?? 0),
                ),
              ),
            ]),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(L10n.of(context).fieldGroupDigits),
              value: f.groupDigits,
              onChanged: (v) => _edit('groupDigits', () => f.groupDigits = v),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                  child: _field(_minValue, L10n.of(context).fieldMinValue,
                      (v) => f.minValue = v, keyboard: TextInputType.number)),
              const SizedBox(width: 8),
              Expanded(
                  child: _field(_maxValue, L10n.of(context).fieldMaxValue,
                      (v) => f.maxValue = v, keyboard: TextInputType.number)),
            ]),
          ] else if (f.type.hasValue && !f.type.hasOptions)
            _field(_minLength, L10n.of(context).fieldMinLength,
                (v) => f.minLength = v, keyboard: TextInputType.number),
          if (f.type.hasValue && !f.type.hasOptions)
            _field(_pattern, L10n.of(context).fieldPattern,
                (v) => setState(() => f.validationPattern = v),
                error: _patternError(f.validationPattern)),
          // Email and phone validate by type, which was invisible — the author could not tell
          // them apart from a plain Text field in the inspector.
          if (f.type == FieldType.email || f.type == FieldType.phone)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(children: [
                Icon(Icons.verified_outlined, size: 15, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    L10n.of(context).fieldFormatBadge(f.type.localizedLabel(context)),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.primary),
                  ),
                ),
              ]),
            ),
        ]),

        _section(theme, 'position', L10n.of(context).sectionPositionSize, [
          GeometryEditor(
            rectInPoints: widget.rectInPoints,
            lockAspect: f.type.lockAspect,
            sizesOfOtherFields: widget.sizesOfOtherFields,
            onChanged: widget.onRectChanged,
          ),

          // ── Appearance ────────────────────────────────────────────────────────────
          // Text fields only. A list box has `acceptsValue` too, but the backend's choice-field
          // branch applies none of these — max length, comb, alignment, pattern, min length and
          // the calculation were six controls an author could set on a list box that did nothing
          // whatsoever to the produced PDF.
        ]),

        _section(theme, 'logic', L10n.of(context).sectionLogic, [
        Text(L10n.of(context).conditionShowWhen, style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),
        _field(_condField, L10n.of(context).conditionFieldName, (v) {
          f.conditionField = v;
          final name = v.trim();
          f.conditionRef = name.isEmpty ? null : widget.resolve(name);
        }),
        DropdownButtonFormField<engine.ConditionOperator>(
          initialValue: f.conditionOperator,
          isExpanded: true,
          decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
          items: engine.ConditionOperator.values
              .map((o) => DropdownMenuItem(value: o, child: Text(_operatorLabel(context, o))))
              .toList(),
          onChanged: (v) => _edit('conditionOperator', () => f.conditionOperator = v ?? engine.ConditionOperator.equals),
        ),
        const SizedBox(height: 8),
        _field(_condValue, L10n.of(context).conditionValue, (v) => f.conditionValue = v),

        if (f.type.hasValue && !f.type.hasOptions) ...[
          const SizedBox(height: 8),
          Text(L10n.of(context).calcTitle, style: theme.textTheme.bodySmall),
          const SizedBox(height: 4),
          DropdownButtonFormField<engine.CalculationFunction>(
            initialValue: f.calcFunction,
            isExpanded: true,
            decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
            items: engine.CalculationFunction.values
                .map((c) => DropdownMenuItem(value: c, child: Text(_calcLabel(context, c))))
                .toList(),
            onChanged: (v) => _edit('calcFunction', () => f.calcFunction = v ?? engine.CalculationFunction.sum),
          ),
          const SizedBox(height: 8),
          _field(_calcFields, L10n.of(context).calcFieldsHint, (v) {
            f.calcFields = v;
            f.calcRefs = v
                .split(',')
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .map(widget.resolve)
                .toList();
          }),
        ],
        ]),

        if (!widget.docked) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(onPressed: widget.onClose, child: Text(L10n.of(context).done)),
          ),
        ],
      ]),
      ),
    );
  }

  /// Converts the field, confirming first when something would be discarded.
  Future<void> _changeType(FieldType to) async {
    final f = widget.field;
    if (f.type == to) return;

    final lost = lossOfChangingType(context, f, to);
    if (lost.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(L10n.of(ctx).fieldChangeType),
          content: Text(L10n.of(ctx)
              .fieldChangeTypeWarn(to.localizedLabel(ctx), lost.join(', '))),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(L10n.of(ctx).cancel)),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(L10n.of(ctx).changeAnyway)),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    // A radio group's captions are the obvious source for a choice field's options, so they
    // survive the conversion rather than having to be retyped.
    if (f.type.isGrouped && to.hasOptions) {
      seedOptionsFromGroup(f, widget.groupSiblings(f.group));
    }
    _edit('type', () => applyTypeChange(f, to, widget.pagePoints));
    widget.onTypeChanged();
  }

  /// Which sections are open. Only Basics starts expanded: the whole inspector is longer than
  /// a phone screen, so capping the sheet without collapsing its sections would just move the
  /// scroll rather than remove it.
  final Set<String> _openSections = {};

  /// A titled, collapsible group of properties.
  ///
  /// Skipped entirely when [children] comes back empty — the gates that used to wrap whole
  /// blocks (a list box gets none of the text-field properties, for instance) now sit on the
  /// individual controls, and an empty header would be a row that does nothing.
  Widget _section(ThemeData theme, String key, String title, List<Widget> children) {
    if (children.isEmpty) return const SizedBox.shrink();
    final open = _openSections.contains(key);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      InkWell(
        onTap: () => setState(
            () => open ? _openSections.remove(key) : _openSections.add(key)),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(children: [
            Expanded(
              child: Text(title,
                  style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary, fontWeight: FontWeight.w700)),
            ),
            Icon(open ? Icons.expand_less : Icons.expand_more,
                size: 20, color: theme.colorScheme.primary),
          ]),
        ),
      ),
      if (open) ...children,
      Divider(height: 1, color: theme.dividerColor),
    ]);
  }

  String _operatorLabel(BuildContext context, engine.ConditionOperator o) => switch (o) {
        engine.ConditionOperator.equals => L10n.of(context).opEquals,
        engine.ConditionOperator.notEquals => L10n.of(context).opNotEquals,
        engine.ConditionOperator.contains => L10n.of(context).opContains,
        engine.ConditionOperator.isEmpty => L10n.of(context).opIsEmpty,
        engine.ConditionOperator.isNotEmpty => L10n.of(context).opIsNotEmpty,
        engine.ConditionOperator.greaterThan => L10n.of(context).opGreaterThan,
        engine.ConditionOperator.lessThan => L10n.of(context).opLessThan,
      };

  String _calcLabel(BuildContext context, engine.CalculationFunction c) => switch (c) {
        engine.CalculationFunction.sum => L10n.of(context).calcSum,
        engine.CalculationFunction.average => L10n.of(context).calcAverage,
        engine.CalculationFunction.product => L10n.of(context).calcProduct,
        engine.CalculationFunction.min => L10n.of(context).calcMin,
        engine.CalculationFunction.max => L10n.of(context).calcMax,
      };

  /// A switch row, for the behaviour flags.
  Widget _flag(String label, bool value, ValueChanged<bool> onChanged) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(label, style: const TextStyle(fontSize: 14)),
        value: value,
        onChanged: (v) => _edit(label, () => onChanged(v)),
      );

  /// A colour swatch row. Null is the API's own readable default rather than a colour, which
  /// is why "Default" is a choice and not simply white.
  Widget _colorRow(ThemeData theme, String label, String? hex, ValueChanged<String?> onPicked,
      {bool allowTransparent = false}) {
    const swatches = [
      '#000000', '#444444', '#FFFFFF', '#C62828',
      '#1565C0', '#2E7D32', '#EF6C00', '#6A1B9A',
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),
        Wrap(spacing: 6, runSpacing: 6, children: [
          ChoiceChip(
            label: Text(L10n.of(context).colorDefault),
            selected: hex == null,
            onSelected: (_) => onPicked(null),
          ),
          if (allowTransparent)
            ChoiceChip(
              label: Text(L10n.of(context).colorTransparent),
              selected: hex == engine.FieldAppearance.transparent,
              onSelected: (_) => onPicked(engine.FieldAppearance.transparent),
            ),
          for (final swatch in swatches)
            GestureDetector(
              onTap: () => onPicked(swatch),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: Color(0xFF000000 | int.parse(swatch.substring(1), radix: 16)),
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: hex == swatch
                          ? theme.colorScheme.primary
                          : theme.colorScheme.outlineVariant,
                      width: hex == swatch ? 2.5 : 1),
                ),
              ),
            ),
        ]),
      ]),
    );
  }

  String _borderStyleLabel(BuildContext context, engine.BorderStyleName style) => switch (style) {
        engine.BorderStyleName.solid => L10n.of(context).borderSolid,
        engine.BorderStyleName.dashed => L10n.of(context).borderDashed,
        engine.BorderStyleName.beveled => L10n.of(context).borderBeveled,
        engine.BorderStyleName.inset => L10n.of(context).borderInset,
        engine.BorderStyleName.underline => L10n.of(context).borderUnderline,
      };

  String? _nameError(String name) =>
      engine.isValidPdfFieldName(name) ? null : L10n.of(context).fieldNameInvalid;

  String? _patternError(String pattern) {
    if (pattern.isEmpty) return null;
    try {
      RegExp(pattern);
      return null;
    } on FormatException {
      return L10n.of(context).fieldPatternInvalid;
    }
  }

  Widget _field(TextEditingController c, String label, ValueChanged<String> onChanged,
      {TextInputType? keyboard, String? hint, String? error}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: c,
        keyboardType: keyboard,
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          isDense: true,
          labelText: label,
          helperText: hint,
          helperMaxLines: 2,
          errorText: error,
          errorMaxLines: 2,
          border: const OutlineInputBorder(),
        ),
        onChanged: (v) {
          widget.onBeforeEdit(label);
          onChanged(v);
        },
      ),
    );
  }

  /// Applies a property change, letting the host snapshot it for undo first.
  void _edit(String property, VoidCallback change) {
    widget.onBeforeEdit(property);
    setState(change);
  }
}

