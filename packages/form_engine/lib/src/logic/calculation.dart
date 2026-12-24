/// Computed fields: a field whose value is derived from others.
///
/// The five functions match the ones every PDF reader already implements through
/// `AFSimple_Calculate`, so the same rule can be written into the document for desktop
/// readers while the app computes it itself for the mobile ones that ignore script.
library;

import '../model/field_ref.dart';

enum CalculationFunction {
  sum,
  average,
  product,
  min,
  max;

  /// Name used by the PDF's own AFSimple_Calculate helper.
  String get acrobatName => switch (this) {
        CalculationFunction.sum => 'SUM',
        CalculationFunction.average => 'AVG',
        CalculationFunction.product => 'PRD',
        CalculationFunction.min => 'MIN',
        CalculationFunction.max => 'MAX',
      };

  static CalculationFunction fromWire(String? name) => CalculationFunction.values
      .firstWhere((f) => f.name == name, orElse: () => CalculationFunction.sum);
}

class Calculation {
  final CalculationFunction function;

  /// The fields feeding the calculation, by **id**.
  final List<FieldRef> fields;

  const Calculation({this.function = CalculationFunction.sum, this.fields = const []});

  bool get isEmpty => fields.isEmpty;

  /// Computes the value, or null when nothing numeric is available.
  ///
  /// Non-numeric and missing entries are skipped rather than treated as zero: a total that
  /// silently counts an empty box as 0 in a PRODUCT would always be 0.
  num? evaluate(Map<String, String> values) {
    final numbers = <num>[];
    for (final ref in fields) {
      final parsed = parseFormNumber(values[ref.id]);
      if (parsed != null) numbers.add(parsed);
    }
    if (numbers.isEmpty) return null;
    return switch (function) {
      CalculationFunction.sum => numbers.reduce((a, b) => a + b),
      CalculationFunction.average => numbers.reduce((a, b) => a + b) / numbers.length,
      CalculationFunction.product => numbers.reduce((a, b) => a * b),
      CalculationFunction.min => numbers.reduce((a, b) => a < b ? a : b),
      CalculationFunction.max => numbers.reduce((a, b) => a > b ? a : b),
    };
  }

  Map<String, Object?> toJson() =>
      {'function': function.name, 'fields': fields.map((f) => f.toJson()).toList()};

  static Calculation fromJson(Map<String, Object?> json) => Calculation(
        function: CalculationFunction.fromWire(json['function'] as String?),
        // Entries may be bare strings in pre-id drafts; FieldRef handles both shapes.
        fields: (json['fields'] as List?)?.map(FieldRef.fromJson).toList() ?? const [],
      );
}

/// A number as a filler types it: grouping commas ("1,00,000", "1,000") are ignored. Null when
/// the text is not a number.
num? parseFormNumber(String? raw) {
  final text = (raw ?? '').trim().replaceAll(',', '');
  return text.isEmpty ? null : num.tryParse(text);
}
