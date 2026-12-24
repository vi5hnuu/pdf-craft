import 'dart:async';
import 'dart:io';

import 'package:pdf_craft/widgets/banner_add.dart';
import 'package:flutter/material.dart';
import 'package:pdf_craft/theme/app_spacing.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:pdf_craft/l10n/tool_strings.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/models/color_info.dart';
import 'package:pdf_craft/models/enums/font_name.dart';
import 'package:pdf_craft/models/request/header_footer.dart';
import 'package:pdf_craft/singletons/ads_singleton.dart';
import 'package:pdf_craft/state/pdf-state/pdf_bloc.dart';
import 'package:pdfx/pdfx.dart';
import 'package:pdf_craft/widgets/pdf_effect_preview.dart';
import 'package:pdf_craft/utils/tool_result_handler.dart';
import 'package:pdf_craft/utils/tool_view_mixin.dart';
import 'package:pdf_craft/utils/http_states.dart';
import 'package:pdf_craft/theme/app_radius.dart';
import 'package:pdf_craft/singletons/tool_settings_service.dart';
import 'package:pdf_craft/utils/page_range.dart';
import 'package:pdf_craft/singletons/notification_service.dart';
import 'package:pdf_craft/widgets/tool_pane.dart';

class HeaderFooterView extends StatefulWidget {
  final File file;
  const HeaderFooterView({super.key, required this.file});

  @override
  State<HeaderFooterView> createState() => _HeaderFooterViewState();
}

class _HeaderFooterViewState extends State<HeaderFooterView>
    with ToolResultHandler, ToolViewMixin {

  final _outFileNameC = TextEditingController();
  final _headerTextC  = TextEditingController();
  final _footerTextC  = TextEditingController();
  final _fromPageC    = TextEditingController(text: '1');
  final _toPageC      = TextEditingController();

  int _fontSize = 12;

  /// Owns the size box so restoring or resetting settings shows the value that will be sent; an
  /// `initialValue` field kept showing 12 while a restored 18 went to the server.
  late final TextEditingController _fontSizeC = TextEditingController(text: '$_fontSize');
  Color _color = Colors.black;
  PdfFontName _fontName = PdfFontName.HELVETICA;
  double _topPadding = 20;
  double _bottomPadding = 20;
  /// Page count, so {{total}} reads truthfully in the preview.
  int? _pageCount;

  /// Registered in the tool registry; also the key the settings are stored under.
  static const _toolId = 'header-footer';

  @override
  void initState() {
    AdsSingleton().dispatch(LoadInterstitialAd());
    super.initState();
    _loadPageCount();
    _restoreSettings();
    resetToolState([HttpStates.headerFooter]);
  }

  /// Reapplies the last configuration. Stamping the same header across a set of documents used
  /// to mean retyping both lines and resetting four controls each time.
  ///
  /// The page range is deliberately not restored: a range chosen for one document says nothing
  /// about the next.
  Future<void> _restoreSettings() async {
    final saved = await ToolSettingsService().load(_toolId);
    if (saved.isEmpty || !mounted) return;
    setState(() {
      _headerTextC.text = ToolSettingsService.read(saved, 'headerText', _headerTextC.text);
      _footerTextC.text = ToolSettingsService.read(saved, 'footerText', _footerTextC.text);
      _fontSize = ToolSettingsService.read(saved, 'fontSize', _fontSize);
      _fontSizeC.text = '$_fontSize';
      _color = Color(ToolSettingsService.read(saved, 'color', _color.toARGB32()));
      _topPadding = ToolSettingsService.read(saved, 'topPadding', _topPadding);
      _bottomPadding = ToolSettingsService.read(saved, 'bottomPadding', _bottomPadding);
    });
  }

  Future<void> _rememberSettings() => ToolSettingsService().save(_toolId, {
        'headerText': _headerTextC.text,
        'footerText': _footerTextC.text,
        'fontSize': _fontSize,
        'color': _color.toARGB32(),
        'topPadding': _topPadding,
        'bottomPadding': _bottomPadding,
      });

  /// Restores the defaults and forgets what was stored, so remembering is never a one-way door.
  Future<void> _resetSettings() async {
    await ToolSettingsService().clear(_toolId);
    if (!mounted) return;
    setState(() {
      _headerTextC.clear();
      _footerTextC.clear();
      _fontSize = 12;
      _fontSizeC.text = '12';
      _color = Colors.black;
      _topPadding = 20;
      _bottomPadding = 20;
    });
  }

  /// So {{total}} in the preview shows the document's real length rather than a placeholder.
  Future<void> _loadPageCount() async {
    try {
      final doc = await PdfDocument.openFile(widget.file.path);
      final count = doc.pagesCount;
      await doc.close();
      if (mounted) setState(() => _pageCount = count);
    } catch (_) {
      // Unreadable here is not worth surfacing: the preview simply shows 1, and the tool
      // itself will report a real failure when it runs.
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(ToolStrings.name(context, 'header-footer'))),
      body: ToolPane(child: BlocConsumer<PdfBloc, PdfState>(
        buildWhen: (p, c) => p.httpStates[HttpStates.headerFooter] != c.httpStates[HttpStates.headerFooter],
        listenWhen: (p, c) => p.httpStates[HttpStates.headerFooter] != c.httpStates[HttpStates.headerFooter],
        listener: (context, state) => handleToolState(
            state.httpStates[HttpStates.headerFooter], successMessage: L10n.current.toolDone),
        builder: (context, state) {
          return Stack(
            children: [
              Padding(
                padding: AppSpacing.screenPadding,
                child: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Header and footer text was configured blind: size, colour, padding
                            // and the dynamic tokens were all numbers with no way to see where
                            // they landed until the file came back.
                            PdfEffectPreview(
                              filePath: widget.file.path,
                              caption:
                                  L10n.of(context).approxPlacementPage1,
                              overlayBuilder: (ctx, canvas, pagePoints) {
                                final scale = canvas.width / pagePoints.width;
                                final size = _fontSize * scale;
                                Widget line(String text, bool top) => Positioned(
                                      left: 0,
                                      right: 0,
                                      top: top ? _topPadding * scale : null,
                                      bottom: top ? null : _bottomPadding * scale,
                                      child: Text(
                                        _resolveTokens(text),
                                        textAlign: TextAlign.center,
                                        maxLines: 1,
                                        style: TextStyle(
                                            fontSize: size, color: _color, height: 1),
                                      ),
                                    );
                                return Stack(children: [
                                  if (_headerTextC.text.trim().isNotEmpty)
                                    line(_headerTextC.text, true),
                                  if (_footerTextC.text.trim().isNotEmpty)
                                    line(_footerTextC.text, false),
                                ]);
                              },
                            ),
                            const SizedBox(height: 16),
                            _field(_outFileNameC, L10n.of(context).outputFileNameOptional),
                            const SizedBox(height: 16),
                            _field(_headerTextC, L10n.of(context).headerText),
                            const SizedBox(height: 12),
                            _field(_footerTextC, L10n.of(context).footerText),
                            const SizedBox(height: 16),
                            // Font settings row
                            Row(
                              children: [
                                Expanded(
                                  child: DropdownButtonFormField<PdfFontName>(
                                    initialValue: _fontName,
                                    decoration: InputDecoration(labelText: L10n.of(context).fontLabel, border: const OutlineInputBorder(), contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14)),
                                    items: PdfFontName.values.map((f) => DropdownMenuItem(value: f, child: Text(f.displayName, style: const TextStyle(fontSize: 13)))).toList(),
                                    onChanged: (v) => setState(() => _fontName = v!),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                SizedBox(
                                  width: 90,
                                  child: TextFormField(
                                    controller: _fontSizeC,
                                    keyboardType: TextInputType.number,
                                    decoration: InputDecoration(labelText: L10n.of(context).sortSize, border: const OutlineInputBorder()),
                                    // setState so the live preview follows the typed size.
                                    onChanged: (v) => setState(() => _fontSize = int.tryParse(v) ?? 12),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            // Color picker
                            Row(
                              children: [
                                Expanded(
                                    child: Text(L10n.of(context).textColorColon,
                                        style: const TextStyle(fontSize: 14))),
                                const SizedBox(width: 12),
                                GestureDetector(
                                  onTap: _pickColor,
                                  child: Container(
                                    width: 36, height: 36,
                                    decoration: BoxDecoration(color: _color, borderRadius: BorderRadius.circular(AppRadius.surface), border: Border.all(color: theme.dividerColor)),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Builder(builder: (_) {
                                  final rgb = ColorInfo.fromColor(_color);
                                  return Text('${rgb.r}, ${rgb.g}, ${rgb.b}',
                                      style: const TextStyle(fontSize: 12));
                                }),
                              ],
                            ),
                            const SizedBox(height: 16),
                            // Page range
                            Row(
                              children: [
                                Expanded(child: _field(_fromPageC, L10n.of(context).fromPage)),
                                const SizedBox(width: 12),
                                Expanded(child: _field(_toPageC, L10n.of(context).toPageOptional)),
                              ],
                            ),
                            const SizedBox(height: 16),
                            // Padding sliders
                            _labeledSlider(L10n.of(context).topPadding, _topPadding, 0, 80, (v) => setState(() => _topPadding = v)),
                            _labeledSlider(L10n.of(context).bottomPadding, _bottomPadding, 0, 80, (v) => setState(() => _bottomPadding = v)),
                            // Settings are remembered, so there has to be a way back out of them.
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: _resetSettings,
                                child: Text(L10n.of(context).resetDefaults),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // Above the action bar, never over the document: a banner here sits at the
                    // end of a settings list the user is already scrolling, and cannot cover a
                    // rendered page or a control mid-operation.
                    const BannerAdd(),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _onApply,
                        icon: const Icon(Icons.title),
                        label: Text(ToolStrings.name(context, 'header-footer')),
                      ),
                    ),
                  ],
                ),
              ),
              processingOverlay(state.httpStates[HttpStates.headerFooter], label: L10n.of(context).procWorking),
            ],
          );
        },
      )),
    );
  }

  Widget _field(TextEditingController c, String label) => TextFormField(
        controller: c,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      );

  /// Substitutes the dynamic tokens the server understands, so the preview reads the way the
  /// finished page will rather than showing the raw placeholders.
  String _resolveTokens(String text) {
    const page = 1;
    final total = _pageCount ?? 1;
    String roman(int n) {
      const table = [
        [1000, 'm'], [900, 'cm'], [500, 'd'], [400, 'cd'], [100, 'c'], [90, 'xc'],
        [50, 'l'], [40, 'xl'], [10, 'x'], [9, 'ix'], [5, 'v'], [4, 'iv'], [1, 'i'],
      ];
      var rest = n;
      final out = StringBuffer();
      for (final row in table) {
        while (rest >= (row[0] as int)) {
          out.write(row[1]);
          rest -= row[0] as int;
        }
      }
      return out.toString();
    }

    return text
        .replaceAll('{{page_of_total}}', '$page of $total')
        .replaceAll('{{page/total}}', '$page/$total')
        .replaceAll('{{page}}', '$page')
        .replaceAll('{{total}}', '$total')
        .replaceAll('{{ROMAN}}', roman(page).toUpperCase())
        .replaceAll('{{roman}}', roman(page));
  }

  Widget _labeledSlider(String label, double value, double min, double max, ValueChanged<double> onChanged) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$label: ${value.toStringAsFixed(0)} pt', style: const TextStyle(fontSize: 13)),
        Slider(min: min, max: max, value: value, onChanged: onChanged),
      ],
    );
  }

  void _pickColor() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(L10n.of(context).pickTextColor),
        content: SingleChildScrollView(
          child: ColorPicker(
            pickerColor: _color,
            onColorChanged: (c) => setState(() => _color = c),
            enableAlpha: false,
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(L10n.of(context).done))],
      ),
    );
  }

  void _onApply() async {
    // With both fields empty the server returns the document unchanged — and still charges for
    // it. Proven on device: balance 3 -> 2 for a run that produced a copy of the input.
    if (_headerTextC.text.trim().isEmpty && _footerTextC.text.trim().isEmpty) {
      NotificationService.showSnackbar(
          text: L10n.current.errHeaderFooterEmpty, kind: SnackKind.warning);
      return;
    }
    // Checked before anything is spent. "From 99, To 2" on a three-page document used to be
    // sent as typed: the request succeeded, the credit was taken, and the file that came back
    // was the original with no header or footer on it.
    final rangeError = pageRangeMessage(
      validatePageRange(
          from: _fromPageC.text, to: _toPageC.text, pageCount: _pageCount ?? 0),
      _pageCount ?? 0,
    );
    if (rangeError != null) {
      NotificationService.showSnackbar(text: rangeError, kind: SnackKind.warning);
      return;
    }
    // Saved on use rather than on every keystroke: what the user actually ran with is the
    // configuration worth restoring next time.
    unawaited(_rememberSettings());
    final uploadFile = await readForUpload(widget.file);
    if (uploadFile == null) return;
    if (!mounted) return;
    final range = resolvePageRange(
        from: _fromPageC.text, to: _toPageC.text, pageCount: _pageCount ?? 0);
    runTool((cancelToken) => HeaderFooterEvent(
      headerFooter: HeaderFooter(
        outFileName:    _outFileNameC.text.isNotEmpty ? _outFileNameC.text : null,
        headerText:     _headerTextC.text.isNotEmpty  ? _headerTextC.text  : null,
        footerText:     _footerTextC.text.isNotEmpty  ? _footerTextC.text  : null,
        fontSize:       _fontSize,
        color:          ColorInfo.fromColor(_color),
        fontName:       _fontName,
        // Fields are 1-based because that is how readers count pages; the API is
        // 0-indexed, so the conversion happens here rather than in the user's head.
        fromPage:       range.fromIndex,
        toPage:         range.toIndex,
        topPadding:     _topPadding,
        bottomPadding:  _bottomPadding,
        file: uploadFile,
      ), cancelToken: cancelToken));
  }

  @override
  void dispose() {
    for (final c in [_outFileNameC, _headerTextC, _footerTextC, _fromPageC, _toPageC, _fontSizeC]) {
      c.dispose();
    }
    super.dispose();
  }
}
