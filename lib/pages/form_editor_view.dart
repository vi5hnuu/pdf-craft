import 'dart:io';
import 'dart:math' as math;
import 'package:pdf_craft/pages/form-editor/editor_field.dart';
import 'package:pdf_craft/pages/form-editor/field_inspector.dart';
import 'package:pdf_craft/pages/form-editor/field_list_sheet.dart';
import 'package:pdf_craft/pages/form-editor/field_appearance_painter.dart';
import 'package:pdf_craft/pages/form-editor/form_field_type.dart';
import 'package:pdf_craft/pages/form-editor/field_type_change.dart' show typeChangeGroups;

import 'package:flutter/material.dart';
import 'package:pdf_craft/theme/app_semantic_colors.dart';
import 'package:pdf_craft/utils/responsive.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/l10n/tool_strings.dart';
import 'package:pdf_craft/models/request/create_form.dart';
import 'package:pdf_craft/singletons/ads_singleton.dart';
import 'package:pdf_craft/state/pdf-state/pdf_bloc.dart';
import 'package:pdf_craft/utils/tool_result_handler.dart';
import 'package:pdf_craft/utils/tool_view_mixin.dart';
import 'package:pdf_craft/widgets/text_prompt.dart';
import 'package:pdf_craft/utils/http_states.dart';
import 'dart:async';

import 'package:form_engine/form_engine.dart' as engine;
import 'package:pdf_craft/services/forms/form_draft_store.dart';
import 'package:pdfx/pdfx.dart';
import 'package:pdf_craft/theme/app_radius.dart';
import 'package:pdf_craft/widgets/tool_pane.dart';
import 'package:pdf_craft/widgets/tool_error_state.dart';
import 'package:pdf_craft/pages/form-editor/existing_form_import.dart';
import 'package:pdf_craft/models/request/get_form_fields.dart';
import 'package:pdf_craft/singletons/notification_service.dart';



/// Full PDF form builder: place text / paragraph / checkbox / radio / dropdown /
/// date / signature fields on any page, drag, resize & edit them, zoom in for
/// precision, then export a **real fillable** PDF.
class FormEditorView extends StatefulWidget {
  final File file;
  const FormEditorView({super.key, required this.file});

  @override
  State<FormEditorView> createState() => _FormEditorViewState();
}

class _FormEditorViewState extends State<FormEditorView>
    with ToolResultHandler, ToolViewMixin {
  PdfDocument? _doc;
  int _currentPage = 1;
  int _totalPages = 0;
  PdfPageImage? _pageImage;
  bool _loadingPage = true;

  /// Set when the document or a page could not be rendered; the spinner used to spin forever.
  bool _pageFailed = false;

  /// The layout is the document's own form loaded for editing, so Create replaces that form.
  bool _replacesExisting = false;

  /// The document seems to carry a form the author has not loaded; offers to load it.
  bool _offerImport = false;

  final Map<int, List<EditorField>> _pageFields = {};
  final Map<int, Size> _pagePoints = {};
  List<EditorField> get _fields => _pageFields[_currentPage] ??= [];

  String? _selectedIdValue;
  String? get _selectedId => _selectedIdValue;

  /// Changing the selection ends any run of coalesced edits, so typing into a field after
  /// coming back to it is its own undo step.
  set _selectedId(String? id) {
    if (id != _selectedIdValue) _lastUndoKey = null;
    _selectedIdValue = id;
  }

  int _autoName = 1;

  /// Snapshots of the whole layout, newest last.
  ///
  /// Placing and dragging fields is fiddly on a phone and a mistaken delete used to mean
  /// re-placing the field by hand. Encoded schemas are cheap and avoid any risk of the
  /// snapshot sharing mutable state with the live fields.
  final List<_Snapshot> _undoStack = [];
  final List<_Snapshot> _redoStack = [];
  static const _maxUndo = 30;

  /// What the last snapshot was taken for, so a run of edits to one thing (typing a name,
  /// tapping the nudge pad) is a single undo step instead of one per keystroke.
  String? _lastUndoKey;

  /// Writes the draft shortly after each change. Saving only in dispose lost everything when
  /// the system killed the app in the background.
  Timer? _draftSaveTimer;

  /// How far the canvas can be zoomed. A 12pt box is about 6 logical pixels at fit scale on a
  /// phone, so the old 5x ceiling left the author aiming at something they could not see.
  static const double _maxZoom = 12;

  /// Caption defaults, matched to the backend so the preview and the output agree.
  static const double _defaultLabelPoints = 9;
  static const double _labelGapPoints = 4;

  final TransformationController _tc = TransformationController();
  FormDraftStore? _drafts;

  /// The rendered page's size on screen, cached from the canvas's LayoutBuilder.
  Size? _canvasSize;

  /// Live "W x H pt" shown beside the field while it is being dragged or resized.
  ///
  /// Placement was entirely by eye: nothing in the editor ever said how big a field was, so
  /// matching the box already printed on a form was guesswork.
  String? _dragReadout;

  /// Hides all editing chrome so the canvas shows only what the produced PDF will contain.
  ///
  /// The chrome (type badge, group letter, name label, selection wash) is what makes a layout
  /// workable, but it also obscures the thing being placed. A toggle is the honest answer: edit
  /// with the aids on, check the result with them off, without leaving the screen.
  bool _previewMode = false;

  /// Unsnapped position of the field being dragged, so snapping does not make it sticky:
  /// each update moves this, and the field is placed at its snapped version.
  Rect? _dragRaw;
  Offset? _lastLongPress;

  /// Alignment lines shown while a dragged field is snapped to them, in page fractions.
  List<double> _guideXs = const [];
  List<double> _guideYs = const [];

  /// Snap distance and tap slop, in logical pixels on screen.
  static const double _snapPx = 6;
  static const double _tapSlopPx = 12;

  @override
  void initState() {
    super.initState();
    // Every other screen using this mixin clears its key on entry; without it a previous
    // run's done/error state is still in the bloc and the editor reacts to it on open.
    resetToolState([HttpStates.createForm, HttpStates.formEditorFields, HttpStates.detectFormFields]);
    AdsSingleton().dispatch(LoadInterstitialAd());
    _open();
  }

  /// Restores a layout left behind on a previous visit to this document.
  ///
  /// Placing fields is slow, deliberate work, so it is not thrown away when the
  /// editor closes. The draft is offered rather than applied silently: the user
  /// may well have come back to start over.
  Future<void> _restoreDraft() async {
    final store = _drafts = await FormDraftStore.forApp();
    final draft = await store.load(widget.file.path);
    if (draft == null || draft.fields.isEmpty || !mounted) return;

    // Not dismissible: a stray tap outside or a back press would otherwise read as
    // "start fresh" and delete the draft.
    final restore = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(L10n.of(ctx).formDraftFoundTitle),
          content: Text(L10n.of(ctx).formDraftFoundBody(draft.fields.length)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(L10n.of(ctx).formDraftStartFresh),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(L10n.of(ctx).formDraftRestore),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (restore == true) {
      _applySchema(draft);
    } else {
      await store.delete(widget.file.path);
    }
  }

  /// Rebuilds the editor's fields from a stored schema.
  void _applySchema(engine.FormSchema schema) {
    setState(() {
      _pageFields.clear();
      // Page sizes travel with the draft. Without them `toSpecs` skips every field on a page
      // the author never opened this session (it cannot convert fractions to points without a
      // page size), so re-opening a multi-page draft and pressing Create silently dropped them.
      for (final entry in schema.pageSizes.entries) {
        _pagePoints.putIfAbsent(
            entry.key, () => Size(entry.value.width, entry.value.height));
      }
      for (final f in schema.fields) {
        final type = FieldType.values.firstWhere(
          (t) => t.wire == f.typeId,
          // A type this build does not know about (an older app opening a newer
          // draft) is skipped rather than crashing the editor.
          orElse: () => FieldType.text,
        );
        if (type.wire != f.typeId) continue;
        _pageFields
            .putIfAbsent(f.page, () => [])
            .add(EditorField.fromModel(f, type, (r) => _nameForId(schema, r)));
      }
      // Restart auto-naming past anything the draft already used, so the next placed field
      // cannot collide with a restored one and trip the duplicate-name check on Create.
      _autoName = 1 + _highestAutoNameIn(schema);
    });
  }

  /// Largest trailing number in any restored field or group name, so `_autoName` resumes above
  /// it. Names are of the form `text_3` / `radio_group_7`.
  int _highestAutoNameIn(engine.FormSchema schema) {
    var highest = 0;
    final trailingNumber = RegExp(r'_(\d+)$');
    for (final f in schema.fields) {
      for (final candidate in [f.name, f.group]) {
        final match = trailingNumber.firstMatch(candidate);
        final value = match == null ? 0 : int.tryParse(match.group(1)!) ?? 0;
        if (value > highest) highest = value;
      }
    }
    return highest;
  }

  Future<void> _open() async {
    try {
      _doc = await PdfDocument.openFile(widget.file.path);
      _totalPages = _doc!.pagesCount;
      await _loadPage(1);
      // Only after the first page is measured: restoring needs the page size to
      // be known so fractional rects land in the right place.
      await _restoreDraft();
      final store = _drafts;
      if (store != null && _totalFields > 0) {
        _replacesExisting = await store.replacesExisting(widget.file.path);
      } else if (await ExistingFormImport.mayHaveForm(widget.file)) {
        if (mounted) setState(() => _offerImport = true);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingPage = false;
          _pageFailed = true;
        });
      }
    }
  }

  Future<void> _loadPage(int pageNo) async {
    if (_doc == null) return;
    setState(() {
      _loadingPage = true;
      _pageFailed = false;
    });
    try {
      final doc = _doc!;
      final img = await _onPage(() async {
        final page = await doc.getPage(pageNo);
        _pagePoints[pageNo] = Size(page.width, page.height);
        try {
          return await page.render(
            width: page.width * 2,
            height: page.height * 2,
            format: PdfPageImageFormat.jpeg,
          );
        } finally {
          await page.close();
        }
      });
      if (!mounted) return;
      setState(() {
        _pageImage = img;
        _currentPage = pageNo;
        _selectedId = null;
        _loadingPage = false;
        _tc.value = Matrix4.identity();
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingPage = false;
          _pageFailed = true;
        });
      }
    }
  }

  /// Tail of the queue that runs page access one task at a time. pdfx pages opened
  /// concurrently on one document race, so measuring in the background while a page renders
  /// could fail either.
  Future<void> _pageQueue = Future.value();

  Future<T> _onPage<T>(Future<T> Function() task) {
    final result = _pageQueue.then((_) => task());
    _pageQueue = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// Measures [pages] (every page when null) that have not been measured yet. A field on an
  /// unmeasured page cannot be converted to points, so Create would leave it out.
  Future<void> _measurePages([Iterable<int>? pages]) async {
    final doc = _doc;
    if (doc == null) return;
    for (final n in pages ?? [for (var n = 1; n <= _totalPages; n++) n]) {
      if (_pagePoints.containsKey(n)) continue;
      await _onPage(() async {
        final page = await doc.getPage(n);
        _pagePoints[n] = Size(page.width, page.height);
        await page.close();
      });
    }
  }

  /// Measures every page after fields arrive from the server. A failure is left for Create,
  /// which measures the pages it needs again and reports it there.
  Future<void> _measureAllPagesQuietly() async {
    try {
      await _measurePages();
    } catch (_) {}
  }

  /// Places a copy of [source] at the same spot on every other page.
  ///
  /// For what a form repeats on each page — name, date, initials. Each copy gets its own name,
  /// so the copies hold separate values; a shared name would link them into one field.
  Future<void> _copyToAllPages(EditorField source) async {
    if (_totalPages < 2) return;
    try {
      await _measurePages();
    } catch (_) {
      NotificationService.showSnackbar(text: L10n.current.formCopyToPagesFailed);
      return;
    }
    if (!mounted) return;
    _pushUndo();
    final taken = _pageFields.values.expand((l) => l).map((f) => f.name).toSet();
    var copies = 0;
    setState(() {
      for (var n = 1; n <= _totalPages; n++) {
        if (n == _currentPage) continue;
        var name = '${source.name}_p$n';
        while (taken.contains(name)) {
          name = '${source.type.wire}_${_autoName++}';
        }
        taken.add(name);
        final copy = source.copyAs(rect: source.rect, name: name);
        if (copy.group.isNotEmpty) copy.group = '${source.group}_p$n';
        _pageFields.putIfAbsent(n, () => []).add(copy);
        copies++;
      }
    });
    NotificationService.showSnackbar(
        text: L10n.current.formCopiedToPages(copies), kind: SnackKind.success);
  }

  // ── Points ────────────────────────────────────────────────────────────────────
  // A field's rect is stored as a fraction of the page, and `AcroFormSpecMapper` turns it into
  // PDF points by multiplying by the page size. These do the same multiplication, so what the
  // author reads on screen is exactly what the backend receives — not an approximation of it.

  /// The current page's size in PDF points, or A4 if it has not been measured yet.
  Size get _currentPagePoints => _pagePoints[_currentPage] ?? const Size(595, 842);

  /// Smallest field size, expressed as a fraction of the current page.
  Size _minFraction() {
    const minPoints = 4.0;
    final p = _currentPagePoints;
    return Size(minPoints / p.width, minPoints / p.height);
  }

  /// [f]'s rectangle in PDF points — the numbers the backend will be given.
  Rect _rectInPoints(EditorField f) {
    final p = _currentPagePoints;
    return Rect.fromLTWH(
      f.rect.left * p.width,
      f.rect.top * p.height,
      f.rect.width * p.width,
      f.rect.height * p.height,
    );
  }

  /// Writes [f]'s rectangle from PDF points, clamped to the page and to the minimum size.
  void _setRectFromPoints(EditorField f, Rect points) {
    final p = _currentPagePoints;
    final min = _minFraction();
    final w = (points.width / p.width).clamp(min.width, 1.0);
    final h = (points.height / p.height).clamp(min.height, 1.0);
    final l = (points.left / p.width).clamp(0.0, 1 - w);
    final t = (points.top / p.height).clamp(0.0, 1 - h);
    setState(() => f.rect = Rect.fromLTWH(l, t, w, h));
  }

  /// Every other field on this page, by name, with its size in points — so a field can be made
  /// exactly the size of one already placed. Forms repeat the same box; measuring it once
  /// should be enough.
  Map<String, Size> _sizesOfFieldsOtherThan(EditorField f) {
    final result = <String, Size>{};
    for (final other in _fields) {
      if (other.id == f.id) continue;
      final r = _rectInPoints(other);
      result[other.name] = Size(r.width, r.height);
    }
    return result;
  }

  /// "142.0, 318.5 pt" — where the field's top-left corner sits on the page.
  String _positionLabel(EditorField f) {
    final r = _rectInPoints(f);
    return '${r.left.toStringAsFixed(1)}, ${r.top.toStringAsFixed(1)} pt';
  }

  /// "12.0 x 12.0 pt" — the size the backend will be given.
  String _sizeLabel(EditorField f) {
    final r = _rectInPoints(f);
    return '${r.width.toStringAsFixed(1)} x ${r.height.toStringAsFixed(1)} pt';
  }

  EditorField? get _selected {
    for (final f in _fields) {
      if (f.id == _selectedId) return f;
    }
    return null;
  }

  int get _totalFields => _pageFields.values.fold(0, (a, b) => a + b.length);

  /// The display name for a stored reference: the PDF name, so a radio option shows its group.
  String _nameForId(engine.FormSchema schema, engine.FieldRef ref) {
    for (final field in schema.fields) {
      if (field.id == ref.id) {
        return formFieldTypes[field.typeId].isGrouped ? field.group : field.name;
      }
    }
    return ref.name ?? ref.id; // deleted target: show what it used to be
  }

  /// Lists the fields on this page so one can be found by name rather than hunted for on the
  /// canvas, and reordered to set the tab order of the finished PDF.
  void _showFieldList() {
    showModalBottomSheet(
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.surface))),
      context: context,
      // Without this the sheet runs under the status bar and the display cutout —
      // on a punch-hole phone the top of a tall sheet sits behind the camera.
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      // Rebuilt from the live list after each change; a copy taken once snapped rows back
      // after a drag, and the next drag then moved the wrong field.
      builder: (_) => StatefulBuilder(
        builder: (context, setSheet) => FieldListSheet(
          fields: List<EditorField>.from(_fields),
          selectedId: _selectedId,
          groupColor: _groupColor,
          groupLetter: _groupLetter,
          onSelect: (f) => setState(() => _selectedId = f.id),
          onReorder: (oldIndex, newIndex) {
            _pushUndo();
            setState(() {
              final moved = _fields.removeAt(oldIndex);
              _fields.insert(newIndex, moved);
            });
            setSheet(() {});
          },
          onSortByPosition: () {
            _pushUndo();
            setState(_sortFieldsByPosition);
            setSheet(() {});
          },
        ),
      ),
    );
  }

  /// Orders this page's fields as they are read: top to bottom, left to right within a row.
  ///
  /// List order is the PDF's tab order. Fields whose tops are within half the shorter one's
  /// height of each other count as one row, so a row of slightly misaligned boxes still reads
  /// left to right.
  void _sortFieldsByPosition() {
    _fields.sort((a, b) {
      final rowTolerance = math.min(a.rect.height, b.rect.height) / 2;
      if ((a.rect.top - b.rect.top).abs() > rowTolerance) {
        return a.rect.top.compareTo(b.rect.top);
      }
      return a.rect.left.compareTo(b.rect.left);
    });
  }

  /// Records the current layout so the next change can be undone.
  ///
  /// Consecutive calls with the same non-null [coalesceKey] keep the first snapshot only. Only
  /// continuous input (typing, the nudge pad) passes one; a tap is always its own step.
  void _pushUndo({String? coalesceKey}) {
    _scheduleDraftSave();
    if (coalesceKey != null && coalesceKey == _lastUndoKey) return;
    _lastUndoKey = coalesceKey;
    _undoStack.add(_snapshot());
    if (_undoStack.length > _maxUndo) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  _Snapshot _snapshot() => (
        schema: const engine.SchemaCodec().encode(_toSchema()),
        replacesExisting: _replacesExisting,
      );

  void _undo() => _step(from: _undoStack, to: _redoStack);

  void _redo() => _step(from: _redoStack, to: _undoStack);

  void _step({required List<_Snapshot> from, required List<_Snapshot> to}) {
    if (from.isEmpty) return;
    to.add(_snapshot());
    _lastUndoKey = null;
    final target = from.removeLast();
    // Undoing "Edit existing" must also drop the replace flag, or Create would delete the
    // document's original form while building only the fields placed by hand.
    _replacesExisting = target.replacesExisting;
    _applySchema(const engine.SchemaCodec().decode(target.schema));
    setState(() => _selectedId = null);
    _scheduleDraftSave();
  }

  void _scheduleDraftSave() {
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(const Duration(seconds: 2), _saveDraft);
  }

  void _saveDraft() {
    final store = _drafts;
    if (store != null) {
      unawaited(store.save(widget.file.path, _toSchema(), replacesExisting: _replacesExisting));
    }
  }

  Future<void> _loadExistingFields() async {
    setState(() => _offerImport = false);
    final upload = await readForUpload(widget.file);
    if (upload == null || !mounted) return;
    runTool((token) => GetFormFieldsEvent(
          getFormFields: GetFormFields(file: upload),
          stateKey: HttpStates.formEditorFields,
          cancelToken: token,
        ));
  }

  Future<void> _detectFields() async {
    final upload = await readForUpload(widget.file);
    if (upload == null || !mounted) return;
    runTool((token) => DetectFormFieldsEvent(file: GetFormFields(file: upload), cancelToken: token));
  }

  /// Adds the server's suggestions as one undo step, skipping any that overlap a field already
  /// placed and renaming any whose name is taken.
  void _onDetectedFields(List raw) {
    final suggested = ExistingFormImport.fromJson(
        raw.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList());
    final accepted = {
      for (final e in suggested.entries)
        e.key: [
          for (final f in e.value)
            if (!(_pageFields[e.key] ?? const []).any((p) => p.rect.overlaps(f.rect))) f,
        ],
    };
    _avoidNameClashes(accepted.values.expand((l) => l));
    var added = 0;
    _pushUndo();
    setState(() {
      accepted.forEach((page, fields) {
        _pageFields.putIfAbsent(page, () => []).addAll(fields);
        added += fields.length;
      });
    });
    unawaited(_measureAllPagesQuietly());
    NotificationService.showSnackbar(
      text: added == 0 ? L10n.current.formDetectNone : L10n.current.formDetected(added),
      kind: added == 0 ? SnackKind.info : SnackKind.success,
    );
  }

  /// Renames [incoming] fields whose name or group is already used by a placed field.
  ///
  /// A group is renamed once for all of its options, so a radio group arriving with the same
  /// name as one already placed stays one group rather than merging into the other.
  void _avoidNameClashes(Iterable<EditorField> incoming) {
    final placed = _pageFields.values.expand((l) => l);
    final taken = {
      for (final f in placed) f.name,
      for (final f in placed)
        if (f.group.isNotEmpty) f.group,
    };
    final groups = <String, String>{};
    for (final f in incoming) {
      if (f.group.isNotEmpty) {
        f.group = groups.putIfAbsent(f.group, () => ExistingFormImport.uniqueName(f.group, taken));
      }
      f.name = ExistingFormImport.uniqueName(f.name, taken);
    }
  }

  void _onExistingFields(List raw) {
    final imported = ExistingFormImport.fromJson(
        raw.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList());
    if (imported.isEmpty) {
      NotificationService.showSnackbar(text: L10n.current.formNoExistingFields, kind: SnackKind.info);
      return;
    }
    _avoidNameClashes(imported.values.expand((l) => l));
    _pushUndo();
    setState(() {
      imported.forEach((page, fields) => _pageFields.putIfAbsent(page, () => []).addAll(fields));
      _replacesExisting = true;
      _autoName = 1 + _highestAutoNameIn(_toSchema());
    });
    unawaited(_measureAllPagesQuietly());
    NotificationService.showSnackbar(
        text: L10n.current.formLoadedExisting(imported.values.fold(0, (a, l) => a + l.length)),
        kind: SnackKind.success);
  }

  /// Copies the selected field, offset slightly so the copy is visibly separate.
  ///
  /// A radio option's copy joins its group as a new option: a straight copy shared the
  /// original's on-state, so the two options could only ever be selected together.
  void _duplicate(EditorField source) {
    _pushUndo();
    final rect = Rect.fromLTWH(
      (source.rect.left + 0.02).clamp(0.0, 1 - source.rect.width),
      (source.rect.top + 0.02).clamp(0.0, 1 - source.rect.height),
      source.rect.width,
      source.rect.height,
    );
    final EditorField copy;
    if (source.type.isGrouped) {
      final n = _nextOptionNumber(source.group);
      copy = source.copyAs(rect: rect, name: '${source.group}_$n')
        ..exportValue = 'option_$n'
        ..checked = false;
    } else {
      copy = source.copyAs(rect: rect, name: '${source.type.wire}_${_autoName++}');
    }
    setState(() {
      _fields.add(copy);
      _selectedId = copy.id;
    });
  }

  void _delete(EditorField f) {
    _pushUndo();
    setState(() {
      _fields.remove(f);
      _selectedId = null;
      if (!f.type.isGrouped) return;
      final all = _pageFields.values.expand((l) => l);
      final survivor = all.where((o) => o.type.isGrouped && o.group == f.group).firstOrNull;
      if (survivor == null) return;
      for (final o in all) {
        o.repointRefs(f.id, survivor.id);
      }
    });
  }

  /// The part of the page currently on screen, in page fractions.
  ///
  /// `InteractiveViewer` is constrained, so the scene is exactly the canvas size and the matrix
  /// is a translate-and-scale of it. Inverting that matrix gives the visible scene rect; dividing
  /// by the canvas size turns it into the fractions everything else in the editor speaks.
  /// Null before the canvas has laid out, or when nothing is zoomed.
  Rect? get _visibleFraction {
    final canvas = _canvasSize;
    if (canvas == null || canvas.isEmpty) return null;
    final visible = MatrixUtils.inverseTransformRect(
        _tc.value, Offset.zero & canvas);
    return Rect.fromLTRB(
      (visible.left / canvas.width).clamp(0.0, 1.0),
      (visible.top / canvas.height).clamp(0.0, 1.0),
      (visible.right / canvas.width).clamp(0.0, 1.0),
      (visible.bottom / canvas.height).clamp(0.0, 1.0),
    );
  }

  void _addField(FieldType type) {
    final size = type.defaultSizeOn(_pagePoints[_currentPage]);
    // Stack each new field under the previous one instead of nudging it by a fixed step.
    // The old step was 0.05 of the page while a Paragraph field is 0.12 tall, so placing a
    // few in a row buried them in each other and every one had to be dragged apart first.
    const gap = 0.012;
    double left = 0.12;
    double top = 0.18;
    if (_fields.isNotEmpty) {
      final last = _fields.last.rect;
      left = last.left;
      top = last.bottom + gap;
      if (top + size.height > 1.0) {
        // Off the bottom of the page — start a fresh column rather than stacking into the margin.
        top = 0.18;
        left = last.left + last.width + gap;
        if (left + size.width > 1.0) left = 0.12;
      }
    }
    // Zoomed in, the cascade above can land far outside what the author is looking at — the
    // field was created and selected but simply never appeared, and the nudge pad then moved
    // something invisible. Place it in the middle of the visible page instead, unless the
    // cascade already puts it somewhere on screen.
    final visible = _visibleFraction;
    if (visible != null &&
        !visible.contains(Offset(left + size.width / 2, top + size.height / 2))) {
      left = visible.center.dx - size.width / 2;
      top = visible.center.dy - size.height / 2;
      left = left.clamp(visible.left, math.max(visible.left, visible.right - size.width));
      top = top.clamp(visible.top, math.max(visible.top, visible.bottom - size.height));
    }
    _pushUndo();
    left = left.clamp(0.0, 1 - size.width);
    top = top.clamp(0.0, 1 - size.height);
    final n = _autoName++;
    final field = EditorField(
        type: type,
        rect: Rect.fromLTWH(left, top, size.width, size.height),
        name: '${type.wire}_$n');
    if (type.groupable) {
      // Its own group, so a second toggle placed later is a separate question until the author
      // explicitly adds it to this one. The export value is the PDF's on-state and only means
      // anything for a radio; a checkbox's is fixed at "Yes" by the backend.
      field.group = '${type.wire}_group_$n';
      if (type.isGrouped) field.exportValue = 'option_1';
    }
    setState(() {
      _fields.add(field);
      _selectedId = field.id;
    });
  }

  /// The lowest option number not already used by [group]'s names or on-states. Counting
  /// siblings reused a number after a deletion, giving two options one PDF name or one on-state.
  int _nextOptionNumber(String group) {
    final siblings = _pageFields.values.expand((l) => l).where((f) => f.group == group).toList();
    var n = siblings.length + 1;
    while (siblings.any((f) => f.name == '${group}_$n' || f.exportValue == 'option_$n')) {
      n++;
    }
    return n;
  }

  /// Adds another option to [source]'s group, placed just below it.
  ///
  /// This is what makes a grouped question workable on a real document: the options of one
  /// question rarely sit in a neat column — on a bank form each sits beside its own printed
  /// label — so a new option is created linked but free, and the author drags it into place.
  void _addOptionToGroup(EditorField source) {
    _pushUndo();
    final n = _nextOptionNumber(source.group);
    final copy = EditorField(
      type: source.type,
      rect: Rect.fromLTWH(
        source.rect.left,
        (source.rect.bottom + 0.012).clamp(0.0, 1 - source.rect.height),
        source.rect.width,
        source.rect.height,
      ),
      name: '${source.group}_$n',
    )
      ..group = source.group
      // Only a radio's on-state distinguishes its options; a checkbox keeps the "Yes" every
      // other checkbox exports, which is what fill tools send when ticking it.
      ..exportValue = source.type.isGrouped ? 'option_$n' : ''
      // A new option starts unlabelled rather than inheriting the sibling's caption, which
      // would put "Savings" beside every circle in the group.
      ..labelSize = source.labelSize
      ..labelPosition = source.labelPosition
      ..decimalPlaces = source.decimalPlaces
      ..groupDigits = source.groupDigits
      ..required = source.required
      ..tooltip = source.tooltip;
    setState(() {
      _fields.add(copy);
      _selectedId = copy.id;
    });
  }

  /// Adds a group of linked [type] (radio or checkbox) options in a neat column
  /// from a list of labels. Radios share one group name; checkboxes share a base.
  void _addGroup(FieldType type, List<String> labels) {
    _pushUndo();
    final size = type.defaultSizeOn(_pagePoints[_currentPage]);
    // Anchored to what the author is looking at, for the same reason _addField is: a group
    // dropped at a fixed (0.12, 0.2) while zoomed in simply never appeared.
    final visible = _visibleFraction;
    final originLeft = visible == null ? 0.12 : visible.left + 0.02;
    final originTop = visible == null ? 0.2 : visible.top + 0.02;
    final groupName = '${type.wire}_group_${_autoName++}';
    setState(() {
      for (int i = 0; i < labels.length; i++) {
        final top = (originTop + i * (size.height + 0.03)).clamp(0.0, 1 - size.height);
        final f = EditorField(
            type: type,
            rect: Rect.fromLTWH(originLeft.clamp(0.0, 1 - size.width), top, size.width, size.height),
            name: '${groupName}_${i + 1}');
        // Gated on `groupable`, not `isGrouped`. With the narrower gate this whole block was
        // skipped for checkboxes, so "Check group" silently threw away every label the author
        // typed into the dialog and produced unnamed, ungrouped boxes.
        if (type.groupable) {
          f.group = groupName;
          // What the author typed is the caption too — that is what they meant by it.
          f.label = labels[i];
          // The export value is an ASCII on-state name, not the caption. The API sanitises it
          // with [^A-Za-z0-9_] -> _, so Hindi labels such as "पुरुष" and "महिला" both collapsed
          // to "___": the kids shared one on-state and picking either selected the whole group.
          if (type.isGrouped) f.exportValue = 'option_${i + 1}';
        }
        _fields.add(f);
        if (i == labels.length - 1) _selectedId = f.id;
      }
    });
  }

  Future<void> _promptGroup(FieldType type) async {
    // Localized because they become the captions drawn on the page. They are no longer used as
    // export values — see _addGroup.
    //
    // Through the shared prompt, which owns its controller. The version here created one in this
    // method and never released it — a leak per prompt — and the obvious fix, disposing after
    // the dialog returns, is the bug that crashed the sticky-note dialog: the route is still
    // animating out and its TextField is still listening. See [promptForText].
    final entered = await promptForText(
      context,
      title: L10n.of(context).formGroupTitle(type.localizedLabel(context)),
      initial: [1, 2, 3].map(L10n.current.optionLabelDefault).join(', '),
      helperText: L10n.of(context).optionLabelsHint,
      confirmLabel: L10n.of(context).add,
    );
    if (entered == null) return;

    final labels =
        entered.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (labels.isNotEmpty) _addGroup(type, labels);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        // The title still read "Form Edit…" with a full-size Create button beside two icons.
        // Reclaiming the default 16px gap and tightening the button is what makes it fit.
        titleSpacing: 0,
        title: Text(ToolStrings.name(context, 'fill-form'), overflow: TextOverflow.ellipsis),
        actions: [
          // Only two icons besides Create. Undo, the field list, duplicate and fit all moved
          // into the overflow: with them inline the title had no room and truncated to "For…",
          // and adding the preview toggle would have made it worse.
          IconButton(
            icon: Icon(_previewMode ? Icons.visibility_off_outlined : Icons.visibility_outlined),
            tooltip: _previewMode
                ? L10n.of(context).formShowEditingAids
                : L10n.of(context).formPreviewOutput,
            isSelected: _previewMode,
            onPressed: () => setState(() => _previewMode = !_previewMode),
          ),
          PopupMenuButton<String>(
            tooltip: L10n.of(context).actionMore,
            onSelected: (v) {
              switch (v) {
                case 'undo':
                  _undo();
                case 'redo':
                  _redo();
                case 'fields':
                  _showFieldList();
                case 'duplicate':
                  final selected = _fields.where((f) => f.id == _selectedId).firstOrNull;
                  if (selected != null) _duplicate(selected);
                case 'detect':
                  _detectFields();
                case 'copyToPages':
                  final selected = _fields.where((f) => f.id == _selectedId).firstOrNull;
                  if (selected != null) _copyToAllPages(selected);
                case 'fit':
                  setState(() => _tc.value = Matrix4.identity());
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'undo',
                enabled: _undoStack.isNotEmpty,
                child: Row(children: [
                  const Icon(Icons.undo, size: 20),
                  const SizedBox(width: 12),
                  Text(L10n.of(context).undoAction),
                ]),
              ),
              PopupMenuItem(
                value: 'redo',
                enabled: _redoStack.isNotEmpty,
                child: Row(children: [
                  const Icon(Icons.redo, size: 20),
                  const SizedBox(width: 12),
                  Text(L10n.of(context).redo),
                ]),
              ),
              PopupMenuItem(
                value: 'detect',
                child: Row(children: [
                  const Icon(Icons.auto_fix_high_outlined, size: 20),
                  const SizedBox(width: 12),
                  Text(L10n.of(context).formDetectFields),
                ]),
              ),
              PopupMenuItem(
                value: 'fields',
                child: Row(children: [
                  const Icon(Icons.list_alt_outlined, size: 20),
                  const SizedBox(width: 12),
                  Text(L10n.of(context).a11yOpenFieldList),
                ]),
              ),
              PopupMenuItem(
                value: 'duplicate',
                enabled: _selectedId != null,
                child: Row(children: [
                  const Icon(Icons.copy_all_outlined, size: 20),
                  const SizedBox(width: 12),
                  Text(L10n.of(context).duplicateField),
                ]),
              ),
              // Radio options are excluded: a copy on another page would be a one-option group.
              if (_totalPages > 1)
                PopupMenuItem(
                  value: 'copyToPages',
                  enabled: _selected != null && !_selected!.type.isGrouped,
                  child: Row(children: [
                    const Icon(Icons.file_copy_outlined, size: 20),
                    const SizedBox(width: 12),
                    Text(L10n.of(context).formCopyToAllPages),
                  ]),
                ),
              PopupMenuItem(
                value: 'fit',
                child: Row(children: [
                  const Icon(Icons.fit_screen_outlined, size: 20),
                  const SizedBox(width: 12),
                  Text(L10n.of(context).fitToScreen),
                ]),
              ),
            ],
          ),
          // Primary action — enabled once there's at least one field and no
          // submit in flight.
          BlocBuilder<PdfBloc, PdfState>(
            buildWhen: (p, c) => p.httpStates[HttpStates.createForm] != c.httpStates[HttpStates.createForm],
            builder: (context, state) {
              final busy = state.httpStates[HttpStates.createForm]?.loading == true;
              return Padding(
                padding: const EdgeInsets.fromLTRB(2, 8, 8, 8),
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: (_totalFields > 0 && !busy) ? _onSave : null,
                  child: Text(L10n.of(context).create),
                ),
              );
            },
          ),
        ],
      ),
      body: ToolPane(canvas: true, child: BlocConsumer<PdfBloc, PdfState>(
        buildWhen: (p, c) =>
            p.httpStates[HttpStates.createForm] != c.httpStates[HttpStates.createForm] ||
            p.httpStates[HttpStates.detectFormFields] != c.httpStates[HttpStates.detectFormFields],
        listenWhen: (p, c) =>
            p.httpStates[HttpStates.createForm] != c.httpStates[HttpStates.createForm] ||
            p.httpStates[HttpStates.formEditorFields] != c.httpStates[HttpStates.formEditorFields] ||
            p.httpStates[HttpStates.detectFormFields] != c.httpStates[HttpStates.detectFormFields],
        listener: (context, state) {
          final detected = state.httpStates[HttpStates.detectFormFields];
          if (detected?.done == true || detected?.error != null) {
            final raw = detected?.extras?['fields'];
            if (detected?.done == true) {
              _onDetectedFields(raw is List ? raw : const []);
            } else {
              NotificationService.showSnackbar(text: detected!.error ?? L10n.current.errToolFailed);
            }
            resetToolState([HttpStates.detectFormFields]);
            return;
          }
          final existing = state.httpStates[HttpStates.formEditorFields];
          if (existing?.done == true || existing?.error != null) {
            final raw = existing?.extras?['fields'];
            if (existing?.done == true) {
              _onExistingFields(raw is List ? raw : const []);
            } else {
              NotificationService.showSnackbar(text: existing!.error ?? L10n.current.errToolFailed);
            }
            resetToolState([HttpStates.formEditorFields]);
            return;
          }
          handleToolState(state.httpStates[HttpStates.createForm], successMessage: L10n.current.formCreated);
        },
        builder: (context, state) {
          return Stack(children: [
            // The pane's own width, not the window's: the properties panel and the palette both
            // live inside it.
            LayoutBuilder(builder: (context, constraints) {
              final docked =
                  windowSizeFor(constraints.maxWidth) == WindowSize.expanded;
              if (_docked != docked) {
                // After the frame: this runs during layout, and the only thing the flag gates
                // is whether a *future* tap opens a sheet or fills the panel.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) setState(() => _docked = docked);
                });
              }
              final canvas = Column(children: [
                if (_offerImport)
                  MaterialBanner(
                    leading: const Icon(Icons.ballot_outlined),
                    content: Text(L10n.of(context).formExistingDetected),
                    actions: [
                      TextButton(
                        onPressed: () => setState(() => _offerImport = false),
                        child: Text(L10n.of(context).formAddNewFields),
                      ),
                      FilledButton.tonal(
                        onPressed: _loadExistingFields,
                        child: Text(L10n.of(context).formEditExisting),
                      ),
                    ],
                  ),
                Expanded(
                  child: _loadingPage
                      ? const Center(child: CircularProgressIndicator())
                      : _pageFailed
                          ? ToolErrorState(
                              message: L10n.of(context).formPageLoadFailed,
                              onRetry: () => _doc == null ? _open() : _loadPage(_currentPage),
                            )
                          : _buildCanvasArea(theme),
                ),
                // Horizontal strip on a phone; a grouped column in the gutter when docked,
                // where a scroller of eleven items is the wrong shape for 1280dp.
                if (!docked) _buildPalette(theme),
              ]);
              if (!docked) return canvas;
              final selected = _fields.where((f) => f.id == _selectedId).firstOrNull;
              return Row(children: [
                _buildPaletteColumn(theme),
                VerticalDivider(width: 1, thickness: 1, color: theme.dividerColor),
                Expanded(child: canvas),
                if (selected != null) ...[
                  VerticalDivider(width: 1, thickness: 1, color: theme.dividerColor),
                  SizedBox(
                      width: _propertiesPanelWidth,
                      child: _buildPropertiesPanel(theme, selected)),
                ],
              ]);
            }),
            if (state.httpStates[HttpStates.detectFormFields]?.loading == true)
              processingOverlay(state.httpStates[HttpStates.detectFormFields],
                  label: L10n.of(context).formDetecting)
            else
              processingOverlay(state.httpStates[HttpStates.createForm],
                  label: L10n.of(context).creatingForm),
          ]);
        },
      )),
    );
  }

  // ── Canvas ──────────────────────────────────────────────────────────────────

  Widget _buildCanvasArea(ThemeData theme) {
    return Stack(children: [
      Positioned.fill(child: _buildCanvas(theme)),
      // Floating page navigator (only when multi-page).
      if (_totalPages > 1)
        Positioned(
          top: 10,
          left: 0,
          right: 0,
          child: Center(child: _pagePill(theme)),
        ),
      // Precision controls for the selected field. A drag moves in whole logical pixels, and at
      // fit scale one pixel is roughly 1.5pt on A4 — so a field simply cannot be landed on a
      // printed box by finger alone. These move it a point at a time.
      if (_selected != null && !_previewMode)
        Positioned(right: 8, bottom: 12, child: _nudgePad(theme)),
      // Zoom, so a 12pt box is big enough to aim at.
      Positioned(left: 8, bottom: 12, child: _zoomPad(theme)),
      // Empty-state hint for the current page.
      if (_fields.isEmpty)
        // Above the zoom and nudge pads, not beside them. Centred on the same bottom line it
        // only cleared them while the text stayed short: the Hindi hint is half again as long
        // and ran straight under the zoom control.
        Positioned(
          bottom: 74,
          left: 16,
          right: 16,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              // Opaque, not a 10% tint. The hint lands across the seam between the white page
              // and the dark band below it, and a translucent fill took its colour from
              // whichever half it covered — so the pill read as two mismatched halves.
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                border: Border.all(color: theme.colorScheme.primary.withValues(alpha: 0.45)),
                borderRadius: BorderRadius.circular(AppRadius.surface),
              ),
              child: Text(L10n.of(context).tapFieldToPlace,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12.5,
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w600)),
            ),
          ),
        ),
    ]);
  }

  Widget _pagePill(ThemeData theme) {
    return Material(
      elevation: 2,
      borderRadius: BorderRadius.circular(AppRadius.surface),
      color: theme.colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.chevron_left, size: 20),
            tooltip: L10n.of(context).previousPage,
            onPressed: _currentPage > 1 ? () => _loadPage(_currentPage - 1) : null,
          ),
          Text('$_currentPage / $_totalPages', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.chevron_right, size: 20),
            tooltip: L10n.of(context).nextPage,
            onPressed: _currentPage < _totalPages ? () => _loadPage(_currentPage + 1) : null,
          ),
        ]),
      ),
    );
  }

  /// One-point nudge in each direction for the selected field.
  Widget _nudgePad(ThemeData theme) {
    final l = L10n.of(context);
    Widget arrow(IconData icon, Offset deltaPoints, String label) => Semantics(
          button: true,
          label: label,
          child: IconButton(
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
            icon: Icon(icon),
            // Same string the Semantics label uses: the arrows are four identical
            // glyphs in a cluster, so which one moves which way has to be sayable.
            tooltip: label,
            onPressed: () => _nudge(deltaPoints),
          ),
        );

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(AppRadius.surface),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        arrow(Icons.keyboard_arrow_up, const Offset(0, -1), l.nudgeUp),
        Row(mainAxisSize: MainAxisSize.min, children: [
          arrow(Icons.keyboard_arrow_left, const Offset(-1, 0), l.nudgeLeft),
          arrow(Icons.keyboard_arrow_right, const Offset(1, 0), l.nudgeRight),
        ]),
        arrow(Icons.keyboard_arrow_down, const Offset(0, 1), l.nudgeDown),
      ]),
    );
  }

  /// Moves the selected field by [deltaPoints] PDF points and shows the new position.
  void _nudge(Offset deltaPoints) {
    final f = _selected;
    if (f == null) return;
    _pushUndo(coalesceKey: '${f.id}:nudge');
    final r = _rectInPoints(f);
    _setRectFromPoints(f, r.translate(deltaPoints.dx, deltaPoints.dy));
    setState(() => _dragReadout = _positionLabel(f));
  }

  /// Zoom in/out with a readout, next to the canvas rather than buried in the overflow menu.
  Widget _zoomPad(ThemeData theme) {
    return AnimatedBuilder(
      animation: _tc,
      builder: (context, _) {
        final scale = _tc.value.getMaxScaleOnAxis();
        void zoomTo(double target) {
          final clamped = target.clamp(1.0, _maxZoom);
          final canvas = _canvasSize;
          if (canvas == null || canvas.isEmpty) {
            setState(() =>
                _tc.value = Matrix4.identity()..scaleByDouble(clamped, clamped, 1, 1));
            return;
          }
          // Zoom about the centre of what is on screen. Resetting to a pure scale snapped the
          // page back to its top-left corner on every tap, throwing away wherever the author
          // had panned to.
          final focus = MatrixUtils.inverseTransformRect(
                  _tc.value, Offset.zero & canvas)
              .center;
          setState(() {
            _tc.value = Matrix4.identity()
              ..translateByDouble(canvas.width / 2, canvas.height / 2, 0, 1)
              ..scaleByDouble(clamped, clamped, 1, 1)
              ..translateByDouble(-focus.dx, -focus.dy, 0, 1);
          });
        }

        return Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.surface.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(AppRadius.surface),
            border: Border.all(color: theme.dividerColor),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              tooltip: L10n.of(context).zoomOut,
              icon: const Icon(Icons.remove),
              onPressed: scale > 1.01 ? () => zoomTo(scale / 1.5) : null,
            ),
            ExcludeSemantics(
              child: Text('${(scale * 100).round()}%',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
            ),
            IconButton(
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              tooltip: L10n.of(context).zoomIn,
              icon: const Icon(Icons.add),
              onPressed: scale < _maxZoom - 0.01 ? () => zoomTo(scale * 1.5) : null,
            ),
          ]),
        );
      },
    );
  }

  Widget _buildCanvas(ThemeData theme) {
    return LayoutBuilder(builder: (ctx, constraints) {
      final pageSize = _pagePoints[_currentPage] ?? const Size(595, 842);
      final pageAspect = pageSize.width / pageSize.height;
      final areaAspect = constraints.maxWidth / constraints.maxHeight;
      double dispW, dispH;
      if (pageAspect > areaAspect) {
        dispW = constraints.maxWidth;
        dispH = dispW / pageAspect;
      } else {
        dispH = constraints.maxHeight;
        dispW = dispH * pageAspect;
      }
      // Cached so field placement can reach it. These are the only numbers that relate scene
      // coordinates to the page, and _addField had no way to see them — which is why a field
      // placed while zoomed in landed outside the viewport.
      _canvasSize = Size(dispW, dispH);

      return Center(
        child: SizedBox(
          width: dispW,
          height: dispH,
          // Clip.none so edge handles of a selected field aren't cut off.
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 10)],
                ),
                child: InteractiveViewer(
                  transformationController: _tc,
                  minScale: 1,
                  // 5x was not enough to see a 12pt checkbox, let alone place one: at fit scale
                  // on a phone a point is well under a logical pixel.
                  maxScale: _maxZoom,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) => _selectAt(d.localPosition, dispW, dispH),
                    // A plain drag pans the page, so press-and-hold picks up any field and moves
                    // it without selecting it first.
                    onLongPressStart: (d) {
                      final hit = _fieldAt(d.localPosition, dispW, dispH);
                      if (hit == null) return;
                      setState(() => _selectedId = hit.id);
                      _lastLongPress = d.localPosition;
                      _startDrag(hit);
                    },
                    onLongPressMoveUpdate: (d) {
                      final f = _selected;
                      final last = _lastLongPress;
                      if (f == null || last == null || _dragRaw == null) return;
                      final delta = d.localPosition - last;
                      _lastLongPress = d.localPosition;
                      _dragBy(f, Offset(delta.dx / dispW, delta.dy / dispH));
                    },
                    onLongPressEnd: (_) {
                      _lastLongPress = null;
                      _endDrag();
                    },
                    child: Stack(clipBehavior: Clip.none, children: [
                      if (_pageImage != null)
                        Positioned.fill(child: Image.memory(_pageImage!.bytes, fit: BoxFit.fill)),
                      // Under the fields: a group's boundary, so membership does not rest on
                      // colour alone (WCAG 1.4.1) and a mistakenly shared name is visible as
                      // one box drawn around fields that were never meant to be linked.
                      if (!_previewMode)
                        ..._groupOrder.map((g) => _groupOutline(g, dispW, dispH, theme)),
                      ..._fields.map((f) => _fieldVisual(f, dispW, dispH, theme)),
                      ..._guides(dispW, dispH, theme),
                    ]),
                  ),
                ),
              ),
            ),
            AnimatedBuilder(
              animation: _tc,
              builder: (context, _) {
                final f = _selected;
                if (f == null) return const SizedBox.shrink();
                return _buildHandles(f, dispW, dispH, theme);
              },
            ),
          ]),
        ),
      );
    });
  }

  void _selectAt(Offset local, double dispW, double dispH) {
    final hit = _fieldAt(local, dispW, dispH);
    setState(() => _selectedId = hit?.id);
  }

  /// The field under a point on the canvas (scene coordinates), topmost first.
  ///
  /// Falls back to the nearest field within a finger's slop: at fit scale a 12pt checkbox is
  /// about 11 pixels wide, so an exact hit test missed most taps aimed at one.
  EditorField? _fieldAt(Offset local, double dispW, double dispH) {
    final p = Offset(local.dx / dispW, local.dy / dispH);
    for (final f in _fields.reversed) {
      if (f.rect.contains(p)) return f;
    }
    final slop = _tapSlopPx / _tc.value.getMaxScaleOnAxis();
    EditorField? nearest;
    var best = double.infinity;
    for (final f in _fields.reversed) {
      final r = Rect.fromLTRB(f.rect.left * dispW, f.rect.top * dispH, f.rect.right * dispW,
          f.rect.bottom * dispH);
      final dx = math.max(0.0, math.max(r.left - local.dx, local.dx - r.right));
      final dy = math.max(0.0, math.max(r.top - local.dy, local.dy - r.bottom));
      final d = math.sqrt(dx * dx + dy * dy);
      if (d <= slop && d < best) {
        best = d;
        nearest = f;
      }
    }
    return nearest;
  }

  void _startDrag(EditorField f) {
    _pushUndo();
    _dragRaw = f.rect;
  }

  void _endDrag() {
    setState(() {
      _dragRaw = null;
      _dragReadout = null;
      _guideXs = const [];
      _guideYs = const [];
    });
    // The save scheduled when the drag started may already have run with the old position.
    _scheduleDraftSave();
  }

  /// Moves [f] by [delta] page fractions, snapping its edges and centre to other fields on the
  /// page and to the page centre when they come within [_snapPx] on screen.
  void _dragBy(EditorField f, Offset delta) {
    final raw = (_dragRaw ?? f.rect).shift(delta);
    _dragRaw = raw;
    final canvas = _canvasSize;
    final scale = _tc.value.getMaxScaleOnAxis();
    final tolX = canvas == null ? 0.0 : _snapPx / scale / canvas.width;
    final tolY = canvas == null ? 0.0 : _snapPx / scale / canvas.height;
    final others = _fields.where((o) => o.id != f.id).map((o) => o.rect);
    final xs = [0.5, for (final o in others) ...[o.left, o.center.dx, o.right]];
    final ys = [0.5, for (final o in others) ...[o.top, o.center.dy, o.bottom]];

    (double, double?) snap(List<double> edges, List<double> targets, double tol) {
      double? bestShift;
      double? line;
      for (final e in edges) {
        for (final t in targets) {
          final shift = t - e;
          if (shift.abs() <= tol && (bestShift == null || shift.abs() < bestShift.abs())) {
            bestShift = shift;
            line = t;
          }
        }
      }
      return (bestShift ?? 0, line);
    }

    final (sx, gx) = snap([raw.left, raw.center.dx, raw.right], xs, tolX);
    final (sy, gy) = snap([raw.top, raw.center.dy, raw.bottom], ys, tolY);
    setState(() {
      f.rect = Rect.fromLTWH(
        (raw.left + sx).clamp(0.0, 1 - raw.width),
        (raw.top + sy).clamp(0.0, 1 - raw.height),
        raw.width,
        raw.height,
      );
      _guideXs = gx == null ? const [] : [gx];
      _guideYs = gy == null ? const [] : [gy];
      _dragReadout = _positionLabel(f);
    });
  }

  /// Snap guides, drawn in scene coordinates so they track zoom.
  List<Widget> _guides(double dispW, double dispH, ThemeData theme) {
    final color = theme.colorScheme.tertiary;
    final thickness = 1 / _tc.value.getMaxScaleOnAxis();
    return [
      for (final x in _guideXs)
        Positioned(left: x * dispW - thickness / 2, top: 0, bottom: 0, width: thickness,
            child: ColoredBox(color: color)),
      for (final y in _guideYs)
        Positioned(top: y * dispH - thickness / 2, left: 0, right: 0, height: thickness,
            child: ColoredBox(color: color)),
    ];
  }

  /// Distinct colours for grouped fields.
  ///
  /// Chosen to stay legible over a white page and to remain distinguishable for the common
  /// forms of colour blindness (blue/orange/purple/teal carry different lightness as well as
  /// hue). Colour alone is never the only cue — every grouped field also carries the group's
  /// letter, so the grouping survives a greyscale print or a colour-blind reader.
  static const List<Color> _groupPalette = [
    Color(0xFF1565C0), // blue
    Color(0xFFEF6C00), // orange
    Color(0xFF6A1B9A), // purple
    Color(0xFF00838F), // teal
    Color(0xFFC62828), // red
    Color(0xFF2E7D32), // green
    Color(0xFF4E342E), // brown
    Color(0xFFAD1457), // pink
  ];

  /// Groups on the current page, in the order they first appear, so a group's colour and
  /// letter stay put while the author works rather than shuffling on every edit.
  List<String> get _groupOrder {
    final seen = <String>[];
    for (final f in _fields) {
      if (f.type.groupable && f.group.isNotEmpty && !seen.contains(f.group)) {
        seen.add(f.group);
      }
    }
    return seen;
  }

  Color _groupColor(String group) {
    final index = _groupOrder.indexOf(group);
    return index < 0 ? Colors.grey : _groupPalette[index % _groupPalette.length];
  }

  /// A, B, C… for the group. Wraps to A1, B1… beyond 26 groups, which no real form reaches
  /// but which keeps the label unambiguous if one does.
  String _groupLetter(String group) {
    final index = _groupOrder.indexOf(group);
    if (index < 0) return '?';
    final letter = String.fromCharCode(65 + (index % 26));
    final cycle = index ~/ 26;
    return cycle == 0 ? letter : '$letter$cycle';
  }

  /// A dashed boundary around every field in [group], with the group's name at its corner.
  Widget _groupOutline(String group, double dispW, double dispH, ThemeData theme) {
    final members =
        _fields.where((f) => f.type.groupable && f.group == group).toList();
    if (members.length < 2) return const SizedBox.shrink();

    var box = members.first.rect;
    for (final f in members.skip(1)) {
      box = box.expandToInclude(f.rect);
    }
    const pad = 0.012;
    final r = Rect.fromLTRB(
      (box.left - pad) * dispW,
      (box.top - pad) * dispH,
      (box.right + pad) * dispW,
      (box.bottom + pad) * dispH,
    );
    final color = _groupColor(group);
    return Positioned(
      left: r.left,
      top: r.top,
      width: r.width,
      height: r.height,
      child: IgnorePointer(
        child: CustomPaint(
          painter: GroupOutlinePainter(color: color),
          child: Align(
            alignment: Alignment.topLeft,
            child: Transform.translate(
              offset: const Offset(2, -14),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                color: color,
                child: Text(
                  '${_groupLetter(group)} · ${members.length}',
                  style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: AppSemanticColors.onFilled(color)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fieldVisual(EditorField f, double dispW, double dispH, ThemeData theme) {
    final r = Rect.fromLTWH(f.rect.left * dispW, f.rect.top * dispH, f.rect.width * dispW, f.rect.height * dispH);
    final isSel = f.id == _selectedId;
    final grouped = f.type.groupable && f.group.isNotEmpty;

    // Grouped fields take their group's colour so membership is visible at a glance; a radio
    // is far too small to carry a readable name, which is why the group used to be invisible
    // unless you opened each field in turn.
    final primary = grouped ? _groupColor(f.group) : theme.colorScheme.primary;

    // Selecting one option lights up the rest of its group, which answers "what else is in
    // here?" without the author hunting for matching colours.
    final selected = _fields.where((x) => x.id == _selectedId).firstOrNull;
    final isSibling = !isSel &&
        grouped &&
        selected != null &&
        selected.type.groupable &&
        selected.group == f.group;

    // Display pixels per PDF point for this page — the scale the painter needs so a 1pt
    // border is one point wide on screen rather than one logical pixel.
    final points = _pagePoints[_currentPage];
    final pxPerPoint = points == null ? 1.0 : dispW / points.width;

    return Positioned(
      left: r.left,
      top: r.top,
      width: r.width,
      height: r.height,
      child: IgnorePointer(
        child: Semantics(
          label: grouped
              ? L10n.of(context).a11yFieldInGroup(
                  f.type.localizedLabel(context), f.name, _groupLetter(f.group))
              : L10n.of(context).a11yField(f.type.localizedLabel(context), f.name),
          selected: isSel,
          // Clip.none so a caption drawn beside or above the field is not cut off at the
          // field's own bounds — on a 12pt checkbox that would clip it away entirely.
          child: Stack(clipBehavior: Clip.none, children: [
            // 1. The field as the PDF will actually draw it. Nothing decorative here — this
            //    layer is what the author is really placing.
            Positioned.fill(
              child: CustomPaint(
                painter: FieldAppearancePainter(
                  type: f.type,
                  checked: f.checked,
                  pxPerPoint: pxPerPoint,
                  appearance: f.appearance,
                  text: f.type == FieldType.pushbutton
                      ? (f.caption.isNotEmpty ? f.caption : f.label)
                      : f.value,
                  fontSize: f.fontSize,
                  alignment: f.alignment,
                ),
              ),
            ),
            // 1b. The caption, drawn where the backend draws it: to the right of a toggle,
            //     vertically centred on it; above anything else. Part of the output, so it
            //     stays visible in Preview mode.
            if (f.label.isNotEmpty) _labelVisual(f, r, pxPerPoint, theme),
            // 2. Editing chrome on top. It exists to make the layout workable — which field is
            //    this, what group is it in — and is hidden by the Preview toggle so the author
            //    can see the unadorned output at any moment.
            if (!_previewMode) ...[
              // On anything roomy, a wash plus a border — the true appearance stays readable
              // through it. On a 12pt toggle the same treatment covered the field completely:
              // a blue rectangle where a black circle should be, which is precisely what the
              // WYSIWYG work exists to avoid. There the marker goes *outside* instead.
              if (f.type.isToggle)
                Positioned(
                  left: -3,
                  top: -3,
                  right: -3,
                  bottom: -3,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: isSel || isSibling
                            ? primary
                            : primary.withValues(alpha: 0.5),
                        width: isSel ? 1.6 : 1,
                      ),
                    ),
                  ),
                )
              else
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color:
                          primary.withValues(alpha: isSel ? 0.12 : (isSibling ? 0.10 : 0.05)),
                      border: Border.all(
                        color: isSel || isSibling ? primary : primary.withValues(alpha: 0.35),
                        width: isSel ? 1.8 : (isSibling ? 1.6 : 0.8),
                      ),
                    ),
                  ),
                ),
              // Type badge, plus the field's own name once the box is big enough to hold it.
              // A form of any size is unreadable from icons alone — every text field looks
              // identical, so finding "account_number" meant opening each one in turn.
              // Suppressed on a toggle, which is far too small to carry a badge without
              // burying the very glyph the author is trying to line up.
              if (!f.type.isToggle)
                Align(
                  alignment: Alignment.topLeft,
                  child: Container(
                    padding: const EdgeInsets.all(1.5),
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: isSel ? 0.9 : 0.5),
                      borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(AppRadius.surface),
                          bottomRight: Radius.circular(AppRadius.surface)),
                    ),
                    child: Icon(f.type.icon, size: 10, color: Colors.white),
                  ),
                ),
              // The group's letter. This is the cue that works where the name label cannot: a
              // radio is far too narrow for text, so without it the grouping is invisible.
              //
              // On a toggle it is placed *outside* the field, to its left. A 12pt checkbox is
              // about the size of the badge itself, so drawing it in the corner covered the very
              // glyph the author is trying to line up on the page.
              if (grouped && f.type.isToggle)
                Positioned(
                  right: r.width + 3,
                  top: (r.height - 13) / 2,
                  child: _groupBadge(f, primary, isSel || isSibling),
                ),
              if (grouped && !f.type.isToggle)
                Align(
                  alignment: Alignment.topRight,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 2.5, vertical: 0.5),
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: isSel || isSibling ? 1 : 0.7),
                      borderRadius: const BorderRadius.only(
                          topRight: Radius.circular(AppRadius.surface),
                          bottomLeft: Radius.circular(AppRadius.surface)),
                    ),
                    child: Text(
                      _groupLetter(f.group),
                      style: const TextStyle(
                          fontSize: 8.5,
                          height: 1.2,
                          color: Colors.white,
                          fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              // Small fields (a 12pt checkbox) have no room for a label, and a radio's useful
              // identity is its group rather than its own name.
              if (r.width > 70 && r.height > 18)
                Padding(
                  padding: EdgeInsets.only(
                      left: f.type.isToggle ? 3 : 16, right: grouped ? 16 : 3, top: 1),
                  child: Text(
                    f.type.groupable && f.group.isNotEmpty ? f.group : f.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 9,
                        height: 1.1,
                        color: primary.withValues(alpha: isSel ? 1 : 0.75),
                        fontWeight: isSel ? FontWeight.w700 : FontWeight.w500),
                  ),
                ),
            ],
          ]),
        ),
      ),
    );
  }

  /// The group's letter on a coloured chip — A, B, C…
  ///
  /// Colour alone is never the only cue: the letter survives a greyscale print and a colour-blind
  /// reader, which is why grouping is shown this way rather than by tint.
  Widget _groupBadge(EditorField f, Color primary, bool bright) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 2.5, vertical: 0.5),
        decoration: BoxDecoration(
          color: primary.withValues(alpha: bright ? 1 : 0.7),
          borderRadius: BorderRadius.circular(AppRadius.surface),
        ),
        child: Text(
          _groupLetter(f.group),
          style: const TextStyle(
              fontSize: 8.5, height: 1.2, color: Colors.white, fontWeight: FontWeight.w700),
        ),
      );

  /// The field's caption, positioned the way the backend positions it.
  ///
  /// The side is the author's choice; the geometry on each side matches the backend exactly.
  Widget _labelVisual(EditorField f, Rect r, double pxPerPoint, ThemeData theme) {
    final sizePt = f.labelSize > 0 ? f.labelSize : _defaultLabelPoints;
    final fontPx = sizePt * pxPerPoint;
    final gap = _labelGapPoints * pxPerPoint;
    final text = Text(
      f.label,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.visible,
      style: TextStyle(
        fontSize: fontPx,
        height: 1.0,
        color: Colors.black,
        fontWeight: FontWeight.w400,
      ),
    );

    final child = ExcludeSemantics(child: text);
    // Positioned outside the field's own bounds — a 12pt square cannot contain a caption — and
    // laid out exactly as the backend lays it out, so the preview does not lie about where the
    // text will end up.
    return switch (f.labelPosition) {
      engine.LabelPosition.right =>
        Positioned(left: r.width + gap, top: (r.height - fontPx) / 2, child: child),
      engine.LabelPosition.left =>
        Positioned(right: r.width + gap, top: (r.height - fontPx) / 2, child: child),
      engine.LabelPosition.above => Positioned(left: 0, top: -(fontPx + gap), child: child),
      engine.LabelPosition.below => Positioned(left: 0, top: r.height + gap, child: child),
    };
  }

  Widget _buildHandles(EditorField f, double dispW, double dispH, ThemeData theme) {
    final scale = _tc.value.getMaxScaleOnAxis();
    final sceneTL = Offset(f.rect.left * dispW, f.rect.top * dispH);
    final screenTL = MatrixUtils.transformPoint(_tc.value, sceneTL);
    final w = f.rect.width * dispW * scale;
    final h = f.rect.height * dispH * scale;
    final primary = theme.colorScheme.primary;

    void move(Offset screenDelta) =>
        _dragBy(f, Offset(screenDelta.dx / scale / dispW, screenDelta.dy / scale / dispH));

    void resize(Offset screenDelta) {
      final dwFrac = (screenDelta.dx / scale) / dispW;
      final dhFrac = (screenDelta.dy / scale) / dispH;
      setState(() {
        // The floor is four points, not a fraction of the page. A flat 0.02 floor meant a
        // minimum of 11.9pt wide and 16.8pt tall on A4, so a 12pt checkbox — the size printed
        // on the forms these get placed on — could not be reached at all.
        final minW = _minFraction().width;
        final minH = _minFraction().height;
        var nw = (f.rect.width + dwFrac).clamp(minW, 1 - f.rect.left);
        var nh = (f.rect.height + dhFrac).clamp(minH, 1 - f.rect.top);
        if (f.type.lockAspect) {
          // Both axes follow whichever the finger moved further, in points rather than in
          // fractions, so the field stays physically square instead of square-in-fractions.
          final points = _pagePoints[_currentPage] ?? const Size(595, 842);
          final sidePt = (dwFrac.abs() * points.width >= dhFrac.abs() * points.height)
              ? nw * points.width
              : nh * points.height;
          nw = (sidePt / points.width).clamp(minW, 1 - f.rect.left);
          nh = (sidePt / points.height).clamp(minH, 1 - f.rect.top);
          // The clamps can pull the axes apart at the page edge; take the smaller side so the
          // field stays square and inside the page.
          final side = math.min(nw * points.width, nh * points.height);
          nw = side / points.width;
          nh = side / points.height;
        }
        f.rect = Rect.fromLTWH(f.rect.left, f.rect.top, nw, nh);
        _dragReadout = _sizeLabel(f);
      });
    }

    Widget circle(IconData icon, Color color, VoidCallback? onTap,
        {void Function(Offset)? onDrag, required String semanticLabel}) {
      return Semantics(
        button: true,
        label: semanticLabel,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onPanStart: onDrag == null ? null : (_) => _pushUndo(),
          onPanUpdate: onDrag == null ? null : (d) => onDrag(d.delta),
          onPanEnd: onDrag == null
              ? null
              : (_) {
                  setState(() => _dragReadout = null);
                  _scheduleDraftSave();
                },
          // The visible dot stays 26px so it does not swamp a small field, but the *touch*
          // target is padded out to the 48dp minimum. At 26px these handles were below the
          // accessibility guideline and genuinely fiddly to hit on a phone.
          child: Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            color: Colors.transparent,
            child: Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2)),
              child: Icon(icon, color: Colors.white, size: 14),
            ),
          ),
        ),
      );
    }

    // Handles are centred on the field's corners. `circle` is a 48dp touch target with a 26px
    // dot in the middle of it, so half of 48 is what centres the dot — not half of 26. Using 13
    // shifted every handle 11px right and down, which is why a radio sat in the top-left corner
    // of the square the four handles made instead of in the middle of it.
    const handleBox = 48.0;
    const handleDot = 26.0;
    const half = handleBox / 2;

    // On a text box the handles can sit on the corners. On a 12pt checkbox four 26px dots would
    // bury the thing being edited and overlap each other, so they are pushed out per axis until
    // they clear the field and leave a gap between neighbours.
    // 22, not 8: a 12pt toggle is about 22 logical pixels wide and a handle dot is 26, so the
    // four handles are each larger than the field they surround. With a small gap they close
    // into a solid cluster and the radio disappears underneath its own controls — which is
    // exactly what it looked like on device.
    const clearance = 22.0;
    final outwardX = math.max(0.0, (handleDot + clearance - w) / 2);
    final outwardY = math.max(0.0, (handleDot + clearance - h) / 2);

    return Stack(clipBehavior: Clip.none, children: [
      // Move body.
      Positioned(
        left: screenTL.dx,
        top: screenTL.dy,
        width: w,
        height: h,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => _startDrag(f),
          onPanUpdate: (d) => move(d.delta),
          onPanEnd: (_) => _endDrag(),
          onTap: () => _showProperties(f),
          child: const SizedBox.expand(),
        ),
      ),
      // Edit (top-left).
      Positioned(
          left: screenTL.dx - half - outwardX,
          top: screenTL.dy - half - outwardY,
          child: circle(Icons.edit, primary, () => _showProperties(f),
              semanticLabel: L10n.of(context).a11yEditField)),
      // Delete (top-right).
      Positioned(
        left: screenTL.dx + w - half + outwardX,
        top: screenTL.dy - half - outwardY,
        child: circle(Icons.close, Colors.red, semanticLabel: L10n.of(context).a11yDeleteField,
            () => _delete(f)),
      ),
      // Add-another-option (bottom-left), for grouped fields only.
      //
      // Adding a second radio previously meant opening the properties sheet and scrolling past
      // Appearance and Rules to find the button — three steps for the single most common thing
      // you do with a radio. On a bank form each option sits beside its own printed label, so
      // the new option appears linked but free and is dragged into place.
      if (f.type.groupable && f.group.isNotEmpty)
        Positioned(
          left: screenTL.dx - half - outwardX,
          top: screenTL.dy + h - half + outwardY,
          child: circle(Icons.add, _groupColor(f.group), () => _addOptionToGroup(f),
              semanticLabel: L10n.of(context).a11yAddOption),
        ),
      // Resize (bottom-right).
      Positioned(
          left: screenTL.dx + w - half + outwardX,
          top: screenTL.dy + h - half + outwardY,
          child: circle(Icons.open_in_full, primary, null,
              onDrag: resize, semanticLabel: L10n.of(context).a11yResizeField)),
      // Live size/position readout. Sits above the field, or below it when the field is near
      // the top of the page, so it never leaves the canvas.
      if (_dragReadout != null)
        Positioned(
          left: screenTL.dx,
          top: screenTL.dy > 40 ? screenTL.dy - 30 : screenTL.dy + h + 8,
          child: ExcludeSemantics(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(AppRadius.surface),
              ),
              child: Text(
                _dragReadout!,
                style: const TextStyle(
                    color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
    ]);
  }

  // ── Properties (modal sheet, rebuilt per open) ───────────────────────────────

  /// Width of the docked properties panel. Wide enough for a labelled text field and the
  /// four-up geometry row without wrapping.
  static const double _propertiesPanelWidth = 360;

  /// Whether the properties are docked beside the canvas rather than opened as a sheet.
  bool _docked = false;

  /// The docked properties panel: the same inspector, with a header instead of a drag handle.
  ///
  /// Docking is not cosmetic. The sheet covered the whole screen, so the field whose X, Y,
  /// width and height you were typing was behind it — and on a tablet the canvas was a 720dp
  /// column with most of the display unused.
  Widget _buildPropertiesPanel(ThemeData theme, EditorField f) {
    return Material(
      color: theme.colorScheme.surface,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: Row(children: [
            Icon(f.type.icon, size: 18, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                f.name.isEmpty ? f.type.localizedLabel(context) : f.name,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close, size: 20),
              tooltip: L10n.of(context).done,
              onPressed: () => setState(() => _selectedId = null),
            ),
          ]),
        ),
        Divider(height: 1, color: theme.dividerColor),
        // Keyed on the field so selecting another one builds fresh controllers rather than
        // showing the previous field's text.
        Expanded(child: _inspectorFor(f, key: ValueKey('panel_${f.id}'), docked: true)),
      ]),
    );
  }

  void _showProperties(EditorField f) {
    // Docked: the panel is already showing this field, so there is nothing to open.
    if (_docked) {
      setState(() => _selectedId = f.id);
      return;
    }
    showModalBottomSheet(
      context: context,
      // Without this the sheet runs under the status bar and the display cutout —
      // on a punch-hole phone the top of a tall sheet sits behind the camera.
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      // Capped. isScrollControlled with an unbounded SingleChildScrollView sizes the sheet to
      // min(content, screen), and the inspector's content is longer than any phone screen, so
      // in practice it was always full height — covering the canvas the user is positioning
      // fields on, with the first label clipped under the drag handle.
      constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.surface))),
      // StatefulBuilder so typing a new size redraws the sheet's own boxes as well as the
      // canvas; without it the numbers would only catch up when the sheet was reopened.
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => _inspectorFor(
          f,
          onRectRedraw: () => setSheetState(() {}),
          onTypeRedraw: () => setSheetState(() {}),
          onClose: () => Navigator.pop(sheetContext),
          closeBeforeAddOption: () => Navigator.pop(sheetContext),
        ),
      ),
    ).whenComplete(() {
      if (mounted) setState(() {}); // refresh badges/state after edits
    });
  }

  /// The inspector, wired to this editor. One place, two hosts.
  Widget _inspectorFor(
    EditorField f, {
    Key? key,
    bool docked = false,
    VoidCallback? onRectRedraw,
    VoidCallback? onTypeRedraw,
    VoidCallback? onClose,
    VoidCallback? closeBeforeAddOption,
  }) {
    return FieldInspector(
      key: key,
      docked: docked,
      field: f,
      rectInPoints: _rectInPoints(f),
      onRectChanged: (points) {
        _pushUndo(coalesceKey: '${f.id}:rect');
        _setRectFromPoints(f, points);
        setState(() {});
        onRectRedraw?.call();
      },
      sizesOfOtherFields: _sizesOfFieldsOtherThan(f),
      onBeforeEdit: (_) => _pushUndo(),
      onBeforeTyping: (property) => _pushUndo(coalesceKey: '${f.id}:$property'),
      allFields: () => _pageFields.values.expand((l) => l),
      // The sheet has to close before the new sibling can be dragged into place; the docked
      // panel stays open and simply follows the selection.
      onAddOption: (source) {
        closeBeforeAddOption?.call();
        _addOptionToGroup(source);
      },
      optionsInGroup: (g) =>
          _pageFields.values.expand((l) => l).where((x) => x.group == g).length,
      groupLetter: _groupLetter,
      pagePoints: _pagePoints[_currentPage],
      groupSiblings: (g) =>
          g.isEmpty ? const <EditorField>[] : _fields.where((x) => x.group == g),
      // A type change alters grouping, colours and the canvas painter, none of which the
      // inspector owns — so the host rebuilds too.
      onTypeChanged: () {
        setState(() {});
        onTypeRedraw?.call();
      },
      onClose: onClose ?? () => setState(() => _selectedId = null),
    );
  }

  /// The placed layout as an engine schema.
  ///
  /// This is the editor's output and the thing worth persisting: page-relative
  /// coordinates, so the same layout survives any zoom or render size, and no
  /// knowledge of the backend's wire format.
  engine.FormSchema _toSchema() {
    final fields = <engine.FormFieldModel>[];
    _pageFields.forEach((page, pageFields) {
      for (final f in pageFields) {
        fields.add(f.toModel(page));
      }
    });
    return engine.FormSchema(
      fields: fields,
      pageSizes: {
        for (final e in _pagePoints.entries)
          e.key: engine.PageSizePoints(e.value.width, e.value.height),
      },
    );
  }

  /// Shows anything structurally wrong with the form before it is built.
  ///
  /// Dangling and self-referencing rules are reported but not blocked — the author may be
  /// mid-edit and know better. A duplicate PDF name is blocked: two fields collapse into one in
  /// the document and one value overwrites the other, which is silent data loss rather than a
  /// judgement call.
  Future<bool> _confirmIssues() async {
    final issues = engine.FormRuntime(_toSchema()).integrityIssues(formFieldTypes);
    if (issues.isEmpty) return true;

    final names = {for (final f in _pageFields.values.expand((l) => l)) f.id: f.name};
    String describe(engine.SchemaIssue i) {
      final field = names[i.fieldId] ?? i.fieldId;
      return switch (i.problem) {
        engine.SchemaProblem.duplicateName => L10n.current.issueDuplicateName(i.target),
        engine.SchemaProblem.invalidName => L10n.current.issueInvalidName(field),
        engine.SchemaProblem.invalidPattern => L10n.current.issueInvalidPattern(field),
        engine.SchemaProblem.selfReference => L10n.current.issueSelfReference(field),
        engine.SchemaProblem.danglingCondition ||
        engine.SchemaProblem.danglingCalculation =>
          L10n.current.issueDangling(field),
      };
    }

    // The same problem on several fields reads as one problem to the author.
    final lines = issues.map(describe).toSet().toList();
    final blocking = issues.any((i) => i.problem.blocksCreate);
    if (!mounted) return false;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L10n.of(ctx).formIssuesTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final line in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('• '),
                  Expanded(child: Text(line)),
                ]),
              ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(L10n.of(ctx).goBackAndFix)),
          if (!blocking)
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(L10n.of(ctx).createAnyway)),
        ],
      ),
    );
    return proceed == true;
  }

  Future<void> _onSave() async {
    try {
      await _measurePages([
        for (final e in _pageFields.entries)
          if (e.value.isNotEmpty) e.key,
      ]);
    } catch (_) {
      NotificationService.showSnackbar(text: L10n.current.formCopyToPagesFailed);
      return;
    }
    if (!await _confirmIssues()) return;
    if (!mounted) return;
    // The mapping to the backend's request lives in the engine, where a golden
    // test pins the exact JSON the running server parses.
    final specs = engine.AcroFormSpecMapper(formFieldTypes).toSpecs(_toSchema());

    final file = await readForUpload(widget.file);
    if (file == null) return;
    if (!mounted) return;
    runTool((cancelToken) => CreateFormEvent(
          createForm: CreateForm(
            outFileName: 'fillable_${widget.file.path.split('/').last.replaceAll('.pdf', '')}',
            fields: specs,
            file: file,
            replaceExisting: _replacesExisting,
          ),
          cancelToken: cancelToken,
        ));
  }

  // ── Bottom palette ───────────────────────────────────────────────────────────

  /// The palette shortcuts that place a whole linked group rather than one field.
  List<_GroupPaletteEntry> get _groupPaletteEntries => const [
        _GroupPaletteEntry(FieldType.radio, Icons.radio_button_checked, _groupLabelRadio),
        _GroupPaletteEntry(FieldType.checkbox, Icons.checklist, _groupLabelCheck),
      ];

  static String _groupLabelRadio(BuildContext c) => L10n.of(c).radioGroup;

  static String _groupLabelCheck(BuildContext c) => L10n.of(c).checkGroup;

  Widget _buildPalette(ThemeData theme) {
    final metrics = _PaletteMetrics.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(top: BorderSide(color: theme.dividerColor)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 8, offset: const Offset(0, -2))],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: metrics.stripHeight,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            children: [
              for (final t in FieldType.values)
                _paletteTile(theme, t.icon, t.localizedLabel(context), () => _addField(t),
                    metrics: metrics),
              for (final g in _groupPaletteEntries)
                _paletteTile(theme, g.icon, g.label(context), () => _promptGroup(g.type),
                    metrics: metrics, secondary: true),
            ],
          ),
        ),
      ),
    );
  }

  /// The palette as a grouped column, for when the editor is docked.
  ///
  /// A horizontal scroller of thirteen items is the wrong shape for a 1280dp window, and it
  /// hides everything past the fifth entry behind a swipe.
  Widget _buildPaletteColumn(ThemeData theme) {
    final metrics = _PaletteMetrics.of(context);
    final headings = [
      L10n.of(context).paletteGroupText,
      L10n.of(context).paletteGroupToggles,
      L10n.of(context).paletteGroupLists,
      L10n.of(context).paletteGroupOther,
    ];
    return Material(
      color: theme.colorScheme.surface,
      child: SizedBox(
        width: metrics.tileWidth + 28,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          children: [
            for (var i = 0; i < typeChangeGroups.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(left: 2, bottom: 6),
                child: Text(headings[i],
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ),
              for (final t in typeChangeGroups[i])
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _paletteTile(
                      theme, t.icon, t.localizedLabel(context), () => _addField(t),
                      metrics: metrics, trailingGap: false),
                ),
              // The group shortcuts belong with the toggles they create.
              if (i == 1)
                for (final g in _groupPaletteEntries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _paletteTile(
                        theme, g.icon, g.label(context), () => _promptGroup(g.type),
                        metrics: metrics, secondary: true, trailingGap: false),
                  ),
            ],
          ],
        ),
      ),
    );
  }

  /// One palette entry. [secondary] marks the two shortcuts that create a whole group.
  Widget _paletteTile(
    ThemeData theme,
    IconData icon,
    String label,
    VoidCallback onTap, {
    required _PaletteMetrics metrics,
    bool secondary = false,
    bool trailingGap = true,
  }) {
    final accent = secondary ? theme.colorScheme.secondary : theme.colorScheme.primary;
    return Padding(
      padding: EdgeInsets.only(right: trailingGap ? 8 : 0),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.surface),
        onTap: onTap,
        child: Container(
          width: metrics.tileWidth,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: secondary ? 0.10 : 0.06),
            borderRadius: BorderRadius.circular(AppRadius.surface),
            border: Border.all(color: accent.withValues(alpha: secondary ? 0.3 : 0.18)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 22, color: accent),
              const SizedBox(height: 4),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: _PaletteMetrics.labelSize,
                    height: _PaletteMetrics.labelLineHeight,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.8)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    // Keep the layout for next time. Fire-and-forget: dispose cannot await, and
    // a failed draft write must never hold up closing the screen.
    _draftSaveTimer?.cancel();
    _saveDraft();
    _tc.dispose();
    _doc?.close();
    super.dispose();
  }
}

/// One undo step: the layout, and whether Create would replace the document's own form.
typedef _Snapshot = ({Map<String, Object?> schema, bool replacesExisting});

/// A palette shortcut that places a linked group of toggles.
class _GroupPaletteEntry {
  final FieldType type;
  final IconData icon;
  final String Function(BuildContext) label;

  const _GroupPaletteEntry(this.type, this.icon, this.label);
}

/// Palette tile sizing, measured against the user's text size.
///
/// The tile was a fixed 66x78 box with an unbounded 10.5px Text inside it, so "रेडियो समूह"
/// wrapped to two lines and overflowed vertically while "Date" clipped horizontally.
///
/// The height is measured with a [TextPainter] rather than computed from the font size.
/// Arithmetic was off by about two pixels — line height, ascent and descent do not add up the
/// way the numbers suggest — which is small enough to look like nothing and still enough to
/// trip a RenderFlex overflow.
class _PaletteMetrics {
  static const double labelSize = 10.5;
  static const double labelLineHeight = 1.25;

  /// Icon, the gap under it, the tile's own vertical padding and its 1pt border top and bottom.
  /// The border was left out, so every two-line label overflowed by 2 pixels.
  static const double _chrome = 22 + 4 + 12 + 2;

  /// Wide enough for the longest single-word labels ("Paragraph", "Dropdown") at the base size;
  /// at 66 they were cut mid-word.
  static const double _baseWidth = 78;

  final double tileWidth;
  final double stripHeight;

  const _PaletteMetrics(this.tileWidth, this.stripHeight);

  factory _PaletteMetrics.of(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final style = DefaultTextStyle.of(context)
        .style
        .copyWith(fontSize: labelSize, height: labelLineHeight);
    // Two lines of the real face at the real scale, which is what a tile has to hold.
    final painter = TextPainter(
      text: TextSpan(text: 'Ag\nAg', style: style),
      textDirection: Directionality.of(context),
      textScaler: scaler,
      maxLines: 2,
    )..layout();
    final scaled = scaler.scale(labelSize);
    return _PaletteMetrics(
      (_baseWidth * scaled / labelSize).clamp(_baseWidth, _baseWidth * 2),
      // Plus the strip's own vertical padding.
      _chrome + painter.height + 16,
    );
  }
}
