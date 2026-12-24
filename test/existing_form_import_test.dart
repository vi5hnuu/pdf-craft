import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:form_engine/form_engine.dart' as engine;
import 'package:pdf_craft/pages/form-editor/existing_form_import.dart';
import 'package:pdf_craft/pages/form-editor/form_field_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a radio group becomes one editor field per option, and rules link by id', () {
    final rect = {'left': 0.1, 'top': 0.1, 'width': 0.05, 'height': 0.05};
    final pages = ExistingFormImport.fromJson([
      {
        'name': 'plan',
        'type': 'radio',
        'value': 'pro',
        'widgets': [
          {'on_value': 'basic', 'page': 0, 'rect': rect},
          {'on_value': 'pro', 'page': 1, 'rect': rect},
        ],
      },
      {'name': 'a', 'type': 'number', 'page': 0, 'rect': rect},
      {
        'name': 'total',
        'type': 'number',
        'page': 0,
        'rect': rect,
        'calculation': {'function': 'SUM', 'fields': ['a']},
        'condition': {'parent': 'plan', 'operator': 'equals', 'value': 'pro'},
      },
    ]);

    expect(pages[1]!.where((f) => f.type == FieldType.radio).single.exportValue, 'basic');
    final pro = pages[2]!.single;
    expect(pro.group, 'plan');
    expect(pro.checked, isTrue);
    final a = pages[1]!.firstWhere((f) => f.name == 'a');
    final total = pages[1]!.firstWhere((f) => f.name == 'total');
    expect(total.calcRefs.single.id, a.id);
    expect(total.conditionRef!.id, pages[1]!.first.id);
  });

  test('dotted names are made valid and unique, and rules still resolve by the original name', () {
    final rect = {'left': 0.1, 'top': 0.1, 'width': 0.05, 'height': 0.05};
    final pages = ExistingFormImport.fromJson([
      {'name': 'form[0].a[0]', 'type': 'number', 'page': 0, 'rect': rect},
      {'name': 'form[0]_a[0]', 'type': 'text', 'page': 0, 'rect': rect},
      {
        'name': 'form[0].pick[0]',
        'type': 'radio',
        'widgets': [
          {'on_value': 'x', 'page': 0, 'rect': rect},
        ],
      },
      {
        'name': 'form[0].total[0]',
        'type': 'number',
        'page': 0,
        'rect': rect,
        'calculation': {'function': 'SUM', 'fields': ['form[0].a[0]']},
        'condition': {'parent': 'form[0].pick[0]', 'operator': 'equals', 'value': 'x'},
      },
    ]);
    final fields = pages[1]!;
    final names = fields.map((f) => f.type.isGrouped ? f.group : f.name).toList();
    expect(names.every(engine.isValidPdfFieldName), isTrue);
    expect(names.toSet(), hasLength(names.length));
    final a = fields.firstWhere((f) => f.name == 'form[0]_a[0]' && f.type == FieldType.number);
    expect(fields.where((f) => f.name == 'form[0]_a[0]_2'), hasLength(1));
    final total = fields.firstWhere((f) => f.name == 'form[0]_total[0]');
    expect(total.calcRefs.single.id, a.id);
    expect(total.calcFields, 'form[0]_a[0]');
    final pick = fields.firstWhere((f) => f.type == FieldType.radio);
    expect(pick.group, 'form[0]_pick[0]');
    expect(total.conditionRef!.id, pick.id);
    expect(total.conditionField, 'form[0]_pick[0]');
  });

  test('password and editable flags survive the import', () {
    final rect = {'left': 0.1, 'top': 0.1, 'width': 0.05, 'height': 0.05};
    final pages = ExistingFormImport.fromJson([
      {'name': 'pin', 'type': 'text', 'page': 0, 'rect': rect, 'password': true},
      {'name': 'city', 'type': 'dropdown', 'page': 0, 'rect': rect, 'editable': true},
    ]);
    expect(pages[1]!.first.behaviour.password, isTrue);
    expect(pages[1]!.last.behaviour.editable, isTrue);
  });

  test('mayHaveForm finds the AcroForm marker and reports a plain file as formless', () async {
    final dir = await Directory.systemTemp.createTemp('form_scan');
    addTearDown(() => dir.delete(recursive: true));
    final withForm = File('${dir.path}/a.pdf')..writeAsStringSync('%PDF-1.7 << /AcroForm 5 0 R >>');
    final plain = File('${dir.path}/b.pdf')..writeAsStringSync('%PDF-1.7 << /Pages 2 0 R >>');
    expect(await ExistingFormImport.mayHaveForm(withForm), isTrue);
    expect(await ExistingFormImport.mayHaveForm(plain), isFalse);
    expect(await ExistingFormImport.mayHaveForm(File('${dir.path}/missing.pdf')), isFalse);
  });
}
