import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/pages/form-editor/editor_field.dart';
import 'package:pdf_craft/pages/form-editor/field_inspector.dart';
import 'package:pdf_craft/pages/form-editor/form_field_type.dart';

EditorField _field(FieldType type, String name) =>
    EditorField(type: type, rect: const Rect.fromLTWH(0.1, 0.1, 0.2, 0.05), name: name);

/// Pumps the inspector for [field] among [others], with [section] expanded when given.
Future<void> _pump(WidgetTester tester, EditorField field,
    {List<EditorField> others = const [], String? section}) async {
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
        onBeforeEdit: (_) {},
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
}
