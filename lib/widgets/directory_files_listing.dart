import 'dart:io';
import 'package:pdf_craft/utils/output_filename.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/routes.dart';
import 'package:pdf_craft/singletons/notification_service.dart';
import 'package:pdf_craft/state/files-state/files_bloc.dart';
import 'package:pdf_craft/state/selection/selection_service.dart';
import 'package:pdf_craft/utils/constants.dart';
import 'package:pdf_craft/singletons/file_store.dart';
import 'package:pdf_craft/utils/debouncer.dart';
import 'package:pdf_craft/utils/file_sort_filter.dart';
import 'package:pdf_craft/utils/http_states.dart';
import 'package:pdf_craft/utils/utility.dart';
import 'package:pdf_craft/widgets/file_tile.dart';
import 'package:pdf_craft/widgets/filter_pill.dart';
import 'package:pdf_craft/widgets/selection_bar.dart';
import 'package:pdf_craft/widgets/sort_controls.dart';
import 'package:open_file/open_file.dart';
import 'package:pdf_craft/theme/app_radius.dart';

class DirectoryFilesListing extends StatefulWidget {
  final String directoryPath;
  final bool? multiSelect;
  final List<String> limitSelectionToExtensions;
  final int? minSelection;
  final Function(List<File>)? onDoneSelection;
  final Function(File)? onDelete;
  final List<String>? excludeShowingDirsPath;

  /// Called instead of navigating when a PDF is tapped.
  ///
  /// Lets a two-pane host show the file beside the list rather than over it. Null everywhere
  /// else, which keeps the push behaviour byte-for-byte unchanged.
  final void Function(File)? onOpenPdf;

  DirectoryFilesListing(
      {super.key,
      required this.directoryPath,
      this.multiSelect,
      this.onOpenPdf,
      this.limitSelectionToExtensions = const [],
      this.onDoneSelection,
      this.minSelection,
      this.onDelete,
      this.excludeShowingDirsPath}) {
    if (multiSelect == null &&
        (onDoneSelection != null || minSelection != null)) {
      throw Exception(
          "multiSelect is disabled but onDownSelection/minSelection is not null");
    }
    if (multiSelect != null && onDoneSelection == null) {
      throw Exception("OnDoneSelection is required");
    }
  }

  @override
  State<DirectoryFilesListing> createState() => _DirectoryFilesListingState();
}

class _DirectoryFilesListingState extends State<DirectoryFilesListing> {
  late final FilesBloc bloc;
  final List<File> selectedFiles = [];
  List<String> pathToDirectory = [];
  List<File> deletedFiles = [];
  FileSortMode _sortMode = FileSortMode.name;

  // Filtering / sorting controls (item 1).
  bool _ascending = true; // sort direction toggle
  String _nameFilter = ''; // case-insensitive substring filter on file name
  String? _extFilter; // selected file-type extension filter (e.g. '.pdf')
  final _filterDebouncer = Debouncer(milliseconds: 250);
  final _searchController = TextEditingController();

  /// Browse mode = plain file browsing (no tool picker). Only in this mode do
  /// we enable the global cross-folder selection + tool intellisense bar; the
  /// picker flow keeps its own local [selectedFiles] + "Complete Selection".
  bool get _browseMode => widget.multiSelect == null;

  @override
  void initState() {
    bloc = BlocProvider.of<FilesBloc>(context);
    pathToDirectory = [widget.directoryPath];
    _loadDirectoryFiles(pathToDirectory.last);
    if (_browseMode) SelectionService().addListener(_onSelectionChanged);
    super.initState();
  }

  void _onSelectionChanged() {
    if (mounted) setState(() {});
  }

  /// Applies the active name/extension filters and sort via the shared utility.
  List<FileSystemEntity> _visibleFiles(List<FileSystemEntity> files) =>
      applySortFilter(files,
          nameQuery: _nameFilter,
          ext: _extFilter,
          mode: _sortMode,
          ascending: _ascending);

  /// Shown when the filters hide everything in this folder.
  ///
  /// The bare "No matching files" was actively misleading: the name filter only ever sees the
  /// folder it is in, so typing a filename from the root reported that the file did not exist
  /// when it was sitting one folder down. This says what was searched, and — while browsing —
  /// hands the query to the search screen, which does look everywhere.
  Widget _buildNoMatches(ThemeData theme) {
    final l = L10n.of(context);
    final faded = theme.colorScheme.onSurface.withValues(alpha: 0.5);
    final filtering = _nameFilter.trim().isNotEmpty;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_off, size: 48, color: faded),
            const SizedBox(height: 12),
            Text(l.noMatchingFiles,
                textAlign: TextAlign.center,
                style: TextStyle(color: faded, fontWeight: FontWeight.w600)),
            if (filtering) ...[
              const SizedBox(height: 6),
              Text(l.filterFolderOnlyNote,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: faded)),
              // Only while browsing. In a tool's picker this would walk the user out of the flow
              // they are part-way through, and they would come back with nothing picked.
              if (_browseMode) ...[
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.search, size: 18),
                  label: Text(l.searchAllFiles),
                  onPressed: () => GoRouter.of(context).pushNamed(
                    AppRoutes.searchRoute.name,
                    queryParameters: {'q': _nameFilter.trim()},
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final router = GoRouter.of(context);
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        // Back first cancels an active cross-folder selection.
        if (_browseMode && SelectionService().isActive) {
          SelectionService().clear();
          return;
        }
        if (pathToDirectory.length <= 1) {
          router.pop();
        } else {
          setState(() {
            pathToDirectory.removeLast();
            _loadDirectoryFiles(pathToDirectory.last);
          });
        }
      },
      child: BlocConsumer<FilesBloc, FilesState>(
        listener: (context, state) {
          final error = state.getError(forr: HttpStates.loadDirectoryFiles);
          if (error != null) {
            NotificationService.showSnackbar(
                text: error, kind: SnackKind.error);
            setState(() => pathToDirectory.removeLast());
            if (pathToDirectory.isEmpty) router.pop();
          }
        },
        buildWhen: (previous, current) => previous != current,
        // Only on the change into an error. The error stays in the shared bloc, so firing on
        // any change re-showed it and popped another folder on every later delete or search.
        listenWhen: (previous, current) {
          final error = current.getError(forr: HttpStates.loadDirectoryFiles);
          return error != null && error != previous.getError(forr: HttpStates.loadDirectoryFiles);
        },
        builder: (context, state) {
          // Compute filtered+sorted list once per build — avoids re-sorting for every item in ListView
          final sortedFiles = _visibleFiles(state.files);

          return Stack(children: [
            if (!state.isLoading(forr: HttpStates.loadDirectoryFiles))
              (state.files.isEmpty
                  ? Center(child: Text(L10n.of(context).noFilesFound))
                  : Flex(
                      direction: Axis.vertical,
                      children: [
                        _buildBreadcrumbAndSort(theme, primary, state.files),
                        Flexible(
                          fit: FlexFit.tight,
                          child: sortedFiles.isEmpty
                              ? _buildNoMatches(theme)
                              : ListView.builder(
                            itemCount: sortedFiles.length,
                            itemBuilder: (context, index) {
                              final file = sortedFiles[index];

                              if ((file is Directory) &&
                                  widget.excludeShowingDirsPath
                                          ?.contains(file.path) ==
                                      true) {
                                return const SizedBox.shrink();
                              }

                              if (deletedFiles.contains(file)) {
                                // Hide while deletion/move is in progress; bloc will refresh list on success
                                if (state.isLoading(forr: HttpStates.deleteFile) ||
                                    state.isLoading(forr: HttpStates.moveFileTo)) {
                                  return const SizedBox.shrink();
                                }
                                deletedFiles.remove(file);
                              }
                              return FileTile(
                                // Keyed by path so the element follows the file, not the row index.
                                key: ValueKey(file.path),
                                file: file,
                                selected: _isFileSelected(file),
                                onPress: () => _onItemClick(file: file),
                                onLongPress: () => _showContextMenu(file),
                                onDelete: widget.onDelete != null &&
                                        file is File
                                    ? () {
                                        widget.onDelete!(file);
                                        deletedFiles.add(file);
                                      }
                                    : null,
                                enabled: file is Directory ||
                                    widget.limitSelectionToExtensions
                                        .isEmpty ||
                                    widget.limitSelectionToExtensions.contains(
                                        Utility.fileExtension(file as File)),
                              );
                            },
                          ),
                        ),
                        AnimatedOpacity(
                          opacity: selectedFiles.isNotEmpty ? 1 : 0,
                          duration: const Duration(milliseconds: 300),
                          child: selectedFiles.isNotEmpty
                              ? Container(
                                  padding: const EdgeInsets.all(16),
                                  width: double.infinity,
                                  color: theme.scaffoldBackgroundColor,
                                  child: FilledButton(
                                    onPressed: widget.onDoneSelection == null ||
                                            (widget.minSelection != null &&
                                                selectedFiles.length <
                                                    widget.minSelection!)
                                        ? null
                                        : () => widget
                                            .onDoneSelection!(selectedFiles),
                                    child:
                                        Text(L10n.of(context).completeSelection),
                                  ),
                                )
                              : null,
                        ),
                        // Cross-folder selection bar (browse mode only).
                        if (_browseMode && SelectionService().isActive)
                          const SelectionBar(),
                      ],
                    )),
            if (state.isLoading(forr: HttpStates.loadDirectoryFiles))
              Container(
                decoration: BoxDecoration(
                    color: theme.scaffoldBackgroundColor.withValues(alpha: 0.8)),
                child: Align(
                  alignment: Alignment.center,
                  child: SpinKitRipple(size: 72, color: primary),
                ),
              ),
          ]);
        },
      ),
    );
  }

  Widget _buildBreadcrumbAndSort(
      ThemeData theme, Color primary, List<FileSystemEntity> allFiles) {
    final availableExts = availableExtensions(allFiles).toList()..sort();
    return Container(
      color: theme.scaffoldBackgroundColor,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (int i = 0; i < pathToDirectory.length; i++) ...[
                  if (i > 0)
                    Icon(Icons.chevron_right,
                        size: 14,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.4)),
                  GestureDetector(
                    onTap: i < pathToDirectory.length - 1
                        ? () {
                            setState(() {
                              pathToDirectory =
                                  pathToDirectory.sublist(0, i + 1);
                              _loadDirectoryFiles(pathToDirectory.last);
                            });
                          }
                        : null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: i == pathToDirectory.length - 1
                            ? primary.withValues(alpha: 0.12)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(AppRadius.surface),
                      ),
                      child: Text(
                        // The storage root's last segment is "0" (/storage/emulated/0), which
                        // meant nothing to users — name it instead.
                        pathToDirectory[i] == Constants.rootStoragePath ||
                                pathToDirectory[i].split('/').last.isEmpty
                            ? L10n.of(context).storageInternal
                            : pathToDirectory[i].split('/').last,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: i == pathToDirectory.length - 1
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: i == pathToDirectory.length - 1
                              ? primary
                              : theme.colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                  ),
                ]
              ],
            ),
          ),
          const SizedBox(height: 8),
          // Name filter (debounced so typing doesn't rebuild on every keystroke).
          SizedBox(
            height: 40,
            child: TextField(
              controller: _searchController,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: L10n.of(context).filterByName,
                prefixIcon: const Icon(Icons.search, size: 18),
                // Trimmed, like the filter itself: a field holding only spaces filters nothing,
                // so offering a Clear button for it points at a state the user cannot see.
                suffixIcon: _nameFilter.trim().isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close, size: 16),
                        tooltip: L10n.of(context).clear,
                        onPressed: () {
                          _searchController.clear();
                          _filterDebouncer.cancel();
                          setState(() => _nameFilter = '');
                        },
                      ),
                contentPadding: const EdgeInsets.symmetric(vertical: 0),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.surface)),
              ),
              onChanged: (v) => _filterDebouncer.run(() {
                if (mounted) setState(() => _nameFilter = v);
              }),
            ),
          ),
          const SizedBox(height: 6),
          // Sort field + direction (shared control) + type filter.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                SortControls(
                  mode: _sortMode,
                  ascending: _ascending,
                  onModeChanged: (m) => setState(() => _sortMode = m),
                  onToggleDirection: () =>
                      setState(() => _ascending = !_ascending),
                ),
                if (availableExts.isNotEmpty) ...[
                  Container(
                    width: 1,
                    height: 20,
                    margin: const EdgeInsets.symmetric(horizontal: 8),
                    color: theme.dividerColor,
                  ),
                  FilterPill(
                      label: L10n.of(context).filterAll,
                      selected: _extFilter == null,
                      onTap: () => setState(() => _extFilter = null)),
                  for (final ext in availableExts) ...[
                    const SizedBox(width: 6),
                    FilterPill(
                        label: ext,
                        selected: _extFilter == ext,
                        onTap: () => setState(() => _extFilter = ext)),
                  ],
                ],
              ],
            ),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  bool _isFileSelected(FileSystemEntity file) {
    if (file is Directory) return false;
    if (_browseMode) return SelectionService().contains(file.path);
    return selectedFiles.any((selectedFile) => selectedFile.path == file.path);
  }

  /// Path the listing last asked the bloc for, so a *move* to another folder can be told
  /// apart from a refresh of the current one.
  String? _lastLoadedPath;

  _loadDirectoryFiles(String path) {
    if (bloc.state.isLoading(forr: HttpStates.loadDirectoryFiles)) return;
    final target = pathToDirectory.last;

    // Drop the name filter whenever the listing moves to a different folder. The filter
    // describes what you were looking for *there*; carried across it silently hides
    // everything, so opening a folder full of files showed "No matching files" and the
    // folder looked empty. Done here rather than at each navigation site because every
    // one of them funnels through this method — missing a single call site reintroduces
    // the bug. A refresh of the same folder (after a rename or delete) keeps the filter.
    // The file-type chip is deliberately kept: that reads as a browsing preference.
    if (_lastLoadedPath != null && _lastLoadedPath != target) {
      _filterDebouncer.cancel();
      _searchController.clear();
      _nameFilter = '';
    }
    _lastLoadedPath = target;

    bloc.add(LoadDirectoryFilesEvent(path: target));
  }

  // Shows a bottom sheet with rename (and future actions) for long-pressed items
  void _showContextMenu(FileSystemEntity file) {
    final isDir = file is Directory;
    showModalBottomSheet(
      showDragHandle: true,
      context: context,
      // Without this the sheet runs under the status bar and the display cutout —
      // on a punch-hole phone the top of a tall sheet sits behind the camera.
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.surface))),
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                file.path.split('/').last,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Divider(height: 1),
            if (!isDir && _browseMode)
              ListTile(
                leading: const Icon(Icons.check_circle_outline),
                title: Text(
                    _isFileSelected(file)
                        ? L10n.of(context).fileDeselect
                        : L10n.of(context).fileSelectForTools),
                onTap: () {
                  Navigator.pop(context);
                  SelectionService().toggle(file as File);
                },
              ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(isDir ? L10n.of(context).renameFolder : L10n.of(context).renameFile),
              onTap: () {
                Navigator.pop(context);
                _renameFile(file);
              },
            ),
            if (!isDir) ...[
              ListTile(
                leading: const Icon(Icons.copy_outlined),
                title: Text(L10n.of(context).copyTo),
                onTap: () {
                  Navigator.pop(context);
                  _copyOrMove(file as File, move: false);
                },
              ),
              ListTile(
                leading: const Icon(Icons.drive_file_move_outlined),
                title: Text(L10n.of(context).moveTo),
                onTap: () {
                  Navigator.pop(context);
                  _copyOrMove(file as File, move: true);
                },
              ),
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(L10n.of(context).fileInfo),
                onTap: () {
                  Navigator.pop(context);
                  _showFileInfo(file as File);
                },
              ),
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _showFileInfo(File file) {
    final stat = file.statSync();
    final name = file.path.split('/').last;
    final size = Utility.bytesToSize(file.lengthSync());
    // Dates in the app's language (month names were hard-coded in English).
    final dateFormat =
        DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag()).add_Hm();
    String fmt(DateTime d) => dateFormat.format(d);
    final l = L10n.of(context);

    showModalBottomSheet(
      showDragHandle: true,
      context: context,
      // Without this the sheet runs under the status bar and the display cutout —
      // on a punch-hole phone the top of a tall sheet sits behind the camera.
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.surface))),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // No hand-drawn grabber here: `showDragHandle` already draws one, and the two
              // stacked read as a rendering fault.
              _infoRow(Icons.insert_drive_file_outlined, l.sortName, name, copyable: true),
              const SizedBox(height: 12),
              _infoRow(Icons.folder_outlined, l.infoPath, file.path, copyable: true),
              const SizedBox(height: 12),
              _infoRow(Icons.data_usage_outlined, l.sortSize, size),
              const SizedBox(height: 12),
              // No "Created" row: Dart exposes no creation time, and the change time it showed
              // instead moves whenever the file is renamed or moved.
              _infoRow(Icons.schedule_outlined, l.infoModified, fmt(stat.modified)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoRow(IconData icon, String label, String value,
      {bool copyable = false}) {
    // Every label in this sheet was Colors.grey at 11px: 2.68:1 on the white card.
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: muted),
        const SizedBox(width: 10),
        // Expanded so long values (e.g. paths) wrap instead of overflowing.
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(fontSize: 11, color: muted)),
              const SizedBox(height: 2),
              Text(value, style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
        if (copyable)
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.copy, size: 16),
            tooltip: L10n.of(context).copy,
            onPressed: () {
              Clipboard.setData(ClipboardData(text: value));
              NotificationService.showSnackbar(
                  text: L10n.current.copiedToClipboard, kind: SnackKind.success);
            },
          ),
      ],
    );
  }

  // Opens a folder picker and then copies or moves [file] to the chosen directory.
  Future<void> _copyOrMove(File file, {required bool move}) async {
    final destDir = await showDialog<String>(
      context: context,
      builder: (_) => const _FolderPickerDialog(startPath: Constants.rootStoragePath),
    );
    if (destDir == null || !mounted) return;

    final fileName = file.path.split('/').last;
    if (move && destDir == file.parent.path) return;
    // Never over an existing file: a same-named file in the destination was silently replaced.
    final destPath = uniquePath(destDir, fileName);

    try {
      if (move) {
        await file.rename(destPath);
        NotificationService.showSnackbar(text: L10n.current.movedTo(destDir), kind: SnackKind.success);
      } else {
        await file.copy(destPath);
        NotificationService.showSnackbar(text: L10n.current.copiedTo(destDir), kind: SnackKind.success);
      }
      FileStore().changed();
      _loadDirectoryFiles(pathToDirectory.last);
    } catch (e) {
      NotificationService.showSnackbar(text: L10n.current.operationFailed, kind: SnackKind.error);
    }
  }

  // Shows rename dialog and renames the file/directory on the filesystem
  void _renameFile(FileSystemEntity entity) async {
    final currentName = entity.path.split('/').last;
    // Strip extension so user edits just the base name for files
    final isFile = entity is File;
    final ext = isFile ? '.${currentName.split('.').last}' : '';
    final baseName = isFile && currentName.contains('.') ? currentName.substring(0, currentName.lastIndexOf('.')) : currentName;

    final newName = await showDialog<String>(
      context: context,
      builder: (_) =>
          _RenameDialog(initialName: baseName, ext: ext, isFile: isFile),
    );

    if (newName == null || newName.isEmpty || newName == baseName) return;
    if (sanitizeOutputName(newName) != newName.trim()) {
      NotificationService.showSnackbar(text: L10n.current.renameInvalidName, kind: SnackKind.error);
      return;
    }

    try {
      final dir = entity.parent.path;
      final newPath = '$dir/${newName.trim()}$ext';
      // rename() replaces an existing file of that name without a word. Shared storage ignores
      // case, so "report.pdf" → "Report.pdf" finds the file itself; that is not a clash.
      final sameFile = newPath.toLowerCase() == entity.path.toLowerCase();
      if (!sameFile && await FileSystemEntity.type(newPath) != FileSystemEntityType.notFound) {
        NotificationService.showSnackbar(text: L10n.current.fileExists, kind: SnackKind.error);
        return;
      }
      await entity.rename(newPath);
      FileStore().changed();
      // Refresh listing
      _loadDirectoryFiles(pathToDirectory.last);
      NotificationService.showSnackbar(text: L10n.current.renamedSuccessfully, kind: SnackKind.success);
    } catch (e) {
      NotificationService.showSnackbar(text: L10n.current.renameFailed, kind: SnackKind.error);
    }
  }

  @override
  void dispose() {
    if (_browseMode) {
      SelectionService().removeListener(_onSelectionChanged);
      // Deliberately NOT cleared here. The selection is cross-folder by design, and clearing it
      // on dispose destroyed it the moment the user stepped into Search and back — Search is a
      // root-level route, so the browser below it is disposed. Back still cancels a selection
      // (see the PopScope above), and launching a tool consumes it.
    }
    _filterDebouncer.dispose();
    _searchController.dispose();
    super.dispose();
  }

  _onItemClick({required FileSystemEntity file}) async {
    try {
      if (file is Directory) {
        _loadDirectoryFiles((pathToDirectory..add(file.path)).last);
        return;
      }

      if (widget.multiSelect == null) {
        // Browse mode: while a cross-folder selection is active, a tap toggles
        // selection instead of opening the file.
        if (SelectionService().isActive) {
          SelectionService().toggle(file as File);
          return;
        }
        if (Utility.isPdf(file.path)) {
          final openInPane = widget.onOpenPdf;
          if (openInPane != null) {
            openInPane(file as File);
          } else {
            GoRouter.of(context).pushNamed(AppRoutes.pdfFilePreviewRoute.name,
                pathParameters: {'pdfFilePath': file.path});
          }
        } else {
          OpenFile.open(file.path,
              type: Constants.extrnalOpenSupportedFiles[
                      Utility.fileExtension(file as File)] ??
                  '*/*');
        }
      } else {
        if (_isFileSelected(file)) {
          setState(() => selectedFiles
              .removeWhere((selectedFile) => selectedFile.path == file.path));
          return;
        }
        if (widget.multiSelect == false) {
          selectedFiles.clear();
        }
        setState(() => selectedFiles.add(file as File));
      }
    } catch (e) {
      NotificationService.showSnackbar(
          text: L10n.current.errSomethingWrong,
          kind: SnackKind.error,
          showCloseIcon: true);
    }
  }
}

/// Rename dialog. A StatefulWidget so it owns its TextEditingController and
/// disposes it in State.dispose (after the route is fully removed), avoiding the
/// "_dependents.isEmpty is not true" assertion that occurs when a controller is
/// disposed while its TextField is still animating out.
class _RenameDialog extends StatefulWidget {
  final String initialName;
  final String ext;
  final bool isFile;

  const _RenameDialog(
      {required this.initialName, required this.ext, required this.isFile});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialName);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _controller.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.isFile ? L10n.of(context).renameFile : L10n.of(context).renameFolder),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLines: 1,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          labelText: L10n.of(context).newName,
          suffixText: widget.ext,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(L10n.of(context).cancel)),
        FilledButton(onPressed: _submit, child: Text(L10n.of(context).rename)),
      ],
    );
  }
}

// Folder picker dialog — lets the user browse directories and select a destination.
class _FolderPickerDialog extends StatefulWidget {
  final String startPath;
  const _FolderPickerDialog({required this.startPath});

  @override
  State<_FolderPickerDialog> createState() => _FolderPickerDialogState();
}

class _FolderPickerDialogState extends State<_FolderPickerDialog> {
  late String _currentPath;
  List<Directory> _dirs = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _currentPath = widget.startPath;
    _loadDirs(_currentPath);
  }

  Future<void> _loadDirs(String path) async {
    setState(() => _loading = true);
    try {
      final dir = Directory(path);
      final entries = await dir.list(followLinks: false).where((e) => e is Directory).cast<Directory>().toList();
      entries.sort((a, b) => a.path.split('/').last.compareTo(b.path.split('/').last));
      if (mounted) setState(() { _dirs = entries; _loading = false; });
    } catch (_) {
      if (mounted) setState(() { _dirs = []; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final folderName = _currentPath == widget.startPath || _currentPath.split('/').last.isEmpty
        ? L10n.of(context).storageInternal
        : _currentPath.split('/').last;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 48),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 0),
            child: Row(
              children: [
                if (_currentPath != widget.startPath)
                  IconButton(
                    icon: const Icon(Icons.arrow_back),
                    tooltip: L10n.of(context).goBack,
                    onPressed: () {
                      final parent = Directory(_currentPath).parent.path;
                      setState(() => _currentPath = parent);
                      _loadDirs(parent);
                    },
                  ),
                Expanded(
                  child: Text(
                    folderName,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: L10n.of(context).close,
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          // Directory list
          SizedBox(
            height: 300,
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _dirs.isEmpty
                    ? Center(
                        child: Text(L10n.of(context).noSubfolders,
                            style: TextStyle(color: theme.colorScheme.onSurface.withValues(alpha: 0.5))),
                      )
                    : ListView.builder(
                        itemCount: _dirs.length,
                        itemBuilder: (ctx, i) {
                          final name = _dirs[i].path.split('/').last;
                          return ListTile(
                            leading: Icon(Icons.folder_outlined, color: primary),
                            title: Text(name, overflow: TextOverflow.ellipsis),
                            trailing: const Icon(Icons.chevron_right, size: 18),
                            onTap: () {
                              setState(() => _currentPath = _dirs[i].path);
                              _loadDirs(_dirs[i].path);
                            },
                          );
                        },
                      ),
          ),
          const Divider(height: 1),
          // Action row
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _currentPath.replaceFirst(widget.startPath, '…'),
                    style: const TextStyle(fontSize: 12),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => Navigator.pop(context, _currentPath),
                  child: Text(L10n.of(context).select),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
