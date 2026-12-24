import 'package:flutter_test/flutter_test.dart';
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
}
