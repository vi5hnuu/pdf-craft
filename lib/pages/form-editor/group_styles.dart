/// The colour and letter that identify each group of toggles on a page.
library;

import 'package:flutter/material.dart';
import 'package:pdf_craft/pages/form-editor/editor_field.dart';
import 'package:pdf_craft/pages/form-editor/form_field_type.dart';

/// Groups on a page in the order they first appear, so a group's colour and letter stay put
/// while the author works rather than shuffling on every edit.
///
/// Built once per frame and shared by every field drawn in it; looking the order up per field
/// made painting a page quadratic in its field count.
class GroupStyles {
  final Map<String, int> _index = {};

  GroupStyles(Iterable<EditorField> fields) {
    for (final f in fields) {
      if (f.type.groupable && f.group.isNotEmpty) {
        _index.putIfAbsent(f.group, () => _index.length);
      }
    }
  }

  Iterable<String> get groups => _index.keys;

  /// Distinct colours for grouped fields.
  ///
  /// Chosen to stay legible over a white page and to remain distinguishable for the common
  /// forms of colour blindness (blue/orange/purple/teal carry different lightness as well as
  /// hue). Colour alone is never the only cue — every grouped field also carries the group's
  /// letter, so the grouping survives a greyscale print or a colour-blind reader.
  static const List<Color> palette = [
    Color(0xFF1565C0), // blue
    Color(0xFFEF6C00), // orange
    Color(0xFF6A1B9A), // purple
    Color(0xFF00838F), // teal
    Color(0xFFC62828), // red
    Color(0xFF2E7D32), // green
    Color(0xFF4E342E), // brown
    Color(0xFFAD1457), // pink
  ];

  Color color(String group) {
    final index = _index[group];
    return index == null ? Colors.grey : palette[index % palette.length];
  }

  /// A, B, C… for the group. Wraps to A1, B1… beyond 26 groups, which no real form reaches
  /// but which keeps the label unambiguous if one does.
  String letter(String group) {
    final index = _index[group];
    if (index == null) return '?';
    final letter = String.fromCharCode(65 + (index % 26));
    final cycle = index ~/ 26;
    return cycle == 0 ? letter : '$letter$cycle';
  }
}
