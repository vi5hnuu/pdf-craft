/// The editor's mutable working copy of a form field.
///
/// Separate from the engine's immutable `FormFieldModel`: the canvas drags and edits this
/// one, and it is converted to a schema on save.
library;

import 'package:flutter/material.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:form_engine/form_engine.dart' as engine;
import 'package:pdf_craft/pages/form-editor/form_field_type.dart';

/// A placed form field. [rect] is stored in **fractional** page coordinates
/// (0..1), which makes it independent of zoom and per-page pixel size.
class EditorField {
  final String id;
  FieldType type;
  Rect rect;
  String name;
  String value = '';
  /// Choices for a dropdown or list field.
  ///
  /// Localized, because these are not placeholders: they are written into the PDF as the
  /// field's option values, so a Hindi author who does not edit them ships an English form.
  List<String> options = [
    L10n.current.optionLabelDefault(1),
    L10n.current.optionLabelDefault(2),
  ];
  /// Radio group this option belongs to. Every option sharing a group behaves as one
  /// PDF field, so only one of them can be on at a time.
  ///
  /// Assigned per placement rather than defaulting to a shared constant: a bank form has
  /// several independent questions ("Account type", "Marital status"), and a shared default
  /// silently merged them into one group where choosing Savings cleared Married.
  String group = '';
  String exportValue = '';
  double fontSize = 0;
  bool required = false;
  bool checked = false; // checkbox/radio prefill (on by default)

  // ── Rich properties, carried straight through to the engine schema ──────────────

  /// Caption drawn on the page next to the field, in the editor and in the produced PDF.
  ///
  /// The thing a radio group needs most: three circles that all look the same are useless
  /// without "Savings", "Current", "Salary" beside them. Left empty when the document already
  /// prints its own labels, which is the bank-form case.
  String label = '';

  /// Point size for [label]. 0 lets the backend choose.
  double labelSize = 0;

  /// Decimal places for a number field; null means none.
  int? decimalPlaces;

  /// Thousands separator for a number field.
  bool groupDigits = false;

  /// Which side of the field the caption sits on.
  engine.LabelPosition labelPosition = engine.LabelPosition.right;

  String tooltip = '';
  bool readOnly = false;
  int maxLength = 0; // 0 = no cap
  bool comb = false;
  engine.TextAlignment alignment = engine.TextAlignment.left;
  bool multiSelect = false;
  String validationPattern = '';

  /// Bounds the engine's runtime already enforces but the inspector never exposed, so a number
  /// field could not be constrained from the UI at all.
  String minValue = '';
  String maxValue = '';
  String minLength = '';

  /// Date display format, written into the PDF as the field's format action. Without one a date
  /// field was just a text box and every filler typed a different shape of date.
  String dateFormat = defaultDateFormat;
  /// What the author typed in the inspector, shown back to them verbatim.
  ///
  /// The authoritative link is [conditionRef] / [calcRefs]: those hold the resolved **id**,
  /// captured the moment the name is entered. Resolving at save time instead meant that
  /// renaming the target first left the lookup with nothing to find, and the rule silently
  /// degraded to a dangling reference.
  String conditionField = '';
  engine.ConditionOperator conditionOperator = engine.ConditionOperator.equals;
  String conditionValue = '';
  engine.CalculationFunction calcFunction = engine.CalculationFunction.sum;
  /// Comma-separated field names feeding the calculation, as typed.
  String calcFields = '';

  /// Resolved reference for [conditionField], captured when it was entered.
  engine.FieldRef? conditionRef;

  /// Resolved references for [calcFields], captured when they were entered.
  List<engine.FieldRef> calcRefs = const [];

  // ── Appearance and behaviour ────────────────────────────────────────────────────
  // Nested value objects, matching how they are stored and how the engine models them, so
  // eighteen more loose fields do not join the thirty already on this class.

  /// Border, background, text colour, font and rotation. Previously hardcoded in the API.
  engine.FieldAppearance appearance = const engine.FieldAppearance();

  /// Flags that change behaviour without changing the value.
  engine.FieldBehaviour behaviour = const engine.FieldBehaviour();

  /// What each option exports where that differs from what it shows — "GB" for
  /// "United Kingdom". Only sent when it lines up with [options].
  List<String> optionValues = [];

  /// What a push button does: submit, reset, print or uri.
  String buttonAction = 'reset';

  /// Submit or link target for [buttonAction].
  String buttonTarget = '';

  /// Text on a button's face; falls back to [label].
  String caption = '';

  /// [id] is passed only when rebuilding a field from a saved schema (draft restore, undo).
  /// Conditions and calculations point at ids, so minting a fresh one there left every rule
  /// dangling after a restore.
  EditorField({required this.type, required this.rect, required this.name, String? id})
      : id = id ?? UniqueKey().toString();

  /// Rebuilds a field from its schema form, keeping its id. [nameOf] turns a stored reference
  /// back into the name shown in the inspector.
  factory EditorField.fromModel(
    engine.FormFieldModel f,
    FieldType type,
    String Function(engine.FieldRef ref) nameOf, {
    bool keepId = true,
  }) {
    final calc = f.calculation?.fields ?? const <engine.FieldRef>[];
    return EditorField(
      id: keepId ? f.id : null,
      type: type,
      rect: Rect.fromLTWH(f.rect.left, f.rect.top, f.rect.width, f.rect.height),
      name: f.name,
    )
      ..value = f.value
      ..options = List<String>.from(f.options)
      ..group = f.group
      ..exportValue = f.exportValue
      ..fontSize = f.fontSize
      ..required = f.required
      ..checked = f.checked
      ..label = f.label
      ..labelSize = f.labelSize
      ..decimalPlaces = f.decimalPlaces
      ..groupDigits = f.groupDigits
      ..labelPosition = f.labelPosition
      ..tooltip = f.tooltip
      ..readOnly = f.readOnly
      ..maxLength = f.maxLength ?? 0
      ..comb = f.comb
      ..alignment = f.alignment
      ..multiSelect = f.multiSelect
      ..validationPattern = f.validation.pattern ?? ''
      ..minValue = f.validation.min?.toString() ?? ''
      ..maxValue = f.validation.max?.toString() ?? ''
      ..minLength = f.validation.minLength?.toString() ?? ''
      ..dateFormat = f.dateFormat.isEmpty ? defaultDateFormat : f.dateFormat
      ..conditionRef = f.condition?.parent
      ..conditionField = f.condition == null ? '' : nameOf(f.condition!.parent)
      ..conditionOperator = f.condition?.operator ?? engine.ConditionOperator.equals
      ..conditionValue = f.condition?.value ?? ''
      ..calcFunction = f.calculation?.function ?? engine.CalculationFunction.sum
      ..calcRefs = List<engine.FieldRef>.from(calc)
      ..calcFields = calc.map(nameOf).join(', ')
      ..appearance = f.appearance
      ..behaviour = f.behaviour
      ..optionValues = List<String>.from(f.optionValues)
      ..buttonAction = f.buttonAction.isEmpty ? 'reset' : f.buttonAction
      ..buttonTarget = f.buttonTarget
      ..caption = f.caption;
  }

  static const defaultDateFormat = 'dd/mm/yyyy';

  /// This field as the engine models it, on [page].
  engine.FormFieldModel toModel(int page) => engine.FormFieldModel(
        id: id,
        typeId: type.wire,
        page: page,
        rect: engine.FractionalRect(rect.left, rect.top, rect.width, rect.height),
        name: name,
        value: value,
        options: List<String>.from(options),
        group: group,
        exportValue: exportValue,
        fontSize: fontSize,
        required: required,
        checked: checked,
        label: label,
        labelSize: labelSize,
        decimalPlaces: decimalPlaces,
        groupDigits: groupDigits,
        labelPosition: labelPosition,
        tooltip: tooltip,
        readOnly: readOnly,
        maxLength: maxLength > 0 ? maxLength : null,
        comb: comb,
        alignment: alignment,
        multiSelect: multiSelect,
        format: formFieldTypes.lookup(type.wire)?.defaultFormat ?? engine.TextFormat.none,
        dateFormat: type == FieldType.date ? dateFormat : '',
        validation: engine.FieldValidation(
          pattern: validationPattern.isEmpty ? null : validationPattern,
          min: num.tryParse(minValue.trim()),
          max: num.tryParse(maxValue.trim()),
          minLength: int.tryParse(minLength.trim()),
        ),
        // Rules are stored by id, resolved when typed, so a later rename cannot rewire them.
        condition: conditionRef == null
            ? null
            : engine.VisibilityCondition(
                parent: conditionRef!, operator: conditionOperator, value: conditionValue),
        calculation: calcRefs.isEmpty
            ? null
            : engine.Calculation(function: calcFunction, fields: calcRefs),
        appearance: appearance,
        behaviour: behaviour,
        optionValues: List<String>.from(optionValues),
        buttonAction: type == FieldType.pushbutton ? buttonAction : '',
        buttonTarget: type == FieldType.pushbutton ? buttonTarget : '',
        caption: type == FieldType.pushbutton ? caption : '',
      );

  /// Points this field's rules at [toId] wherever they pointed at [fromId].
  ///
  /// A rule on a radio group holds one option's id; when that option is deleted the rule is
  /// moved to a surviving option, which is the same PDF field.
  void repointRefs(String fromId, String toId) {
    final cond = conditionRef;
    if (cond != null && cond.id == fromId) conditionRef = engine.FieldRef(toId, cond.name);
    if (calcRefs.any((r) => r.id == fromId)) {
      calcRefs = [for (final r in calcRefs) r.id == fromId ? engine.FieldRef(toId, r.name) : r];
    }
  }

  /// A full copy with a new id, at [rect] and called [name].
  ///
  /// Goes through the schema form so every property is carried, including ones added later;
  /// the hand-written copy it replaced silently dropped appearance, behaviour and button setup.
  EditorField copyAs({required Rect rect, required String name}) {
    return EditorField.fromModel(toModel(1), type, (r) => r.name ?? r.id, keepId: false)
      ..conditionField = conditionField
      ..calcFields = calcFields
      ..rect = rect
      ..name = name;
  }
}
