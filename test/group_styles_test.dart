import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_craft/pages/form-editor/editor_field.dart';
import 'package:pdf_craft/pages/form-editor/form_field_type.dart';
import 'package:pdf_craft/pages/form-editor/group_styles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  EditorField radio(String group) => EditorField(
      type: FieldType.radio, rect: const Rect.fromLTWH(0, 0, 0.1, 0.1), name: '${group}_x')
    ..group = group;

  test('groups are lettered and coloured in the order they first appear', () {
    final styles = GroupStyles([radio('b'), radio('a'), radio('b')]);
    expect(styles.groups, ['b', 'a']);
    expect(styles.letter('b'), 'A');
    expect(styles.letter('a'), 'B');
    expect(styles.color('a'), GroupStyles.palette[1]);
    expect(styles.letter('missing'), '?');
  });
}
