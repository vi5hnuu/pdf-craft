import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pdf_craft/widgets/confirm_dialog.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:pdf_craft/l10n/tool_strings.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/models/request/redact_pdf.dart';
import 'package:pdf_craft/singletons/ads_singleton.dart';
import 'package:pdf_craft/state/pdf-state/pdf_bloc.dart';
import 'package:pdf_craft/utils/tool_result_handler.dart';
import 'package:pdf_craft/utils/tool_view_mixin.dart';
import 'package:pdf_craft/utils/http_states.dart';
import 'package:pdf_craft/widgets/tool_pane.dart';
import 'package:pdfx/pdfx.dart';

/// Draw black redaction boxes over content, then **reposition, resize or delete
/// each box** before applying. Previously a drawn box was final; now every box
/// is a movable/resizable object with handles, for a smooth editor-like flow.
class RedactPdfView extends StatefulWidget {
  final File file;
  const RedactPdfView({super.key, required this.file});

  @override
  State<RedactPdfView> createState() => _RedactPdfViewState();
}

class _RedactPdfViewState extends State<RedactPdfView>
    with ToolResultHandler, ToolViewMixin {
  PdfDocument? _doc;
  int _currentPage = 1;
  int _totalPages = 0;
  PdfPageImage? _pageImage;
  double _pageWidthPt = 595;
  double _pageHeightPt = 842;
  bool _loadingPage = true;

  final Map<int, List<_RedactRegion>> _pageRects = {};
  List<_RedactRegion> get _rects => _pageRects[_currentPage] ??= [];

  String? _selectedId;

  // In-progress draw rectangle.
  Offset? _dragStart;
  Offset? _dragEnd;

  static const double _minSize = 12;

  @override
  void initState() {
    super.initState();
    AdsSingleton().dispatch(LoadInterstitialAd());
    _openDocument();
    resetToolState([HttpStates.redactPdf]);
  }

  Future<void> _openDocument() async {
    try {
      _doc = await PdfDocument.openFile(widget.file.path);
      _totalPages = _doc!.pagesCount;
      await _loadPage(_currentPage);
    } catch (_) {
      if (mounted) setState(() => _loadingPage = false);
    }
  }

  Future<void> _loadPage(int pageNo) async {
    if (_doc == null) return;
    setState(() => _loadingPage = true);
    try {
      final page = await _doc!.getPage(pageNo);
      _pageWidthPt = page.width;
      _pageHeightPt = page.height;
      final img = await page.render(
        width: page.width * 2,
        height: page.height * 2,
        format: PdfPageImageFormat.jpeg,
      );
      await page.close();
      if (!mounted) return;
      setState(() {
        _pageImage = img;
        _currentPage = pageNo;
        _selectedId = null;
        _loadingPage = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingPage = false);
    }
  }

  Future<void> _confirmClearPage() async {
    final result = await ConfirmDialog.show(
      context,
      title: L10n.current.redactClearPageTitle,
      message: L10n.current.redactClearPageMessage,
      confirmLabel: L10n.current.clear,
      destructive: true,
    );
    if (!result.confirmed || !mounted) return;
    setState(() {
      _rects.clear();
      _selectedId = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(ToolStrings.name(context, 'redact'), maxLines: 1, overflow: TextOverflow.ellipsis),
            if (_totalPages > 1)
              Text(L10n.of(context).pageOfPages(_currentPage, _totalPages),
                  style: Theme.of(context).textTheme.bodySmall, maxLines: 1),
          ],
        ),
        actions: [
          if (_rects.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.undo),
              tooltip: L10n.of(context).undoLastRegion,
              onPressed: () => setState(() {
                _rects.removeLast();
                _selectedId = null;
              }),
            ),
          IconButton(
            icon: const Icon(Icons.delete_sweep_outlined),
            tooltip: L10n.of(context).clearPage,
            // Confirmed: this wipes every box on the page, and the undo beside it is
            // removeLast(), which cannot restore a clear().
            onPressed: _rects.isEmpty ? null : _confirmClearPage,
          ),
        ],
      ),
      body: ToolPane(canvas: true, child: BlocConsumer<PdfBloc, PdfState>(
        buildWhen: (p, c) => p.httpStates[HttpStates.redactPdf] != c.httpStates[HttpStates.redactPdf],
        listenWhen: (p, c) => p.httpStates[HttpStates.redactPdf] != c.httpStates[HttpStates.redactPdf],
        listener: (context, state) => handleToolState(
            state.httpStates[HttpStates.redactPdf], successMessage: L10n.current.toolDone),
        builder: (context, state) {
          final loading = state.httpStates[HttpStates.redactPdf]?.loading == true;
          return Stack(children: [
            Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  L10n.of(context).redactHint,
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface.withValues(alpha: 0.6)),
                ),
              ),
              Expanded(child: _loadingPage ? const Center(child: CircularProgressIndicator()) : _buildCanvas()),
              if (_totalPages > 1) _buildPageNav(theme),
              _buildSaveBar(theme, loading),
            ]),
            processingOverlay(state.httpStates[HttpStates.redactPdf],
              label: L10n.of(context).redactingPdf,
            ),
          ]);
        },
      )),
    );
  }

  Widget _buildCanvas() {
    return LayoutBuilder(builder: (ctx, constraints) {
      final canvasW = constraints.maxWidth;
      final canvasH = constraints.maxHeight;
      final pageAspect = _pageWidthPt / _pageHeightPt;
      final canvasAspect = canvasW / canvasH;
      double imgW, imgH;
      if (pageAspect > canvasAspect) {
        imgW = canvasW;
        imgH = canvasW / pageAspect;
      } else {
        imgH = canvasH;
        imgW = canvasH * pageAspect;
      }

      return Center(
        child: SizedBox(
          width: imgW,
          height: imgH,
          child: Stack(children: [
            if (_pageImage != null)
              Positioned.fill(child: Image.memory(_pageImage!.bytes, fit: BoxFit.fill)),

            // Draw layer for NEW boxes — sits below existing boxes so panning on a
            // box moves it, while panning on empty space draws a new one.
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (_) => setState(() => _selectedId = null),
                onPanStart: (d) => setState(() {
                  _selectedId = null;
                  _dragStart = d.localPosition;
                  _dragEnd = d.localPosition;
                }),
                onPanUpdate: (d) => setState(() => _dragEnd = _clampToCanvas(d.localPosition, imgW, imgH)),
                onPanEnd: (_) {
                  if (_dragStart != null && _dragEnd != null) {
                    final r = _normalizeRect(_dragStart!, _dragEnd!);
                    if (r.width > _minSize && r.height > _minSize) {
                      // Stored as page fractions: pixels belong to one layout, and rotating a
                      // tablet re-fitted the canvas and moved every bar off what it covered.
                      final region = _RedactRegion(Rect.fromLTWH(
                          r.left / imgW, r.top / imgH, r.width / imgW, r.height / imgH));
                      setState(() {
                        _rects.add(region);
                        _selectedId = region.id;
                      });
                    }
                  }
                  setState(() {
                    _dragStart = null;
                    _dragEnd = null;
                  });
                },
                child: CustomPaint(painter: _DragPreviewPainter(_dragStart, _dragEnd)),
              ),
            ),

            // Existing redaction boxes (on top, each interactive).
            ..._rects.map((region) => _RedactBox(
                  key: ValueKey(region.id),
                  region: region,
                  selected: _selectedId == region.id,
                  canvasW: imgW,
                  canvasH: imgH,
                  minSize: _minSize,
                  onSelect: () => setState(() => _selectedId = region.id),
                  onChanged: () => setState(() {}),
                  onDelete: () => setState(() {
                    _rects.remove(region);
                    _selectedId = null;
                  }),
                )),
          ]),
        ),
      );
    });
  }

  Offset _clampToCanvas(Offset o, double w, double h) =>
      Offset(o.dx.clamp(0.0, w), o.dy.clamp(0.0, h));

  Rect _normalizeRect(Offset a, Offset b) => Rect.fromLTRB(
        a.dx < b.dx ? a.dx : b.dx,
        a.dy < b.dy ? a.dy : b.dy,
        a.dx > b.dx ? a.dx : b.dx,
        a.dy > b.dy ? a.dy : b.dy,
      );

  Widget _buildPageNav(ThemeData theme) {
    return Container(
      color: theme.scaffoldBackgroundColor,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(
          icon: const Icon(Icons.chevron_left),
          tooltip: L10n.of(context).previousPage,
          onPressed: _currentPage > 1 ? () => _loadPage(_currentPage - 1) : null,
        ),
        Text('$_currentPage / $_totalPages'),
        IconButton(
          icon: const Icon(Icons.chevron_right),
          tooltip: L10n.of(context).nextPage,
          onPressed: _currentPage < _totalPages ? () => _loadPage(_currentPage + 1) : null,
        ),
      ]),
    );
  }

  Widget _buildSaveBar(ThemeData theme, bool loading) {
    final hasRects = _pageRects.values.any((l) => l.isNotEmpty);
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(12, 12, 12,
          12 + MediaQuery.viewPaddingOf(context).bottom),
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        border: Border(top: BorderSide(color: theme.dividerColor)),
      ),
      child: FilledButton.icon(
        onPressed: hasRects && !loading ? _onSave : null,
        icon: loading
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : const Icon(Icons.hide_source),
        label: Text(loading ? L10n.of(context).redactingEllipsis : L10n.of(context).applyRedactions),
        style: FilledButton.styleFrom(backgroundColor: Colors.red),
      ),
    );
  }

  Future<void> _onSave() async {
    final regions = <RedactRegion>[];
    // Fractions of the rendered page, not points. The scale factors used before belonged to
    // whichever page was open when Save was pressed, and were applied to the boxes of every
    // page — so on a document whose pages differ in size, bars drawn earlier landed in the
    // wrong place and left the content they were meant to remove visible.
    _pageRects.forEach((page, rects) {
      for (final r in rects) {
        regions.add(RedactRegion(
          page: page - 1,
          xFrac: r.rect.left,
          yFrac: r.rect.top,
          widthFrac: r.rect.width,
          heightFrac: r.rect.height,
        ));
      }
    });

    final file = await readForUpload(widget.file);
    if (file == null) return;
    if (!mounted) return;
    runTool((cancelToken) => RedactPdfEvent(
      redactPdf: RedactPdf(regions: regions, file: file),
      cancelToken: cancelToken,
    ));
  }

  @override
  void dispose() {
    _doc?.close();
    super.dispose();
  }
}

/// A single redaction region. [rect] is in fractions of the page, and mutable so it can be
/// moved and resized.
class _RedactRegion {
  Rect rect;
  final String id;
  _RedactRegion(this.rect) : id = UniqueKey().toString();
}

/// Interactive black box: drag body to move, drag the corner handle to resize,
/// tap ✕ to delete. Position is kept within the page bounds.
class _RedactBox extends StatelessWidget {
  final _RedactRegion region;
  final bool selected;
  final double canvasW, canvasH, minSize;
  final VoidCallback onSelect;
  final VoidCallback onChanged;
  final VoidCallback onDelete;

  const _RedactBox({
    super.key,
    required this.region,
    required this.selected,
    required this.canvasW,
    required this.canvasH,
    required this.minSize,
    required this.onSelect,
    required this.onChanged,
    required this.onDelete,
  });

  void _setPixels(Rect px) {
    region.rect = Rect.fromLTWH(px.left / canvasW, px.top / canvasH, px.width / canvasW, px.height / canvasH);
  }

  @override
  Widget build(BuildContext context) {
    final f = region.rect;
    final r = Rect.fromLTWH(f.left * canvasW, f.top * canvasH, f.width * canvasW, f.height * canvasH);
    return Positioned(
      left: r.left,
      top: r.top,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onSelect,
        onPanStart: (_) => onSelect(),
        onPanUpdate: (d) {
          // Move, clamped so the box stays fully on the page.
          final nl = (r.left + d.delta.dx).clamp(0.0, canvasW - r.width);
          final nt = (r.top + d.delta.dy).clamp(0.0, canvasH - r.height);
          _setPixels(Rect.fromLTWH(nl, nt, r.width, r.height));
          onChanged();
        },
        child: Stack(clipBehavior: Clip.none, children: [
          Container(
            width: r.width,
            height: r.height,
            decoration: BoxDecoration(
              color: Colors.black,
              border: selected ? Border.all(color: Theme.of(context).colorScheme.primary, width: 2) : null,
            ),
          ),
          if (selected) ...[
            // Delete handle.
            Positioned(
              top: -12,
              right: -12,
              // Deliberately still 24px, not the 48dp guidance. These handles sit *on* the
              // region they manipulate, and _minSize is 12dp — a 44dp target covers a small box
              // entirely, so the box's own drag can no longer be hit and a tap meant to move it
              // deletes it instead. A target larger than the object it acts on is the wrong
              // trade in a direct-manipulation canvas.
              child: GestureDetector(
                onTap: onDelete,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(color: Theme.of(context).colorScheme.error, shape: BoxShape.circle),
                  child: const Icon(Icons.close, color: Colors.white, size: 14),
                ),
              ),
            ),
            // Resize handle (bottom-right).
            Positioned(
              right: -10,
              bottom: -10,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (d) {
                  final nw = (r.width + d.delta.dx).clamp(minSize, canvasW - r.left);
                  final nh = (r.height + d.delta.dy).clamp(minSize, canvasH - r.top);
                  _setPixels(Rect.fromLTWH(r.left, r.top, nw, nh));
                  onChanged();
                },
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                  child: const Icon(Icons.open_in_full, color: Colors.white, size: 11),
                ),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

/// Paints only the in-progress drag rectangle (confirmed boxes are widgets).
class _DragPreviewPainter extends CustomPainter {
  final Offset? dragStart;
  final Offset? dragEnd;
  _DragPreviewPainter(this.dragStart, this.dragEnd);

  @override
  void paint(Canvas canvas, Size size) {
    if (dragStart == null || dragEnd == null) return;
    final r = Rect.fromPoints(dragStart!, dragEnd!);
    canvas.drawRect(r, Paint()..color = Colors.red.withValues(alpha: 0.35)..style = PaintingStyle.fill);
    canvas.drawRect(r, Paint()..color = Colors.red..style = PaintingStyle.stroke..strokeWidth = 1.5);
  }

  @override
  bool shouldRepaint(_DragPreviewPainter old) => old.dragStart != dragStart || old.dragEnd != dragEnd;
}
