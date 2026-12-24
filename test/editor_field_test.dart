import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:form_engine/form_engine.dart' as engine;
import 'package:pdf_craft/pages/form-editor/editor_field.dart';
import 'package:pdf_craft/pages/form-editor/form_field_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  EditorField field(FieldType type, String name) =>
      EditorField(type: type, rect: const Rect.fromLTWH(0.1, 0.1, 0.2, 0.05), name: name);

  test('round trip through the schema keeps ids, so rules still resolve', () {
    final a = field(FieldType.number, 'a');
    final total = field(FieldType.number, 'total')
      ..calcRefs = [engine.FieldRef(a.id, 'a')]
      ..conditionRef = engine.FieldRef(a.id, 'a');

    final restored = [a, total]
        .map((f) => EditorField.fromModel(f.toModel(1), f.type, (r) => r.name ?? r.id))
        .toList();

    expect(restored[0].id, a.id);
    expect(restored[1].calcRefs.single.id, restored[0].id);
    expect(restored[1].conditionRef!.id, restored[0].id);
    expect(restored[1].calcFields, 'a');
  });

  test('copyAs carries every property but gets a fresh id', () {
    final source = field(FieldType.pushbutton, 'b')
      ..appearance = const engine.FieldAppearance(borderColor: '#ff0000')
      ..buttonAction = 'uri'
      ..buttonTarget = 'https://example.com'
      ..caption = 'Go';
    final copy = source.copyAs(rect: const Rect.fromLTWH(0.3, 0.3, 0.2, 0.05), name: 'c');

    expect(copy.id, isNot(source.id));
    expect(copy.name, 'c');
    expect(copy.appearance.borderColor, '#ff0000');
    expect(copy.buttonAction, 'uri');
    expect(copy.buttonTarget, 'https://example.com');
    expect(copy.caption, 'Go');
  });

  test('repointRefs moves a condition and calculation inputs from one id to another', () {
    final a = field(FieldType.radio, 'plan_1');
    final b = field(FieldType.radio, 'plan_2');
    final other = field(FieldType.number, 'n');
    final f = field(FieldType.number, 'total')
      ..conditionRef = engine.FieldRef(a.id, 'plan')
      ..calcRefs = [engine.FieldRef(a.id, 'plan'), engine.FieldRef(other.id, 'n')];

    f.repointRefs(a.id, b.id);

    expect(f.conditionRef!.id, b.id);
    expect(f.conditionRef!.name, 'plan');
    expect(f.calcRefs.map((r) => r.id), [b.id, other.id]);
  });
}
