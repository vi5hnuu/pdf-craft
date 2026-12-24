import 'package:flutter_test/flutter_test.dart';
import 'package:form_engine/form_engine.dart' as engine;
import 'package:pdf_craft/models/fillable_field.dart';

void main() {
  test('get-form-fields JSON becomes a field the runtime can evaluate', () {
    final fields = [
      FillableField.fromJson({'name': 'a', 'type': 'number'}),
      FillableField.fromJson({
        'name': 'total',
        'type': 'number',
        'calculation': {'function': 'SUM', 'fields': ['a']},
        'condition': {'parent': 'a', 'operator': 'isNotEmpty', 'value': ''},
      }),
    ];
    final runtime = engine.FormRuntime(engine.FormSchema(fields: [for (final f in fields) f.toEngine()]));
    expect(runtime.visibleFields({}).map((f) => f.id), ['a']);
    expect(runtime.applyCalculations({'a': '4'})['total'], '4');
  });

  test('labels prefer the tooltip and otherwise read the name', () {
    expect(FillableField.fromJson({'name': 'applicant_name'}).label, 'Applicant name');
    expect(FillableField.fromJson({'name': 'txtEmailAddress'}).label, 'Email address');
    expect(FillableField.fromJson({'name': 'x', 'tooltip': 'Your PAN'}).label, 'Your PAN');
  });

  test('date masks format and parse', () {
    final d = DateTime(2026, 3, 7);
    expect(DateMask.format(d, 'dd/mm/yyyy'), '07/03/2026');
    expect(DateMask.format(d, 'mmm d, yyyy'), 'Mar 7, 2026');
    expect(DateMask.parse('07/03/2026', 'dd/mm/yyyy'), d);
    expect(DateMask.parse('2026-03-07', 'yyyy-mm-dd'), d);
    expect(DateMask.parse('7 Mar 2026', 'd mmm yyyy'), d);
    expect(DateMask.parse('nonsense', 'dd/mm/yyyy'), isNull);
    expect(DateMask.format(d, 'mmmm d, yyyy'), 'March 7, 2026');
    expect(DateMask.parse('31/02/2024', 'dd/mm/yyyy'), isNull);
    expect(DateMask.parse('15/08/85', 'dd/mm/yy'), DateTime(1985, 8, 15));
    expect(DateMask.parse('(07.03.2026)', '(dd.mm.yyyy)'), d);
    expect(DateMask.parse('07x03.2026', 'dd.mm.yyyy'), isNull);
    expect(DateMask.format(d, 'DD/MM/YYYY'), '07/03/2026');
    expect(DateMask.format(d, 'Date'), '07/03/2026');
  });
}
