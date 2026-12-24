/// Editor for a dropdown or list field's choices.
library;

import 'package:flutter/material.dart';
import 'package:pdf_craft/l10n/l10n.dart';

/// One row per choice, with add and remove, and an optional exported value beside each.
///
/// Exported values used to be a separate comma-separated box that was silently discarded
/// whenever its count stopped matching the options (adding one option later was enough).
/// Editing them on the option's own row keeps the two in step by construction.
class OptionsEditor extends StatefulWidget {
  final List<String> options;

  /// What each option exports; empty when every option exports its own text.
  final List<String> values;

  /// Called with the non-empty options and, aligned with them, their exported values (or an
  /// empty list when none differs from its label).
  final void Function(List<String> options, List<String> values) onChanged;

  const OptionsEditor({
    super.key,
    required this.options,
    required this.values,
    required this.onChanged,
  });

  @override
  State<OptionsEditor> createState() => _OptionsEditorState();
}

class _OptionsEditorState extends State<OptionsEditor> {
  late final List<TextEditingController> _labels =
      widget.options.map((v) => TextEditingController(text: v)).toList();
  late final List<TextEditingController> _values = [
    for (var i = 0; i < widget.options.length; i++)
      TextEditingController(
          text: i < widget.values.length && widget.values[i] != widget.options[i]
              ? widget.values[i]
              : ''),
  ];
  late bool _showValues = _values.any((c) => c.text.isNotEmpty);

  @override
  void dispose() {
    for (final c in [..._labels, ..._values]) {
      c.dispose();
    }
    super.dispose();
  }

  void _emit() {
    final options = <String>[];
    final values = <String>[];
    for (var i = 0; i < _labels.length; i++) {
      final label = _labels[i].text.trim();
      if (label.isEmpty) continue;
      final value = _values[i].text.trim();
      options.add(label);
      values.add(_showValues && value.isNotEmpty ? value : label);
    }
    final differs = [for (var i = 0; i < options.length; i++) values[i] != options[i]].any((d) => d);
    widget.onChanged(options, differs ? values : const []);
  }

  void _add() {
    setState(() {
      _labels.add(TextEditingController());
      _values.add(TextEditingController());
    });
    _emit();
  }

  void _removeAt(int i) {
    setState(() {
      _labels.removeAt(i).dispose();
      _values.removeAt(i).dispose();
    });
    _emit();
  }

  InputDecoration _decoration(String hint) => InputDecoration(
        isDense: true,
        hintText: hint,
        border: const OutlineInputBorder(),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = L10n.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(l.optionsTitle, style: theme.textTheme.bodySmall),
      const SizedBox(height: 4),
      for (int i = 0; i < _labels.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            Expanded(
              flex: 3,
              child: TextField(
                controller: _labels[i],
                style: const TextStyle(fontSize: 14),
                decoration: _decoration(l.optionHint(i + 1)),
                onChanged: (_) => _emit(),
              ),
            ),
            if (_showValues) ...[
              const SizedBox(width: 6),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _values[i],
                  style: const TextStyle(fontSize: 14),
                  decoration: _decoration(l.optionExportValueHint),
                  onChanged: (_) => _emit(),
                ),
              ),
            ],
            IconButton(
              icon: const Icon(Icons.remove_circle_outline, size: 20),
              tooltip: l.removeOption,
              color: theme.colorScheme.error,
              onPressed: () => _removeAt(i),
            ),
          ]),
        ),
      Wrap(spacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        TextButton.icon(
          icon: const Icon(Icons.add, size: 18),
          label: Text(l.addOption),
          onPressed: _add,
        ),
        FilterChip(
          label: Text(l.optionExportValues),
          tooltip: l.optionExportValuesHint,
          selected: _showValues,
          onSelected: (v) {
            setState(() => _showValues = v);
            _emit();
          },
        ),
      ]),
    ]);
  }
}
