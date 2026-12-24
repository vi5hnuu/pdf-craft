/// Turns a PDF's existing form, as get-form-fields describes it, into editor fields.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:form_engine/form_engine.dart' as engine;
import 'package:pdf_craft/pages/form-editor/editor_field.dart';
import 'package:pdf_craft/pages/form-editor/form_field_type.dart';

abstract final class ExistingFormImport {
  /// Whether [file] looks like it carries a form, without a network round trip.
  ///
  /// A byte scan for the AcroForm dictionary, only used to decide whether to offer loading the
  /// fields, which then asks the server for the real answer. Run on a background isolate: the
  /// whole file is read and scanned, which janked the editor's opening on a large PDF.
  static Future<bool> mayHaveForm(File file) {
    final path = file.path;
    return Isolate.run(() => _containsAcroForm(path));
  }

  static bool _containsAcroForm(String path) {
    try {
      final bytes = File(path).readAsBytesSync();
      const marker = '/AcroForm';
      final codes = marker.codeUnits;
      outer:
      for (var i = 0; i <= bytes.length - codes.length; i++) {
        for (var j = 0; j < codes.length; j++) {
          if (bytes[i + j] != codes[j]) continue outer;
        }
        return true;
      }
    } catch (_) {
      // Unreadable here means the editor will fail to open it too; nothing to offer.
    }
    return false;
  }

  static FieldType _type(String? wire) =>
      FieldType.values.firstWhere((t) => t.wire == wire, orElse: () => FieldType.text);

  static Rect? _rect(Object? raw) {
    if (raw is! Map) return null;
    double v(String k) => (raw[k] as num?)?.toDouble() ?? 0;
    final r = Rect.fromLTWH(v('left'), v('top'), v('width'), v('height'));
    return r.width > 0 && r.height > 0 ? r : null;
  }

  static List<String> _strings(Object? raw) =>
      raw is List ? raw.map((e) => e.toString()).toList() : <String>[];

  /// [raw] as a name the editor accepts, distinct from everything in [taken], which it joins.
  ///
  /// The backend reports fully-qualified names, and an Acrobat or LiveCycle form nests every
  /// field ("topmostSubform[0].Page1[0].f1[0]"). A dot is not allowed in a partial name, so
  /// left as is every imported field failed the name check and Create was blocked.
  static String uniqueName(String raw, Set<String> taken) {
    final base = raw.trim().isEmpty ? 'field' : raw.trim().replaceAll('.', '_');
    var name = base;
    for (var n = 2; taken.contains(name); n++) {
      name = '${base}_$n';
    }
    taken.add(name);
    return name;
  }

  /// Editor fields by 1-based page. Signature fields and buttons come across too; only their
  /// position and flags, since their faces cannot be edited here.
  static Map<int, List<EditorField>> fromJson(List<Map<String, dynamic>> fields) {
    final byPage = <int, List<EditorField>>{};
    // Keyed by the backend's own name, which is what its rules refer to.
    final idByName = <String, String>{};
    final pdfNameByName = <String, String>{};
    final taken = <String>{};
    final rules = <(EditorField, Map<String, dynamic>)>[];

    void add(int page, EditorField f, Map<String, dynamic> json, String pdfName) {
      byPage.putIfAbsent(page, () => []).add(f);
      idByName.putIfAbsent(json['name'].toString(), () => f.id);
      pdfNameByName.putIfAbsent(json['name'].toString(), () => pdfName);
      rules.add((f, json));
    }

    EditorField base(FieldType type, Rect rect, String name, Map<String, dynamic> json) =>
        EditorField(type: type, rect: rect, name: name)
          ..required = json['required'] == true
          ..readOnly = json['read_only'] == true
          ..tooltip = json['tooltip']?.toString() ?? ''
          ..value = json['value']?.toString() ?? ''
          ..behaviour = engine.FieldBehaviour(
            password: json['password'] == true,
            editable: json['editable'] == true,
          );

    for (final json in fields) {
      final original = json['name']?.toString() ?? '';
      if (original.isEmpty) continue;
      final name = uniqueName(original, taken);
      final type = _type(json['type']?.toString());
      if (type == FieldType.radio) {
        final widgets = (json['widgets'] as List?)?.whereType<Map>() ?? const <Map>[];
        var i = 0;
        for (final w in widgets) {
          final rect = _rect(w['rect']);
          if (rect == null) continue;
          i++;
          final onValue = w['on_value']?.toString() ?? 'option_$i';
          final f = base(type, rect, '${name}_$i', json)
            ..group = name
            ..exportValue = onValue
            ..checked = json['value']?.toString() == onValue
            ..value = '';
          add(((w['page'] as num?)?.toInt() ?? 0) + 1, f, json, name);
        }
        continue;
      }
      final rect = _rect(json['rect']);
      if (rect == null) continue;
      final f = base(type, rect, name, json)
        ..options = _strings(json['options'])
        ..optionValues = _strings(json['option_values'])
        ..multiSelect = json['multi_select'] == true
        ..maxLength = (json['max_length'] as num?)?.toInt() ?? 0
        ..comb = json['comb'] == true
        ..decimalPlaces = (json['decimals'] as num?)?.toInt();
      if (f.optionValues.length != f.options.length ||
          List.generate(f.options.length, (i) => f.options[i] == f.optionValues[i]).every((same) => same)) {
        f.optionValues = [];
      }
      if (type == FieldType.checkbox) {
        final on = json['on_value']?.toString() ?? 'Yes';
        f
          ..exportValue = on == 'Yes' ? '' : on
          ..checked = f.value.isNotEmpty && f.value != 'Off'
          ..value = ''
          ..group = '${name}_group';
      }
      if (type == FieldType.date) {
        final mask = json['date_format']?.toString();
        if (mask != null && mask.isNotEmpty) f.dateFormat = mask;
      }
      add(((json['page'] as num?)?.toInt() ?? 0) + 1, f, json, name);
    }

    // Rules name fields; the editor links them by id.
    for (final (f, json) in rules) {
      final calc = json['calculation'];
      if (calc is Map && calc['fields'] is List) {
        f.calcFunction = engine.CalculationFunction.values.firstWhere(
            (c) => c.acrobatName == calc['function'],
            orElse: () => engine.CalculationFunction.sum);
        f.calcRefs = [
          for (final n in calc['fields'] as List)
            engine.FieldRef(idByName[n.toString()] ?? n.toString(),
                pdfNameByName[n.toString()] ?? n.toString()),
        ];
        f.calcFields = f.calcRefs.map((r) => r.name).join(', ');
      }
      final cond = json['condition'];
      if (cond is Map && cond['parent'] != null) {
        final parent = cond['parent'].toString();
        final parentName = pdfNameByName[parent] ?? parent;
        f
          ..conditionRef = engine.FieldRef(idByName[parent] ?? parent, parentName)
          ..conditionField = parentName
          ..conditionOperator = engine.ConditionOperator.fromWire(cond['operator']?.toString())
          ..conditionValue = cond['value']?.toString() ?? '';
      }
    }
    return byPage;
  }
}
