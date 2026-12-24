import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf_craft/models/file_selection_config.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/utils/upload_limits.dart';
import 'package:pdf_craft/widgets/banner_add.dart';
import 'package:pdf_craft/widgets/directory_files_listing.dart';

class FilesManagement extends StatefulWidget {
  final FileSelectionConfig config;

  const FilesManagement({super.key, required this.config});

  @override
  State<FilesManagement> createState() => _FilesManagementState();
}

class _FilesManagementState extends State<FilesManagement> {

  @override
  void initState() {
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    final router=GoRouter.of(context);

    return Scaffold(
      appBar: AppBar(
        // Says what the screen is for: it's a picker for a tool, not a file manager.
        title: Text(L10n.of(context).chooseFiles),
      ),
      body: SafeArea(
        child: Flex(direction: Axis.vertical,
        children: [
          Expanded(child: DirectoryFilesListing(minSelection: widget.config.minSelection,onDoneSelection: widget.config.multiSelect==null ? null : (files) async {
            // Stop here — before the tool opens — if the server would reject the upload for size.
            if (widget.config.enforceUploadLimits &&
                !await UploadLimits.ensureWithinLimits(context, files)) {
              return;
            }
            if (!context.mounted) return;
            final Map<String, dynamic> mergedResult = {'files': files};
            if (widget.config.extra != null) mergedResult.addAll(widget.config.extra!);
            if(widget.config.redirectPath==null) {
              router.pop(mergedResult);
            } else {
              // replace so tool route sits directly on Tools screen — no stale file picker in back stack
              router.replace(widget.config.redirectPath!, extra: mergedResult);
            }
          } ,directoryPath: widget.config.path,multiSelect: widget.config.multiSelect,limitSelectionToExtensions: widget.config.limitToExtensions)),
          const BannerAdd(reserveSpace: true),
        ],),
      ),
    );
  }
}
