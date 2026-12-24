import 'package:form_engine/form_engine.dart' as engine;

/// How a fillable field is presented and what it holds.
enum FillKind { text, multiline, number, email, phone, date, checkbox, radio, dropdown, listbox, signature, button }

/// One field of an existing PDF form, as get-form-fields describes it.
///
/// Fields are identified by their fully-qualified PDF name, which is also the id used for the
/// form runtime, so conditions and calculations — which name fields — resolve directly.
class FillableField {
  final String name;
  final FillKind kind;
  final String? tooltip;

  /// Shown to the filler; [optionValues] are what the PDF records, aligned with these.
  final List<String> options;
  final List<String> optionValues;

  /// What a checkbox records when ticked.
  final String onValue;
  final bool required;
  final bool readOnly;
  final bool multiSelect;
  final bool editable;
  final bool password;
  final bool comb;
  final int? maxLength;
  final String dateFormat;
  final int? decimals;

  /// 0-based page, or null when the PDF does not say.
  final int? page;

  /// Top of the field as a fraction of the page, for ordering fields as they are read.
  final double top;
  final double left;
  final String initialValue;
  final engine.Calculation? calculation;
  final engine.VisibilityCondition? condition;

  const FillableField({
    required this.name,
    required this.kind,
    this.tooltip,
    this.options = const [],
    this.optionValues = const [],
    this.onValue = 'Yes',
    this.required = false,
    this.readOnly = false,
    this.multiSelect = false,
    this.editable = false,
    this.password = false,
    this.comb = false,
    this.maxLength,
    this.dateFormat = 'dd/mm/yyyy',
    this.decimals,
    this.page,
    this.top = 0,
    this.left = 0,
    this.initialValue = '',
    this.calculation,
    this.condition,
  });

  bool get isCalculated => calculation != null && !calculation!.isEmpty;

  /// Whether the filler types into it.
  bool get isTyped => switch (kind) {
        FillKind.text || FillKind.multiline || FillKind.number || FillKind.email || FillKind.phone => true,
        _ => false,
      };

  /// The value for option [i], what the PDF records when it is chosen.
  String valueAt(int i) => i < optionValues.length ? optionValues[i] : options[i];

  /// The label to show: the tooltip when the author wrote one, else the name made readable.
  String get label {
    final tip = tooltip?.trim();
    if (tip != null && tip.isNotEmpty) return tip;
    return humanize(name);
  }

  /// "applicant_name" → "Applicant name", "txtEmailAddress" → "Email address".
  static String humanize(String raw) {
    final last = raw.split('.').last;
    var words = last
        .replaceFirst(RegExp(r'^(txt|fld|tf|cb|chk)(?=[A-Z_])'), '')
        .replaceAllMapped(RegExp(r'([a-z0-9])([A-Z])'), (m) => '${m[1]} ${m[2]}')
        .replaceAll(RegExp(r'[_\-]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .toLowerCase();
    if (words.isEmpty) words = last;
    return words[0].toUpperCase() + words.substring(1);
  }

  static FillKind _kind(String? type) => switch (type) {
        'multiline' => FillKind.multiline,
        'number' => FillKind.number,
        'email' => FillKind.email,
        'phone' => FillKind.phone,
        'date' => FillKind.date,
        'checkbox' => FillKind.checkbox,
        'radio' => FillKind.radio,
        'dropdown' => FillKind.dropdown,
        'listbox' => FillKind.listbox,
        'signature' => FillKind.signature,
        'pushbutton' => FillKind.button,
        _ => FillKind.text,
      };

  static List<String> _strings(Object? raw) =>
      raw is List ? raw.map((e) => e.toString()).toList() : const [];

  factory FillableField.fromJson(Map<String, dynamic> json) {
    final rect = json['rect'];
    final calc = json['calculation'];
    final cond = json['condition'];
    final options = _strings(json['options']);
    final values = _strings(json['option_values']);
    return FillableField(
      name: json['name']?.toString() ?? '',
      kind: _kind(json['type']?.toString()),
      tooltip: json['tooltip']?.toString(),
      options: options,
      optionValues: values.length == options.length ? values : const [],
      onValue: json['on_value']?.toString() ?? 'Yes',
      required: json['required'] == true,
      readOnly: json['read_only'] == true,
      multiSelect: json['multi_select'] == true,
      editable: json['editable'] == true,
      password: json['password'] == true,
      comb: json['comb'] == true,
      maxLength: (json['max_length'] as num?)?.toInt(),
      dateFormat: (json['date_format'] as String?)?.trim().isNotEmpty == true
          ? json['date_format'] as String
          : 'dd/mm/yyyy',
      decimals: (json['decimals'] as num?)?.toInt(),
      page: (json['page'] as num?)?.toInt(),
      top: rect is Map ? (rect['top'] as num?)?.toDouble() ?? 0 : 0,
      left: rect is Map ? (rect['left'] as num?)?.toDouble() ?? 0 : 0,
      initialValue: json['value']?.toString() ?? '',
      calculation: calc is Map && calc['fields'] is List
          ? engine.Calculation(
              function: engine.CalculationFunction.values.firstWhere(
                  (f) => f.acrobatName == calc['function'],
                  orElse: () => engine.CalculationFunction.sum),
              fields: [for (final n in calc['fields'] as List) engine.FieldRef(n.toString(), n.toString())],
            )
          : null,
      condition: cond is Map && cond['parent'] != null
          ? engine.VisibilityCondition(
              parent: engine.FieldRef(cond['parent'].toString(), cond['parent'].toString()),
              operator: engine.ConditionOperator.fromWire(cond['operator']?.toString()),
              value: cond['value']?.toString() ?? '',
            )
          : null,
    );
  }

  /// This field for the form runtime, which evaluates visibility, calculations and validation.
  engine.FormFieldModel toEngine() => engine.FormFieldModel(
        id: name,
        typeId: switch (kind) {
          FillKind.button => engine.FieldTypes.pushbutton,
          _ => kind.name,
        },
        page: (page ?? 0) + 1,
        rect: engine.FractionalRect(left, top, 0, 0),
        name: name,
        required: required && !readOnly,
        maxLength: maxLength,
        format: switch (kind) {
          FillKind.number => engine.TextFormat.number,
          FillKind.email => engine.TextFormat.email,
          _ => engine.TextFormat.none,
        },
        condition: condition,
        calculation: calculation,
      );

  /// Reading order: page, then top to bottom, then left to right.
  static int readingOrder(FillableField a, FillableField b) {
    final page = (a.page ?? 0).compareTo(b.page ?? 0);
    if (page != 0) return page;
    if ((a.top - b.top).abs() > 0.01) return a.top.compareTo(b.top);
    return a.left.compareTo(b.left);
  }
}

/// Formats and parses dates with the Acrobat masks forms use: d, dd, m, mm, mmm, yy, yyyy.
abstract final class DateMask {
  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  static final _token = RegExp(r'yyyy|yy|mmmm|mmm|mm|m|dd|d');
  static const _fallback = 'dd/mm/yyyy';

  /// The mask as tokens understand it. Acrobat masks are lower case; "DD/MM/YYYY" from other
  /// tools is read in lower case, and a mask naming no month and year (a stray word like "Date")
  /// falls back to dd/mm/yyyy rather than being written into the field.
  static String _usable(String mask) {
    if (_namesMonthAndYear(mask)) return mask;
    final lower = mask.toLowerCase();
    return _namesMonthAndYear(lower) ? lower : _fallback;
  }

  static bool _namesMonthAndYear(String mask) {
    final tokens = _token.allMatches(mask).map((m) => m[0]!).toSet();
    return tokens.any((t) => t.startsWith('m')) && tokens.any((t) => t.startsWith('y'));
  }

  static String format(DateTime date, String mask) =>
      _usable(mask).replaceAllMapped(_token, (m) => switch (m[0]) {
            'yyyy' => date.year.toString().padLeft(4, '0'),
            'yy' => (date.year % 100).toString().padLeft(2, '0'),
            'mmmm' => _months[date.month - 1],
            'mmm' => _months[date.month - 1].substring(0, 3),
            'mm' => date.month.toString().padLeft(2, '0'),
            'm' => '${date.month}',
            'dd' => date.day.toString().padLeft(2, '0'),
            _ => '${date.day}',
          });

  /// The date [text] spells in [mask], or null when it does not fit or names no real day.
  static DateTime? parse(String text, String mask) {
    final order = <String>[];
    final pattern = StringBuffer('^');
    var last = 0;
    final usable = _usable(mask);
    for (final m in _token.allMatches(usable)) {
      pattern.write(RegExp.escape(usable.substring(last, m.start)));
      order.add(m[0]!);
      pattern.write(switch (m[0]) {
        'mmmm' || 'mmm' => '([A-Za-z]{3,})',
        'yyyy' => r'(\d{4})',
        _ => r'(\d{1,2})',
      });
      last = m.end;
    }
    pattern
      ..write(RegExp.escape(usable.substring(last)))
      ..write(r'$');
    final match = RegExp(pattern.toString()).firstMatch(text.trim());
    if (match == null) return null;
    int? y, mo, d;
    for (var i = 0; i < order.length; i++) {
      final v = match.group(i + 1)!;
      switch (order[i]) {
        case 'yyyy':
          y = int.parse(v);
        case 'yy':
          y = _fullYear(int.parse(v));
        case 'mmmm' || 'mmm':
          final idx = _months.indexWhere((m) => v.toLowerCase().startsWith(m.substring(0, 3).toLowerCase()));
          mo = idx < 0 ? null : idx + 1;
        case 'mm' || 'm':
          mo = int.parse(v);
        default:
          d = int.parse(v);
      }
    }
    // A month-and-year mask ("mm/yy" on a card expiry) has no day; the first is as good as any.
    if (!order.any((t) => t.startsWith('d'))) d = 1;
    if (y == null || mo == null || d == null) return null;
    final date = DateTime(y, mo, d);
    // DateTime rolls 31/02 over into March; that is not the date the text names.
    return date.year == y && date.month == mo && date.day == d ? date : null;
  }

  /// A two-digit year as the nearest real one: "85" on a birth date is 1985, not 2085.
  static int _fullYear(int twoDigits) {
    final year = 2000 + twoDigits;
    return year > DateTime.now().year + 20 ? year - 100 : year;
  }
}
