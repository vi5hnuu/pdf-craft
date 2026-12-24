import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:pdf_craft/theme/app_spacing.dart';
import 'package:pdf_craft/widgets/tool_pane.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/widgets/ink/drawing_pad.dart';
import 'package:pdf_craft/l10n/tool_strings.dart';
import 'package:pdf_craft/routes.dart';
import 'package:pdf_craft/singletons/notification_service.dart';
import 'package:pdf_craft/theme/app_radius.dart';

/// Create a signature — either by drawing it or importing an image — then
/// navigate to PlaceImageView to drag/resize and stamp it onto the PDF.
///
/// The drawn signature is exported **cropped to its ink bounds with a
/// transparent background** (previously the whole white canvas was captured, so
/// the signature ended up tiny inside a large white block). Strokes are smoothed
/// with quadratic beziers for a natural pen feel.
class SignPdfView extends StatefulWidget {
  final File file;
  const SignPdfView({super.key, required this.file});

  @override
  State<SignPdfView> createState() => _SignPdfViewState();
}

class _SignPdfViewState extends State<SignPdfView> {
  // Drawing lives in the shared pad, which is also what the signature sheet inside Annotate
  // uses — so a fix to either reaches both. This screen's own copy joined points with straight
  // lines, and its gesture area was not opaque, so on some layouts it captured nothing at all.
  final DrawingPadController _pad = DrawingPadController();
  Color _inkColor = Colors.black;
  double _strokeWidth = 3.0;
  bool _busy = false;

  static const _colorOptions = [
    Colors.black,
    Color(0xFF1565C0), // blue-ink
    Color(0xFFC62828), // red-ink
  ];

  bool get _hasStrokes => !_pad.isEmpty;

  @override
  void initState() {
    super.initState();
    // The screen's own controls depend on what has been drawn — Undo, Clear, the "Sign here"
    // placeholder and the Place button all read the pad. The pad repaints itself, but nothing
    // told *this* widget, so those four stayed frozen in their initial state: the signature
    // appeared and Place on PDF remained greyed out.
    _pad.addListener(_onPadChanged);
  }

  void _onPadChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _pad.removeListener(_onPadChanged);
    _pad.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(ToolStrings.name(context, 'sign')),
        actions: [
          IconButton(
            icon: const Icon(Icons.undo),
            tooltip: L10n.of(context).undo,
            onPressed: _pad.canUndo ? _pad.undo : null,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: L10n.of(context).clear,
            onPressed: _hasStrokes ? _pad.clear : null,
          ),
        ],
      ),
      body: ToolPane(child: Column(children: [
        Expanded(
          child: Padding(
            padding: AppSpacing.screenPadding,
            child: Column(children: [
              Text(
                L10n.of(context).signHint,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurface.withValues(alpha: 0.6)),
              ),
              const SizedBox(height: 12),
              // Signature canvas — a card with a guide line, like a signing pad.
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(AppRadius.surface),
                    border: Border.all(color: theme.dividerColor),
                    boxShadow: [
                      BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 12, offset: const Offset(0, 4)),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(children: [
                    // Signature guide line.
                    //
                    // The pad is deliberately white in both themes, so these are fixed greys
                    // rather than scheme roles. They were shade300/shade400 — 1.32:1 against
                    // that white, which made the one piece of copy saying the box is
                    // interactive unreadable. #8A8A8A clears 3:1, the floor for large text and
                    // for a graphical object like the rule.
                    Positioned(
                      left: 24,
                      right: 24,
                      bottom: 48,
                      child: Row(children: [
                        const Icon(Icons.close, size: 16, color: Color(0xFF757575)),
                        const SizedBox(width: 8),
                        Expanded(child: Container(height: 1.5, color: const Color(0xFF8A8A8A))),
                      ]),
                    ),
                    if (!_hasStrokes)
                      Center(
                        child: Text(L10n.of(context).signHere,
                            style: const TextStyle(
                                color: Color(0xFF8A8A8A),
                                fontSize: 28,
                                fontStyle: FontStyle.italic)),
                      ),
                    DrawingPad(
                      controller: _pad,
                      color: _inkColor,
                      width: _strokeWidth,
                      background: Colors.transparent,
                    ),
                  ]),
                ),
              ),
            ]),
          ),
        ),
        // Ink controls.
        Container(
          color: theme.cardColor,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(children: [
            // 48dp targets with a name each. They were 30dp unlabeled dots, and the black one was
            // invisible on a dark card unless selected, so it now always has an outline.
            for (final (c, name) in [
              (_colorOptions[0], L10n.of(context).inkBlack),
              (_colorOptions[1], L10n.of(context).inkBlue),
              (_colorOptions[2], L10n.of(context).inkRed),
            ])
              Semantics(
                button: true,
                selected: _inkColor == c,
                label: name,
                child: InkResponse(
                  onTap: () => setState(() => _inkColor = c),
                  radius: 24,
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Center(
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _inkColor == c
                                ? theme.colorScheme.primary
                                : theme.colorScheme.outline,
                            width: _inkColor == c ? 3 : 1,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(width: 8),
            Icon(Icons.line_weight, size: 18, color: theme.colorScheme.onSurface.withValues(alpha: 0.6)),
            Expanded(
              child: Slider(
                value: _strokeWidth,
                min: 1.0,
                max: 8.0,
                divisions: 7,
                label: _strokeWidth.round().toString(),
                onChanged: (v) => setState(() => _strokeWidth = v),
              ),
            ),
          ]),
        ),
        // Actions.
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _importSignature,
                  icon: const Icon(Icons.image_outlined),
                  label: Text(L10n.of(context).importLabel),
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  onPressed: (_hasStrokes && !_busy) ? _placeDrawn : null,
                  icon: const Icon(Icons.check),
                  label: Text(L10n.of(context).placeOnPdf),
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                ),
              ),
            ]),
          ),
        ),
      ])),
    );
  }

  Future<void> _placeDrawn() async {
    setState(() => _busy = true);
    try {
      final bytes = await _exportCroppedSignature();
      if (bytes == null) {
        NotificationService.showSnackbar(text: L10n.current.signatureCaptureFailed, kind: SnackKind.error);
        return;
      }
      if (!mounted) return;
      GoRouter.of(context).pushNamed(
        AppRoutes.placeImageRoute.name,
        extra: {'file': widget.file, 'imageBytes': bytes, 'title': L10n.of(context).placeSignature},
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importSignature() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
    final bytes = result?.files.firstOrNull?.bytes;
    if (bytes == null || !mounted) return;
    GoRouter.of(context).pushNamed(
      AppRoutes.placeImageRoute.name,
      extra: {'file': widget.file, 'imageBytes': bytes, 'title': L10n.of(context).placeSignature},
    );
  }

  /// Renders only the drawn strokes, cropped to their bounding box with padding
  /// and a transparent background, at 3x for crisp stamping.
  /// Delegates to the shared pad, which crops to the ink bounds for the same reason this used
  /// to: a signature drawn small in a big pad, exported whole, lands on the page tiny.
  Future<Uint8List?> _exportCroppedSignature() => _pad.exportPng();
}

