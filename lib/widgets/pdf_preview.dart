import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:open_file/open_file.dart';
import 'package:pdf_craft/models/request/get_bookmarks.dart';
import 'package:pdf_craft/routes.dart';
import 'package:pdf_craft/services/apis/pdf_service.dart';
import 'package:pdf_craft/singletons/notification_service.dart';
import 'package:pdf_craft/utils/constants.dart';
import 'package:pdf_craft/singletons/file_store.dart';
import 'package:pdf_craft/utils/pref_flags.dart';
import 'package:pdf_craft/widgets/confirm_dialog.dart';
import 'package:pdf_craft/widgets/input_dialog.dart';
import 'package:pdfx/pdfx.dart';
import 'package:share_plus/share_plus.dart';
import 'package:pdf_craft/theme/app_radius.dart';
import 'package:pdf_craft/widgets/next_tool_sheet.dart';
import 'package:pdf_craft/singletons/full_screen_ad_policy.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/singletons/logger_singleton.dart';

class PdfPreview extends StatefulWidget {
  final String pdfFilePath;
  final String? password;

  /// True when this screen is a tool's result rather than a file the user opened to read.
  /// Only changes emphasis: "Use in another tool" becomes the primary action, because
  /// chaining is the likely next step after a tool finishes.
  final bool fromTool;

  /// True when this is a pane beside a list rather than a pushed screen.
  ///
  /// Suppresses the AppBar's implied back button: nothing was pushed, so it would pop the shell
  /// and leave the tab entirely.
  final bool embedded;

  const PdfPreview({
    super.key,
    required this.pdfFilePath,
    this.password,
    this.fromTool = false,
    this.embedded = false,
  });

  @override
  State<PdfPreview> createState() => _PdfPreviewState();
}

class _PdfPreviewState extends State<PdfPreview> {
  PdfControllerPinch? _controller;
  /// Held so it can be closed. `PdfControllerPinch.dispose()` releases textures and its two
  /// notifiers but does NOT close the document (pdfx 2.9.2), so relying on the controller leaked
  /// one native document per open — and another on every failed password attempt.
  PdfDocument? _doc;
  String? _password;
  bool _loadError = false;
  /// Whether the failure was actually a password. Without this every failure showed "PDF locked"
  /// and offered a password prompt, so a damaged file sent the user hunting for a password that
  /// did not exist.
  bool _needsPassword = false;
  bool _nightMode = false;
  // Mutable so a rename can update the open file in place.
  late String _path = widget.pdfFilePath;

  // Inverts RGB channels while keeping alpha — turns white pages dark for night reading
  static const _invertMatrix = <double>[
    -1,  0,  0,  0, 255,
     0, -1,  0,  0, 255,
     0,  0, -1,  0, 255,
     0,  0,  0,  1,   0,
  ];

  // Identity — no-op filter used so PdfViewPinch stays in the widget tree when night mode is off
  static const _identityMatrix = <double>[
    1, 0, 0, 0, 0,
    0, 1, 0, 0, 0,
    0, 0, 1, 0, 0,
    0, 0, 0, 1, 0,
  ];

  String get _fileName => _path.split('/').last;

  @override
  void initState() {
    super.initState();
    _password = widget.password;
    _loadDocument();
  }

  Future<void> _loadDocument() async {
    // Disposed and dropped in the same synchronous step. Closing the document below is a real
    // platform call, so a frame can be built while it is in flight — and build() reads
    // _controller!.pageListenable, which on a disposed PdfControllerPinch throws "used after
    // being disposed". Only reachable on a password retry, where a document is already open.
    final old = _controller;
    final oldDoc = _doc;
    setState(() {
      _controller = null;
      _doc = null;
      _loadError = false;
    });
    old?.dispose();
    // Closed explicitly — disposing the controller does not do it.
    await oldDoc?.close();
    try {
      final doc = await PdfDocument.openFile(_path, password: _password);
      if (!mounted) {
        await doc.close();
        return;
      }
      _doc = doc;
      setState(() {
        _controller = PdfControllerPinch(
          viewportFraction: 1,
          document: Future.value(doc),
          initialPage: 1,
        );
      });
    } catch (e, st) {
      LoggerSingleton().logger.w('Could not open $_path: $e', stackTrace: st);
      if (!mounted) return;
      final m = e.toString().toLowerCase();
      setState(() {
        _loadError = true;
        _needsPassword = m.contains('password') || m.contains('encrypt');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        title: Text(_fileName, overflow: TextOverflow.ellipsis),
        actions: [
          // Page indicator — tapping it opens a jump-to-page dialog
          if (_controller != null)
            ValueListenableBuilder<int?>(
              valueListenable: _controller!.pageListenable,
              builder: (context, page, _) {
                final total = _controller!.pagesCount;
                if (total == null) return const SizedBox.shrink();
                return TextButton(
                  onPressed: () => _showJumpToPageDialog(total),
                  child: Text(
                    '${page ?? 1} / $total',
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.onSurface),
                  ),
                );
              },
            ),
          // Outline / bookmarks — reads the PDF's embedded outline so bookmarks
          // added via the Bookmarks tool are actually visible and navigable here.
          if (_controller != null)
            IconButton(
              icon: const Icon(Icons.list_alt_outlined),
              tooltip: L10n.of(context).bookmarks,
              onPressed: _showOutline,
            ),
          IconButton(
            icon: Icon(_nightMode ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
            tooltip: _nightMode ? L10n.of(context).dayMode : L10n.of(context).nightMode,
            onPressed: () => setState(() => _nightMode = !_nightMode),
          ),
          IconButton(
            icon: const Icon(Icons.cloud_upload_outlined),
            tooltip: L10n.of(context).uploadToDrive,
            onPressed: _uploadToDrive,
          ),
          // Our in-app viewer is intentionally lightweight; offer a way out to
          // a full external PDF viewer at any time (not just on error).
          PopupMenuButton<String>(
            tooltip: L10n.of(context).actionMore,
            onSelected: (value) {
              switch (value) {
                case 'external':
                  _openExternally();
                case 'rename':
                  _rename();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'rename',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.drive_file_rename_outline),
                  title: Text(L10n.of(context).rename),
                ),
              ),
              PopupMenuItem(
                value: 'external',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.open_in_new),
                  title: Text(L10n.of(context).openInExternalViewer),
                ),
              ),
            ],
          ),
        ],
      ),
      body: _buildBody(theme, primary),
      bottomNavigationBar: _loadError ? null : _buildActionBar(theme),
      // A guaranteed way back to original size — pinch-out can occasionally
      // stall just above the fit scale, so surface a reset control when zoomed.
      floatingActionButton: _controller == null
          ? null
          : ValueListenableBuilder(
              valueListenable: _controller!,
              builder: (context, _, __) {
                final zoomedIn = _controller!.zoomRatio > 1.05;
                if (!zoomedIn) return const SizedBox.shrink();
                return FloatingActionButton.small(
                  heroTag: 'resetZoom',
                  tooltip: L10n.of(context).fitToScreen,
                  onPressed: _resetZoom,
                  child: const Icon(Icons.zoom_out_map),
                );
              },
            ),
    );
  }

  /// The persistent action bar under the page.
  ///
  /// "Use in another tool" used to live only in the overflow menu, and the transient version —
  /// a snackbar action from `ToolResultHandler` — existed on 19 of 54 tool screens and was
  /// covered by the app's own interstitial for most of its four seconds. Every tool that
  /// produces a PDF lands on this screen, so putting the action here is what actually makes
  /// chaining reachable. It leads rather than follows when we arrived from a tool.
  Widget _buildActionBar(ThemeData theme) {
    final l = L10n.of(context);
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          border: Border(top: BorderSide(color: theme.dividerColor)),
        ),
        child: Row(children: [
          Expanded(
            child: widget.fromTool
                ? FilledButton.icon(
                    onPressed: () => NextToolSheet.show(context, File(_path)),
                    icon: const Icon(Icons.auto_awesome_motion_outlined, size: 18),
                    label: Text(l.useInAnotherTool,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  )
                : OutlinedButton.icon(
                    onPressed: () => NextToolSheet.show(context, File(_path)),
                    icon: const Icon(Icons.auto_awesome_motion_outlined, size: 18),
                    label: Text(l.useInAnotherTool,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: l.saveCopyToDownloads,
            onPressed: _saveCopyToDownloads,
            icon: const Icon(Icons.download_outlined),
          ),
          IconButton(
            tooltip: l.actionShare,
            // The share sheet leaves the app; coming back from it is not a resume worth an ad.
            onPressed: () => FullScreenAdPolicy()
                .runExternal(() => Share.shareXFiles([XFile(_path)])),
            icon: const Icon(Icons.share_outlined),
          ),
        ]),
      ),
    );
  }

  /// Animates the viewer back to the current page's fit scale.
  void _resetZoom() {
    final c = _controller;
    if (c == null) return;
    final fit = c.calculatePageFitMatrix(pageNumber: c.page);
    if (fit != null) c.goTo(destination: fit);
  }

  Widget _buildBody(ThemeData theme, Color primary) {
    // Show error state (password prompt or generic error)
    if (_loadError) {
      return _ErrorState(
        filePath: _path,
        needsPassword: _needsPassword,
        onRetryWithPassword: () => _askForPasswordAndRetry(context),
      );
    }

    // Loading — controller not yet assigned
    if (_controller == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final viewer = PdfViewPinch(
      controller: _controller!,
      padding: 16,
      minScale: 1,
      maxScale: 10,
      scrollDirection: Axis.vertical,
      backgroundDecoration: BoxDecoration(
        color: _nightMode ? Colors.black : const Color(0xFFEEEEEE),
      ),
      onDocumentError: (_) => _askForPasswordAndRetry(context),
      builders: PdfViewPinchBuilders<DefaultBuilderOptions>(
        options: DefaultBuilderOptions(
          loaderSwitchDuration: const Duration(milliseconds: 400),
          transitionBuilder: (child, animation) =>
              FadeTransition(opacity: animation, child: child),
        ),
        documentLoaderBuilder: (_) => const Center(child: CircularProgressIndicator()),
        pageLoaderBuilder: (_) => const Center(child: CircularProgressIndicator(strokeWidth: 2)),
        errorBuilder: (_, error) {
          final m = error.toString().toLowerCase();
          return _ErrorState(
            filePath: _path,
            needsPassword: m.contains('password') || m.contains('encrypt'),
            onRetryWithPassword: () => _askForPasswordAndRetry(context),
          );
        },
      ),
    );

    // Double-tap resets zoom to fit (only claims the double-tap gesture, so
    // pinch/pan still reach the viewer). Always wrap in ColorFiltered so
    // PdfViewPinch is never disposed/recreated on the night-mode toggle.
    return GestureDetector(
      onDoubleTap: _resetZoom,
      child: ColorFiltered(
      colorFilter: ColorFilter.matrix(_nightMode ? _invertMatrix : _identityMatrix),
      child: viewer,
      ),
    );
  }

  void _openExternally() {
    final ext = '.${_path.split('.').last}';
    // Viewing in another app and coming back must not trigger an app-open ad.
    FullScreenAdPolicy().runExternal(() => OpenFile.open(_path,
        type: Constants.extrnalOpenSupportedFiles[ext] ?? '*/*'));
  }

  /// Renames the open file on disk and keeps viewing it under the new name.
  Future<void> _rename() async {
    final name = _fileName;
    final dot = name.lastIndexOf('.');
    final base = dot == -1 ? name : name.substring(0, dot);
    final ext = dot == -1 ? '' : name.substring(dot);

    final newBase = await InputDialog.show(
      context,
      title: L10n.of(context).renameFile,
      label: L10n.of(context).newName,
      initial: base,
      confirmLabel: L10n.of(context).rename,
    );
    if (newBase == null || newBase.trim().isEmpty || newBase.trim() == base) return;

    final dir = File(_path).parent.path;
    final newPath = '$dir/${newBase.trim()}$ext';
    if (File(newPath).existsSync()) {
      NotificationService.showSnackbar(text: L10n.current.fileExists, kind: SnackKind.error);
      return;
    }
    try {
      await File(_path).rename(newPath);
      FileStore().changed();
      if (!mounted) return;
      setState(() => _path = newPath);
      NotificationService.showSnackbar(text: L10n.current.renamedSuccessfully, kind: SnackKind.success);
    } catch (_) {
      NotificationService.showSnackbar(text: L10n.current.renameFailed, kind: SnackKind.error);
    }
  }

  /// Copies the open file into the device Downloads folder for easy retrieval.
  Future<void> _saveCopyToDownloads() async {
    try {
      final dir = Directory(Constants.downloadsStoragePath);
      if (!dir.existsSync()) await dir.create(recursive: true);
      // Avoid clobbering an existing download with the same name.
      var dest = '${dir.path}/$_fileName';
      if (File(dest).existsSync()) {
        final name = _fileName;
        final dot = name.lastIndexOf('.');
        final base = dot == -1 ? name : name.substring(0, dot);
        final ext = dot == -1 ? '' : name.substring(dot);
        dest = '${dir.path}/$base-${DateTime.now().millisecondsSinceEpoch}$ext';
      }
      await File(_path).copy(dest);
      FileStore().changed();
      NotificationService.showSnackbar(text: L10n.current.savedToDownloads, kind: SnackKind.success);
    } catch (_) {
      NotificationService.showSnackbar(text: L10n.current.saveToDownloadsFailed, kind: SnackKind.error);
    }
  }

  /// Explains what uploading does before navigating to the Drive screen, with a
  /// "don't ask again" option so power users aren't nagged.
  Future<void> _uploadToDrive() async {
    final skip = await PrefFlags.isSet(PrefFlags.skipDriveUploadInfo);
    if (!mounted) return;
    if (!skip) {
      final result = await ConfirmDialog.show(
        context,
        title: L10n.of(context).uploadToDriveTitle,
        message: L10n.of(context).uploadToDriveBody,
        confirmLabel: L10n.of(context).continueLabel,
        icon: Icons.cloud_upload_outlined,
        showDontAskAgain: true,
      );
      if (!result.confirmed) return;
      if (result.dontAskAgain) {
        await PrefFlags.set(PrefFlags.skipDriveUploadInfo, true);
      }
    }
    if (!mounted) return;
    GoRouter.of(context).pushNamed(
      AppRoutes.driveRoute.name,
      extra: {'file': File(_path)},
    );
  }

  Future<void> _askForPasswordAndRetry(BuildContext context) async {
    final newPassword = await InputDialog.show(
      context,
      title: L10n.of(context).passwordRequired,
      label: L10n.of(context).enterPdfPassword,
      obscure: true,
      confirmLabel: L10n.of(context).actionOpen,
    );
    if (newPassword != null) {
      _password = newPassword.isEmpty ? null : newPassword;
      await _loadDocument();
    }
  }

  /// Opens a bottom sheet listing the PDF's embedded outline (bookmarks).
  /// Tapping an entry jumps the viewer to that page.
  Future<void> _showOutline() async {
    await showModalBottomSheet(
      showDragHandle: true,
      context: context,
      // Without this the sheet runs under the status bar and the display cutout —
      // on a punch-hole phone the top of a tall sheet sits behind the camera.
      useSafeArea: true,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.surface))),
      builder: (_) => _OutlineSheet(
        filePath: _path,
        onJump: (pageIndex) {
          Navigator.pop(context);
          _controller?.jumpToPage(pageIndex + 1); // controller is 1-indexed
        },
      ),
    );
  }

  Future<void> _showJumpToPageDialog(int totalPages) async {
    final input = await InputDialog.show(
      context,
      title: L10n.of(context).goToPage,
      hint: '1 – $totalPages',
      keyboardType: TextInputType.number,
      confirmLabel: L10n.of(context).actionGo,
    );
    if (input == null) return;
    final page = int.tryParse(input);
    if (page == null || page < 1 || page > totalPages) return;
    _controller?.jumpToPage(page);
  }

  @override
  void dispose() {
    _controller?.dispose();
    // The controller does not close it, so this is the only thing that does.
    unawaited(_doc?.close());
    super.dispose();
  }
}

/// Fetches and renders the PDF's embedded outline (bookmarks) in a bottom sheet.
/// Bookmarks live inside the PDF, so they're read server-side via get-bookmarks.
class _OutlineSheet extends StatefulWidget {
  final String filePath;
  final void Function(int pageIndex) onJump;

  const _OutlineSheet({required this.filePath, required this.onJump});

  @override
  State<_OutlineSheet> createState() => _OutlineSheetState();
}

class _OutlineSheetState extends State<_OutlineSheet> {
  late final Future<List<_OutlineItem>> _future = _load();

  Future<List<_OutlineItem>> _load() async {
    final file = await MultipartFile.fromFile(widget.filePath);
    final res = await PdfService().getBookmarks(req: GetBookmarks(file: file));
    final data = res.data;
    final out = <_OutlineItem>[];
    if (data is List) _flatten(data, 0, out);
    return out;
  }

  void _flatten(List<dynamic> raw, int depth, List<_OutlineItem> into) {
    for (final item in raw) {
      if (item is! Map) continue;
      into.add(_OutlineItem(
        title: (item['title'] as String?)?.trim().isNotEmpty == true ? item['title'] as String : L10n.of(context).untitled,
        pageIndex: (item['pageIndex'] as num?)?.toInt() ?? 0,
        depth: depth,
      ));
      final children = item['children'];
      if (children is List && children.isNotEmpty) _flatten(children, depth + 1, into);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.5,
      maxChildSize: 0.85,
      builder: (context, scrollController) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(children: [
                Icon(Icons.bookmark_outline, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(L10n.of(context).bookmarks, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              ]),
            ),
            const Divider(height: 1),
            Expanded(
              child: FutureBuilder<List<_OutlineItem>>(
                future: _future,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final items = snap.data ?? const [];
                  if (snap.hasError || items.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          snap.hasError ? L10n.of(context).outlineLoadFailed : L10n.of(context).noBookmarks,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(color: theme.colorScheme.onSurface.withValues(alpha: 0.6)),
                        ),
                      ),
                    );
                  }
                  return ListView.builder(
                    controller: scrollController,
                    itemCount: items.length,
                    itemBuilder: (context, i) {
                      final item = items[i];
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.only(left: 16 + item.depth * 18.0, right: 16),
                        leading: Icon(Icons.bookmark_outline, size: 18, color: theme.colorScheme.primary),
                        title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: Text(L10n.of(context).pageShort(item.pageIndex + 1),
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: theme.colorScheme.onSurface.withValues(alpha: 0.5))),
                        onTap: () => widget.onJump(item.pageIndex),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _OutlineItem {
  final String title;
  final int pageIndex;
  final int depth;
  _OutlineItem({required this.title, required this.pageIndex, required this.depth});
}

class _ErrorState extends StatelessWidget {
  final String filePath;
  final VoidCallback onRetryWithPassword;

  /// True only when the document really is encrypted. Everything else — a damaged file, a
  /// truncated download, something that is not a PDF at all — gets its own wording and no
  /// password button, because typing a password could never have helped.
  final bool needsPassword;

  const _ErrorState({
    required this.filePath,
    required this.needsPassword,
    required this.onRetryWithPassword,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final ext = '.${filePath.split('.').last}';

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Lightweight vector icon instead of a heavy Lottie animation.
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                color: primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                  needsPassword ? Icons.lock_outline : Icons.broken_image_outlined,
                  size: 44,
                  color: primary),
            ),
            const SizedBox(height: 20),
            Text(
              needsPassword
                  ? L10n.of(context).pdfLocked
                  : L10n.of(context).errPdfUnreadable,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            if (needsPassword) ...[
              const SizedBox(height: 8),
              Text(
                L10n.of(context).pdfLockedBody,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.6)),
              ),
            ],
            const SizedBox(height: 24),
            // Full-width stacked buttons — robust on narrow screens.
            if (needsPassword) ...[
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: const Icon(Icons.lock_open_outlined, size: 18),
                  label: Text(L10n.of(context).enterPassword),
                  onPressed: onRetryWithPassword,
                ),
              ),
              const SizedBox(height: 10),
            ],
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.open_in_new, size: 18),
                label: Text(L10n.of(context).openInAnotherApp),
                onPressed: () => OpenFile.open(
                  filePath,
                  type: Constants.extrnalOpenSupportedFiles[ext] ?? '*/*',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
