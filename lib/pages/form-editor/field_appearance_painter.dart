/// Draws a form field exactly as the produced PDF will draw it.
///
/// The editor used to render all eleven field types as one translucent rounded rectangle with a
/// small type icon in the corner. The PDF looks nothing like that, so an author could not tell
/// a checkbox from a text box by looking, and — the case this was written for — could not size a
/// checkbox to sit on top of a printed box on a bank form, because the thing on screen was not
/// the thing that would be printed.
///
/// Every number here is copied from the backend's own drawing code
/// (`PdfTools.buildToggleStream` and `PdfTools.styleDataEntryWidget`). If that changes, this must
/// change with it — the whole point is that the two agree.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:form_engine/form_engine.dart' as engine;
import 'package:pdf_craft/pages/form-editor/form_field_type.dart';

/// Colours the backend writes into the widget's appearance characteristics (`/MK`).
class _PdfColors {
  /// `mk.setBorderColour(0.45, 0.45, 0.45)` — mid grey, visible on white paper.
  static const border = Color(0xFF737373);

  /// `mk.setBackground(0.96, 0.96, 0.96)` — very light grey.
  static const background = Color(0xFFF5F5F5);

  /// Toggles set no `/MK` colours, so they draw in the content stream's default: black.
  static const toggle = Color(0xFF000000);
}

class FieldAppearancePainter extends CustomPainter {
  final FieldType type;

  /// Whether a checkbox/radio shows its "on" glyph. Mirrors `/AS`.
  final bool checked;

  /// Display pixels per PDF point, so a 1pt border is drawn one point wide rather than one
  /// logical pixel wide. Without this the preview lies about line weight at every zoom level.
  final double pxPerPoint;

  /// Author-chosen colours and border; defaults reproduce the backend's own styling.
  final engine.FieldAppearance appearance;

  /// What the field shows when the form opens: the default value, or a button's caption.
  final String text;

  /// Point size for [text]; 0 is auto, as in the PDF.
  final double fontSize;

  final engine.TextAlignment alignment;

  const FieldAppearancePainter({
    required this.type,
    required this.checked,
    required this.pxPerPoint,
    this.appearance = const engine.FieldAppearance(),
    this.text = '',
    this.fontSize = 0,
    this.alignment = engine.TextAlignment.left,
  });

  static Color? _hex(String? hex) {
    if (hex == null || !hex.startsWith('#') || hex.length != 7) return null;
    final v = int.tryParse(hex.substring(1), radix: 16);
    return v == null ? null : Color(0xFF000000 | v);
  }

  Color? get _fill => appearance.backgroundColor == engine.FieldAppearance.transparent
      ? null
      : _hex(appearance.backgroundColor) ?? _PdfColors.background;

  @override
  void paint(Canvas canvas, Size size) {
    switch (type) {
      case FieldType.checkbox:
        _paintCheckbox(canvas, size);
      case FieldType.radio:
        _paintRadio(canvas, size);
      default:
        _paintDataEntry(canvas, size);
    }
  }

  /// `styleDataEntryWidget`: by default a 1pt grey outline over a very light grey fill, square
  /// corners; the author's colours, width and style when set.
  void _paintDataEntry(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final fill = _fill;
    if (fill != null) canvas.drawRect(rect, Paint()..color = fill);
    final borderPoints = appearance.borderWidth ?? 1;
    if (borderPoints > 0) {
      final width = _lineWidth(borderPoints);
      final paint = Paint()
        ..color = _hex(appearance.borderColor) ?? _PdfColors.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = width;
      // Stroked rects straddle the path, so inset by half the line width to keep the whole
      // stroke inside the widget's rectangle — which is what a reader does.
      final inner = rect.deflate(width / 2);
      switch (appearance.borderStyle) {
        case engine.BorderStyleName.underline:
          canvas.drawLine(inner.bottomLeft, inner.bottomRight, paint);
        case engine.BorderStyleName.dashed:
          _dashedRect(canvas, inner, paint, _pt(3));
        default:
          canvas.drawRect(inner, paint);
      }
    }
    if (type == FieldType.dropdown) _paintArrow(canvas, size);
    _paintText(canvas, size);
  }

  void _paintArrow(Canvas canvas, Size size) {
    final s = math.min(size.height * 0.3, _pt(6));
    final cx = size.width - s * 1.2, cy = size.height / 2;
    canvas.drawPath(
      Path()
        ..moveTo(cx - s / 2, cy - s / 4)
        ..lineTo(cx + s / 2, cy - s / 4)
        ..lineTo(cx, cy + s / 3)
        ..close(),
      Paint()..color = _hex(appearance.textColor) ?? _PdfColors.toggle,
    );
  }

  void _paintText(Canvas canvas, Size size) {
    if (text.isEmpty) return;
    final multiline = type == FieldType.multiline;
    // Auto size: what fits a single line, capped at 12pt, as readers do for /DA size 0.
    final auto = multiline ? _pt(10) : math.min(size.height * 0.7, _pt(12));
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: _hex(appearance.textColor) ?? _PdfColors.toggle,
          fontSize: fontSize > 0 ? _pt(fontSize) : auto,
        ),
      ),
      textAlign: type == FieldType.pushbutton
          ? TextAlign.center
          : switch (alignment) {
              engine.TextAlignment.center => TextAlign.center,
              engine.TextAlignment.right => TextAlign.right,
              _ => TextAlign.left,
            },
      textDirection: TextDirection.ltr,
      maxLines: multiline ? null : 1,
      ellipsis: multiline ? null : '…',
    );
    final pad = _pt(2);
    painter.layout(minWidth: size.width - pad * 2, maxWidth: math.max(0, size.width - pad * 2));
    final dy = multiline ? pad : (size.height - painter.height) / 2;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    painter.paint(canvas, Offset(pad, dy));
    canvas.restore();
    painter.dispose();
  }

  void _dashedRect(Canvas canvas, Rect r, Paint paint, double dash) {
    void line(Offset a, Offset b) {
      final total = (b - a).distance;
      final step = (b - a) / total;
      for (double at = 0; at < total; at += dash * 2) {
        canvas.drawLine(a + step * at, a + step * math.min(at + dash, total), paint);
      }
    }

    line(r.topLeft, r.topRight);
    line(r.topRight, r.bottomRight);
    line(r.bottomRight, r.bottomLeft);
    line(r.bottomLeft, r.topLeft);
  }

  /// `buildToggleStream(radio: false)`: `addRect(0.75, 0.75, w - 1.5, h - 1.5)` stroked at 1pt,
  /// plus a two-segment tick when on.
  void _paintCheckbox(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = _hex(appearance.borderColor) ?? _PdfColors.toggle
      ..style = PaintingStyle.stroke
      ..strokeWidth = _lineWidth(appearance.borderWidth ?? 1);
    final box =
        Rect.fromLTWH(_pt(0.75), _pt(0.75), size.width - _pt(1.5), size.height - _pt(1.5));
    final fill = _hex(appearance.backgroundColor);
    if (fill != null) canvas.drawRect(box, Paint()..color = fill);
    if ((appearance.borderWidth ?? 1) > 0) canvas.drawRect(box, stroke);
    if (!checked) return;

    final side = math.min(size.width, size.height);
    final cx = size.width / 2, cy = size.height / 2;
    // The backend's tick, with y mirrored: PDF's origin is bottom-left, Flutter's is top-left.
    final tick = Path()
      ..moveTo(cx - side * 0.24, cy - side * 0.02)
      ..lineTo(cx - side * 0.06, cy + side * 0.17)
      ..lineTo(cx + side * 0.26, cy - side * 0.21);
    canvas.drawPath(
      tick,
      Paint()
        ..color = _PdfColors.toggle
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(_pt(0.8), side * 0.12)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  /// `buildToggleStream(radio: true)`: a ring of radius `min(w, h) / 2 - 0.75` stroked at 1pt,
  /// with a filled dot of radius `0.22 * side` when on.
  void _paintRadio(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    final centre = Offset(size.width / 2, size.height / 2);

    final radius = math.max(0.0, side / 2 - _pt(0.75));
    final fill = _hex(appearance.backgroundColor);
    if (fill != null) canvas.drawCircle(centre, radius, Paint()..color = fill);
    if ((appearance.borderWidth ?? 1) > 0) {
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..color = _hex(appearance.borderColor) ?? _PdfColors.toggle
          ..style = PaintingStyle.stroke
          ..strokeWidth = _lineWidth(appearance.borderWidth ?? 1),
      );
    }
    if (!checked) return;
    canvas.drawCircle(centre, side * 0.22, Paint()..color = _PdfColors.toggle);
  }

  double _pt(double points) => points * pxPerPoint;

  /// A hairline still has to be visible when the page is zoomed out, so a sub-pixel line is
  /// clamped rather than disappearing — the shape stays honest even if the weight cannot.
  double _lineWidth(double points) => math.max(0.6, _pt(points));

  @override
  bool shouldRepaint(FieldAppearancePainter old) =>
      old.type != type ||
      old.checked != checked ||
      old.pxPerPoint != pxPerPoint ||
      old.appearance.toJson().toString() != appearance.toJson().toString() ||
      old.text != text ||
      old.fontSize != fontSize ||
      old.alignment != alignment;
}

/// A dashed rectangle marking a group's extent on the canvas.
///
/// Group membership used to be carried by colour and a letter badge alone. A boundary makes it
/// a shape as well, which is what the author needs to spot two fields accidentally linked by a
/// shared name — they appear inside one box.
class GroupOutlinePainter extends CustomPainter {
  final Color color;

  const GroupOutlinePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = color.withValues(alpha: 0.75);
    const dash = 5.0;
    const gap = 4.0;
    void line(Offset from, Offset to) {
      final total = (to - from).distance;
      if (total <= 0) return;
      final step = (to - from) / total;
      for (double at = 0; at < total; at += dash + gap) {
        final end = (at + dash).clamp(0.0, total);
        canvas.drawLine(from + step * at, from + step * end, paint);
      }
    }

    const tl = Offset.zero;
    final tr = Offset(size.width, 0);
    final br = Offset(size.width, size.height);
    final bl = Offset(0, size.height);
    line(tl, tr);
    line(tr, br);
    line(br, bl);
    line(bl, tl);
  }

  @override
  bool shouldRepaint(GroupOutlinePainter old) => old.color != color;
}
