import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:form_engine/form_engine.dart' as engine;
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/pages/form-editor/editor_field.dart';
import 'package:pdf_craft/pages/form-editor/field_inspector.dart';
import 'package:pdf_craft/pages/form-editor/form_field_type.dart';

EditorField _field(FieldType type, String name) =>
    EditorField(type: type, rect: const Rect.fromLTWH(0.1, 0.1, 0.2, 0.05), name: name);

/// Pumps the inspector for [field] among [others], with [section] expanded when given.
Future<void> _pump(WidgetTester tester, EditorField field,
    {List<EditorField> others = const [],
    String? section,
    ValueChanged<String>? onBeforeEdit,
    ValueChanged<String>? onBeforeTyping}) async {
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: FieldInspector(
        field: field,
        rectInPoints: const Rect.fromLTWH(10, 10, 100, 20),
        onRectChanged: (_) {},
        sizesOfOtherFields: const {},
        onBeforeEdit: onBeforeEdit ?? (_) {},
        onBeforeTyping: onBeforeTyping ?? (_) {},
        allFields: () => [field, ...others],
        onAddOption: (_) {},
        optionsInGroup: (_) => 1,
        groupLetter: (_) => 'A',
        pagePoints: const Size(595, 842),
        groupSiblings: (_) => const [],
        onTypeChanged: () {},
        onClose: () {},
      ),
    ),
  ));
  if (section != null) {
    await tester.tap(find.text(section));
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('an imported date mask that is not a preset is shown, not asserted on',
      (tester) async {
    final f = _field(FieldType.date, 'dob')..dateFormat = 'm/d/yyyy';
    await _pump(tester, f, section: 'Appearance');
    expect(tester.takeException(), isNull);
    expect(find.text('m/d/yyyy'), findsOneWidget);
  });

  testWidgets('imported decimal places beyond the presets are shown', (tester) async {
    final f = _field(FieldType.number, 'amount')..decimalPlaces = 5;
    await _pump(tester, f, section: 'Rules');
    expect(tester.takeException(), isNull);
    expect(find.text('5'), findsOneWidget);
  });

  testWidgets('an imported operator that a choice target does not offer is still shown',
      (tester) async {
    final box = _field(FieldType.checkbox, 'agree');
    final f = _field(FieldType.text, 'why')
      ..conditionRef = engine.FieldRef(box.id, 'agree')
      ..conditionField = 'agree'
      ..conditionOperator = engine.ConditionOperator.greaterThan;
    await _pump(tester, f, others: [box], section: 'Logic');
    expect(tester.takeException(), isNull);
  });

  testWidgets('picking a choice target resets an operator it does not support', (tester) async {
    final amount = _field(FieldType.number, 'amount');
    final box = _field(FieldType.checkbox, 'agree');
    final f = _field(FieldType.text, 'why')
      ..conditionRef = engine.FieldRef(amount.id, 'amount')
      ..conditionField = 'amount'
      ..conditionOperator = engine.ConditionOperator.greaterThan;
    await _pump(tester, f, others: [amount, box], section: 'Logic');
    await tester.tap(find.text('amount').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('agree').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(f.conditionRef!.id, box.id);
    expect(f.conditionOperator, engine.ConditionOperator.equals);
  });

  testWidgets('repeated options are flagged and do not crash the default picker',
      (tester) async {
    final f = _field(FieldType.dropdown, 'city')..options = ['Pune', 'Pune', 'Delhi'];
    await _pump(tester, f);
    expect(tester.takeException(), isNull);
    expect(find.text('Same as another option'), findsNWidgets(2));
  });

  testWidgets('a condition on radio options sharing an on-state lists that value once',
      (tester) async {
    final a = _field(FieldType.radio, 'plan_1')
      ..group = 'plan'
      ..exportValue = 'x';
    final b = _field(FieldType.radio, 'plan_2')
      ..group = 'plan'
      ..exportValue = 'x';
    final f = _field(FieldType.text, 'why')
      ..conditionRef = engine.FieldRef(a.id, 'plan')
      ..conditionField = 'plan'
      ..conditionValue = 'x';
    await _pump(tester, f, others: [a, b], section: 'Logic');
    expect(tester.takeException(), isNull);
  });

  testWidgets('taps are reported as discrete edits and keystrokes as typing', (tester) async {
    final edits = <String>[];
    final typed = <String>[];
    final f = _field(FieldType.text, 'name');
    await _pump(tester, f, onBeforeEdit: edits.add, onBeforeTyping: typed.add);
    await tester.tap(find.text('Required'));
    await tester.enterText(find.widgetWithText(TextField, 'name'), 'full_name');
    expect(edits, hasLength(1));
    expect(typed, isNotEmpty);
  });

  testWidgets('turning a validation preset off removes the length it set', (tester) async {
    final f = _field(FieldType.text, 'pin');
    await _pump(tester, f, section: 'Rules');
    await tester.tap(find.text('PIN code'));
    await tester.pump();
    expect(f.maxLength, engine.ValidationPreset.pinCode.maxLength);
    await tester.tap(find.text('PIN code'));
    await tester.pump();
    expect(f.maxLength, 0);
    expect(f.validationPattern, isEmpty);
  });
}
