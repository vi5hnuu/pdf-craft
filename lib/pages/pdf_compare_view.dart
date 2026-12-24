import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/widgets/tool_error_state.dart';
import 'package:pdf_craft/l10n/tool_strings.dart';
import 'package:pdf_craft/utils/open_pdf.dart';
import 'package:pdf_craft/utils/responsive.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pdf_craft/widgets/tool_pane.dart';
import 'package:pdfx/pdfx.dart';

/// Compares two PDF files side-by-side or as an overlay blend.
class PdfCompareView extends StatefulWidget {
  final File file1;
  final File file2;

  const PdfCompareView({super.key, required this.file1, required this.file2});

  @override
  State<PdfCompareView> createState() => _PdfCompareViewState();
}

enum _CompareMode { sideBySide, overlay }

class _PdfCompareViewState extends State<PdfCompareView> {
  PdfController? _ctrl1;
  PdfController? _ctrl2;

  PdfDocument? _doc1;
  PdfDocument? _doc2;

  PdfPageImage? _overlayImg1;
  PdfPageImage? _overlayImg2;
  bool _loadingOverlay = false;

  _CompareMode _mode = _CompareMode.sideBySide;
  double _blendOpacity = 0.5;
  int _currentPage = 1;
  int _totalPages1 = 0;
  int _totalPages2 = 0;
  bool _openFailed = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    // Either file being unreadable used to leave the whole compare screen blank and silent.
    final doc1 = await openPdfOrReport(widget.file1);
    if (doc1 == null) {
      if (mounted) setState(() => _openFailed = true);
      return;
    }
    final doc2 = await openPdfOrReport(widget.file2);
    if (doc2 == null) {
      await doc1.close();
      if (mounted) setState(() => _openFailed = true);
      return;
    }
    _doc1 = doc1;
    _doc2 = doc2;
    // The controllers reuse the documents already open. They each used to open the same file a
    // second time, so comparing two PDFs held four native documents to show two.
    _ctrl1 = PdfController(document: Future.value(doc1));
    _ctrl2 = PdfController(document: Future.value(doc2));
    if (!mounted) return;
    setState(() {
      _totalPages1 = doc1.pagesCount;
      _totalPages2 = doc2.pagesCount;
    });
    await _loadOverlayImages();
  }

  Future<void> _loadOverlayImages() async {
    if (_doc1 == null || _doc2 == null) return;
    setState(() => _loadingOverlay = true);
    // Read before the first await: it comes from the element's inherited widgets.
    //
    // Bounded by the screen rather than a blanket 2x of the page. The overlay draws both pages,
    // fitted, in one Stack — at 2x an A4 page that was two 1190x1684 bitmaps resident at once,
    // about 16 MB, to fill a phone-width box. 2x the *display* width still leaves plenty to
    // pinch into.
    final target = toolContentWidthOf(context) * 2;
    try {
      final page1 = await _doc1!.getPage(_currentPage);
      final page2 = await _doc2!.getPage(_currentPage);
      final w1 = page1.width <= target ? page1.width : target;
      final w2 = page2.width <= target ? page2.width : target;
      final img1 = await page1.render(
          width: w1, height: page1.height / page1.width * w1, format: PdfPageImageFormat.jpeg);
      final img2 = await page2.render(
          width: w2, height: page2.height / page2.width * w2, format: PdfPageImageFormat.jpeg);
      await page1.close();
      await page2.close();
      if (mounted) setState(() { _overlayImg1 = img1; _overlayImg2 = img2; _loadingOverlay = false; });
    } catch (_) {
      if (mounted) setState(() => _loadingOverlay = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name1 = widget.file1.path.split('/').last;
    final name2 = widget.file2.path.split('/').last;

    return Scaffold(
      appBar: AppBar(
        title: Text(ToolStrings.name(context, 'compare')),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: SegmentedButton<_CompareMode>(
              segments: [
                ButtonSegment(value: _CompareMode.sideBySide, label: Text(L10n.of(context).sideBySide), icon: const Icon(Icons.view_agenda_outlined)),
                ButtonSegment(value: _CompareMode.overlay, label: Text(L10n.of(context).overlayLabel), icon: const Icon(Icons.layers_outlined)),
              ],
              selected: {_mode},
              onSelectionChanged: (s) {
                setState(() => _mode = s.first);
                if (_mode == _CompareMode.overlay) _loadOverlayImages();
              },
            ),
          ),
        ),
      ),
      body: ToolPane(child: Column(children: [
        Expanded(
          child: _mode == _CompareMode.sideBySide
              ? _buildSideBySide(theme, name1, name2)
              : _buildOverlay(theme),
        ),
        if (_mode == _CompareMode.overlay)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(children: [
              Text(L10n.of(context).doc1, style: theme.textTheme.bodySmall),
              Expanded(
                child: Slider(
                  value: _blendOpacity,
                  onChanged: (v) => setState(() => _blendOpacity = v),
                ),
              ),
              Text(L10n.of(context).doc2, style: theme.textTheme.bodySmall),
            ]),
          ),
        _buildPageNav(theme),
      ])),
    );
  }

  Widget _buildSideBySide(ThemeData theme, String name1, String name2) {
    if (_openFailed) return ToolErrorState(message: L10n.of(context).compareOpenFailed);
    if (_ctrl1 == null || _ctrl2 == null) return const Center(child: CircularProgressIndicator());
    return Row(children: [
      Expanded(
        child: Column(children: [
          _fileLabel(theme, name1),
          Expanded(
            child: PdfView(controller: _ctrl1!, onPageChanged: (p) => _followPage(p, _ctrl2)),
          ),
        ]),
      ),
      const VerticalDivider(width: 1),
      Expanded(
        child: Column(children: [
          _fileLabel(theme, name2),
          Expanded(
            child: PdfView(controller: _ctrl2!, onPageChanged: (p) => _followPage(p, _ctrl1)),
          ),
        ]),
      ),
    ]);
  }

  Widget _buildOverlay(ThemeData theme) {
    if (_loadingOverlay) return const Center(child: CircularProgressIndicator());
    if (_overlayImg1 == null || _overlayImg2 == null) {
      return Center(child: Text(L10n.of(context).overlayLoadFailed));
    }
    return Center(
      child: Stack(alignment: Alignment.center, children: [
        // cacheWidth bounds the decoded texture as well as the render: without it Flutter
        // decodes the JPEG at its full size however small it is drawn.
        Image.memory(_overlayImg1!.bytes, fit: BoxFit.contain, cacheWidth: _displayPx(context)),
        Opacity(
          opacity: _blendOpacity,
          child: Image.memory(_overlayImg2!.bytes,
              fit: BoxFit.contain, cacheWidth: _displayPx(context)),
        ),
      ]),
    );
  }

  /// Physical pixels the overlay occupies across the screen's width.
  static int _displayPx(BuildContext context) =>
      (toolContentWidthOf(context) * MediaQuery.devicePixelRatioOf(context)).round();

  Widget _fileLabel(ThemeData theme, String name) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      color: theme.colorScheme.surfaceContainerHighest,
      child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
    );
  }

  Widget _buildPageNav(ThemeData theme) {
    final maxPage = _totalPages1 > 0 && _totalPages2 > 0
        ? _totalPages1.compareTo(_totalPages2) <= 0 ? _totalPages1 : _totalPages2
        : 1;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        border: Border(top: BorderSide(color: theme.dividerColor)),
      ),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(
          icon: const Icon(Icons.chevron_left),
          tooltip: L10n.of(context).previousPage,
          onPressed: _currentPage > 1 ? () => _goToPage(_currentPage - 1) : null,
        ),
        Text(L10n.of(context).pageOfPages(_currentPage, maxPage)),
        IconButton(
          icon: const Icon(Icons.chevron_right),
          tooltip: L10n.of(context).nextPage,
          onPressed: _currentPage < maxPage ? () => _goToPage(_currentPage + 1) : null,
        ),
      ]),
    );
  }

  /// Keeps both documents and the counter on the page the user swiped to; swiping one view
  /// used to leave the other, the counter and the overlay on the old page.
  void _followPage(int page, PdfController? other) {
    if (page == _currentPage) return;
    setState(() => _currentPage = page);
    final otherTotal = identical(other, _ctrl1) ? _totalPages1 : _totalPages2;
    if (page <= otherTotal) other?.jumpToPage(page);
  }

  void _goToPage(int page) {
    setState(() => _currentPage = page);
    _ctrl1?.jumpToPage(page);
    _ctrl2?.jumpToPage(page);
    if (_mode == _CompareMode.overlay) _loadOverlayImages();
  }

  @override
  void dispose() {
    _ctrl1?.dispose();
    _ctrl2?.dispose();
    _doc1?.close();
    _doc2?.close();
    super.dispose();
  }
}
