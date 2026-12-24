/// Pickers for a field's visibility condition and calculation.
///
/// Both used to be free-text boxes for field names: a typo produced a rule pointing at nothing,
/// and the author had to know that a checkbox's value is "Yes" or "Off" to write a condition on
/// one. Choosing from the fields actually on the form removes both problems.
library;

import 'package:flutter/material.dart';
import 'package:form_engine/form_engine.dart' as engine;
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/pages/form-editor/editor_field.dart';
import 'package:pdf_craft/pages/form-editor/form_field_type.dart';

/// A field as rules address it: by its PDF name, which for a radio option is its group.
class RuleTarget {
  final String pdfName;
  final List<EditorField> members;

  RuleTarget(this.pdfName, this.members);

  EditorField get first => members.first;
  FieldType get type => first.type;

  /// The values the field can hold, with what to call each, or null when it is free text.
  ///
  /// Each value once: two options exporting the same value are one choice to a rule, and a
  /// repeated value would crash the picker built from this list.
  List<(String value, String label)>? choices(AppLocalizations l) {
    final seen = <String>{};
    return _allChoices(l)?.where((c) => seen.add(c.$1)).toList();
  }

  List<(String value, String label)>? _allChoices(AppLocalizations l) => switch (type) {
        FieldType.checkbox => [
            (first.exportValue.isEmpty ? 'Yes' : first.exportValue, l.conditionChecked),
            ('Off', l.conditionUnchecked),
          ],
        FieldType.radio => [
            for (final m in members)
              (
                m.exportValue.isEmpty ? m.name : m.exportValue,
                m.label.isNotEmpty ? m.label : (m.exportValue.isEmpty ? m.name : m.exportValue),
              ),
          ],
        FieldType.dropdown || FieldType.listbox => [
            for (var i = 0; i < first.options.length; i++)
              (
                i < first.optionValues.length ? first.optionValues[i] : first.options[i],
                first.options[i],
              ),
          ],
        _ => null,
      };

  /// Every field on the form other than [self], grouped as the PDF sees them.
  static List<RuleTarget> from(Iterable<EditorField> fields, EditorField self) {
    final byName = <String, List<EditorField>>{};
    for (final f in fields) {
      if (f.id == self.id) continue;
      final name = f.type.isGrouped ? f.group : f.name;
      if (name.trim().isEmpty) continue;
      byName.putIfAbsent(name, () => []).add(f);
    }
    return [for (final e in byName.entries) RuleTarget(e.key, e.value)];
  }
}

/// "Show this field when <field> <operator> <value>".
class ConditionEditor extends StatefulWidget {
  final EditorField field;
  final List<RuleTarget> targets;

  /// Applies a change, letting the host snapshot it for undo first. `typing` marks a
  /// keystroke, which the host folds into the previous one.
  final void Function(String property, VoidCallback change, {bool typing}) onEdit;

  const ConditionEditor({
    super.key,
    required this.field,
    required this.targets,
    required this.onEdit,
  });

  @override
  State<ConditionEditor> createState() => _ConditionEditorState();
}

class _ConditionEditorState extends State<ConditionEditor> {
  late final _value = TextEditingController(text: widget.field.conditionValue);

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  RuleTarget? get _target {
    final ref = widget.field.conditionRef;
    if (ref == null) return null;
    for (final t in widget.targets) {
      if (t.members.any((m) => m.id == ref.id)) return t;
    }
    return null;
  }

  bool get _needsValue => !{
        engine.ConditionOperator.isEmpty,
        engine.ConditionOperator.isNotEmpty,
      }.contains(widget.field.conditionOperator);

  void _edit(String property, VoidCallback change) {
    widget.onEdit(property, change);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final theme = Theme.of(context);
    final f = widget.field;
    final target = _target;
    final dangling = f.conditionRef != null && target == null;
    final choices = target?.choices(l);
    const decoration = InputDecoration(isDense: true, border: OutlineInputBorder());

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(l.conditionShowWhen, style: theme.textTheme.bodySmall),
      const SizedBox(height: 4),
      DropdownButtonFormField<String>(
        isExpanded: true,
        initialValue: target?.pdfName ?? '',
        decoration: decoration.copyWith(
          labelText: l.conditionFieldName,
          errorText: dangling ? l.conditionTargetMissing(f.conditionField) : null,
        ),
        items: [
          DropdownMenuItem(value: '', child: Text(l.conditionAlways)),
          for (final t in widget.targets)
            DropdownMenuItem(
              value: t.pdfName,
              child: Row(children: [
                Icon(t.type.icon, size: 16),
                const SizedBox(width: 8),
                Expanded(child: Text(t.pdfName, overflow: TextOverflow.ellipsis)),
              ]),
            ),
        ],
        onChanged: (name) => _edit('condition', () {
          final picked = widget.targets.where((t) => t.pdfName == name).firstOrNull;
          f.conditionField = picked?.pdfName ?? '';
          f.conditionRef =
              picked == null ? null : engine.FieldRef(picked.first.id, picked.pdfName);
          // A value chosen for the previous field rarely means anything for the new one.
          final newChoices = picked?.choices(l);
          f.conditionValue = newChoices?.first.$1 ?? '';
          _value.text = f.conditionValue;
          // "contains" or "greater than" has no meaning against a fixed set of choices.
          if (newChoices != null && !_appliesToChoice(f.conditionOperator)) {
            f.conditionOperator = engine.ConditionOperator.equals;
          }
        }),
      ),
      if (target != null) ...[
        const SizedBox(height: 8),
        DropdownButtonFormField<engine.ConditionOperator>(
          // Rebuilt per target, so a reset operator shows as reset.
          key: ValueKey('op_${target.pdfName}'),
          initialValue: f.conditionOperator,
          isExpanded: true,
          decoration: decoration,
          items: [
            for (final o in engine.ConditionOperator.values)
              // An imported rule may already use another operator on a choice; it stays
              // listed so the rule is shown as it is rather than asserting.
              if (choices == null || _appliesToChoice(o) || o == f.conditionOperator)
                DropdownMenuItem(value: o, child: Text(_operatorLabel(l, o))),
          ],
          onChanged: (v) =>
              _edit('conditionOperator', () => f.conditionOperator = v ?? engine.ConditionOperator.equals),
        ),
        if (_needsValue) ...[
          const SizedBox(height: 8),
          if (choices != null)
            DropdownButtonFormField<String>(
              key: ValueKey(target.pdfName),
              isExpanded: true,
              initialValue: choices.any((c) => c.$1 == f.conditionValue) ? f.conditionValue : null,
              decoration: decoration.copyWith(labelText: l.conditionValue),
              items: [
                for (final c in choices)
                  DropdownMenuItem(value: c.$1, child: Text(c.$2, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => _edit('conditionValue', () => f.conditionValue = v ?? ''),
            )
          else
            TextField(
              controller: _value,
              style: const TextStyle(fontSize: 14),
              decoration: decoration.copyWith(labelText: l.conditionValue),
              onChanged: (v) =>
                  widget.onEdit('conditionValue', () => f.conditionValue = v, typing: true),
            ),
        ],
      ],
    ]);
  }

  static bool _appliesToChoice(engine.ConditionOperator o) =>
      o == engine.ConditionOperator.equals || o == engine.ConditionOperator.notEquals;

  static String _operatorLabel(AppLocalizations l, engine.ConditionOperator o) => switch (o) {
        engine.ConditionOperator.equals => l.opEquals,
        engine.ConditionOperator.notEquals => l.opNotEquals,
        engine.ConditionOperator.contains => l.opContains,
        engine.ConditionOperator.isEmpty => l.opIsEmpty,
        engine.ConditionOperator.isNotEmpty => l.opIsNotEmpty,
        engine.ConditionOperator.greaterThan => l.opGreaterThan,
        engine.ConditionOperator.lessThan => l.opLessThan,
      };
}

/// "This field is the <function> of <fields>".
class CalculationEditor extends StatelessWidget {
  final EditorField field;
  final List<RuleTarget> targets;
  final void Function(String property, VoidCallback change, {bool typing}) onEdit;

  const CalculationEditor({
    super.key,
    required this.field,
    required this.targets,
    required this.onEdit,
  });

  static const _numeric = {FieldType.number, FieldType.text};

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final theme = Theme.of(context);
    final f = field;
    final inputs = targets.where((t) => _numeric.contains(t.type)).toList();
    final selected = {for (final r in f.calcRefs) r.id};

    void toggle(RuleTarget t, bool on) => onEdit('calculation', () {
          final refs = [
            for (final r in f.calcRefs)
              if (r.id != t.first.id) r,
            if (on) engine.FieldRef(t.first.id, t.pdfName),
          ];
          f.calcRefs = refs;
          f.calcFields = refs.map((r) => r.name ?? r.id).join(', ');
        });

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(l.calcTitle, style: theme.textTheme.bodySmall),
      const SizedBox(height: 4),
      DropdownButtonFormField<engine.CalculationFunction>(
        initialValue: f.calcFunction,
        isExpanded: true,
        decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
        items: [
          for (final c in engine.CalculationFunction.values)
            DropdownMenuItem(value: c, child: Text(_calcLabel(l, c))),
        ],
        onChanged: (v) =>
            onEdit('calcFunction', () => f.calcFunction = v ?? engine.CalculationFunction.sum),
      ),
      const SizedBox(height: 6),
      Text(inputs.isEmpty ? l.calcNoInputs : l.calcPickInputs, style: theme.textTheme.bodySmall),
      const SizedBox(height: 4),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final t in inputs)
          FilterChip(
            label: Text(t.pdfName),
            selected: selected.contains(t.first.id),
            onSelected: (on) => toggle(t, on),
          ),
      ]),
    ]);
  }

  static String _calcLabel(AppLocalizations l, engine.CalculationFunction c) => switch (c) {
        engine.CalculationFunction.sum => l.calcSum,
        engine.CalculationFunction.average => l.calcAverage,
        engine.CalculationFunction.product => l.calcProduct,
        engine.CalculationFunction.min => l.calcMin,
        engine.CalculationFunction.max => l.calcMax,
      };
}
