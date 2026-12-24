import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pdf_craft/theme/app_spacing.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:open_file/open_file.dart';
import 'package:pdf_craft/l10n/tool_strings.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/models/enums/split_type.dart';
import 'package:pdf_craft/models/request/split_pdf.dart';
import 'package:pdf_craft/pages/split-pdf-tool/split_config.dart';
import 'package:pdf_craft/pages/split-pdf-tool/split_range.dart';
import 'package:pdf_craft/singletons/ads_singleton.dart';
import 'package:pdf_craft/state/pdf-state/pdf_bloc.dart';
import 'package:pdf_craft/utils/constants.dart';
import 'package:pdf_craft/utils/tool_result_handler.dart';
import 'package:pdf_craft/utils/tool_view_mixin.dart';
import 'package:pdf_craft/utils/http_states.dart';
import 'package:pdf_craft/utils/utility.dart';
import 'package:pdf_craft/widgets/tool_pane.dart';

class SplitPdfView extends StatefulWidget {
  final File file;
  final String? outFileName;

  const SplitPdfView({super.key, required this.file,this.outFileName});

  @override
  State<SplitPdfView> createState() => _SplitPdfViewState();
}

class _SplitPdfViewState extends State<SplitPdfView>
    with ToolResultHandler, ToolViewMixin {
  late GoRouter router=GoRouter.of(context);
  late PdfBloc bloc=BlocProvider.of(context);
  SplitType? type=SplitType.EXTRACT_ALL_PAGES;
  int? fixed;
  List<RangeModel> ranges=[];
  final TextEditingController outFileNameC=TextEditingController();

  /// Modes chosen on the mode list itself, with no range editor.
  static const _configModes = {SplitType.EXTRACT_ALL_PAGES, SplitType.SPLIT_BY_BOOKMARK};

  @override
  void initState() {
    AdsSingleton().dispatch(LoadInterstitialAd());
    super.initState();
    resetToolState([HttpStates.splitPdf]);
  }

  @override
  void dispose() {
    outFileNameC.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final router=GoRouter.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(ToolStrings.name(context, 'split')),
      ),
      body: ToolPane(child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          // Back from a range editor returns to the mode list; from the mode list it leaves.
          if (type != null && !_configModes.contains(type)) {
            setState(() {
              type = null;
              ranges = [];
            });
          } else {
            router.pop();
          }
        },
        child: BlocConsumer<PdfBloc,PdfState>(
          buildWhen: (previous, current) => previous.httpStates[HttpStates.splitPdf]!=current.httpStates[HttpStates.splitPdf],
          listenWhen: (previous, current) => previous.httpStates[HttpStates.splitPdf]!=current.httpStates[HttpStates.splitPdf],
            // Splitting yields a zip of parts, not a single PDF, so it opens externally.
            listener: (context, state) => handleToolState(
                  state.httpStates[HttpStates.splitPdf],
                  successMessage: L10n.current.toolDone,
                  onDone: (saved) => OpenFile.open(saved.path,
                      type: Constants.extrnalOpenSupportedFiles[Utility.fileExtension(saved)]),
                ),
          builder: (context, state) {
            return Stack(
              children: [
                Flex(direction: Axis.vertical,children: [
                  Padding(
                    padding: AppSpacing.screenPadding,
                    child: TextFormField(keyboardType: TextInputType.text,
                        decoration: InputDecoration(labelText: L10n.of(context).outputFileName ,border: const OutlineInputBorder()),
                        controller: outFileNameC),
                  ),
                  if(type==null || type==SplitType.EXTRACT_ALL_PAGES || type==SplitType.SPLIT_BY_BOOKMARK)
                    SplitConfig(type: type,onSplitSelect: (splitType) => setState(() {
                      type = splitType;
                      // Ranges belong to the mode they were entered in; carried over, "Delete pages" sent
                      // the pages chosen for "Split by ranges".
                      ranges = [];
                    }))
                  else SplitPdfRange(file: widget.file, type: type!,onRangeChange:(rgs)=>setState(()=>ranges=rgs)),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16.0),
                    child: FilledButton(
                      onPressed: type==null || (![SplitType.EXTRACT_ALL_PAGES, SplitType.SPLIT_BY_BOOKMARK].contains(type) && ranges.isEmpty) ? null : _onExtractAllPages,
                      child: Text(ToolStrings.name(context, 'split')),
                    ),
                  )
                ],),
                processingOverlay(state.httpStates[HttpStates.splitPdf], label: L10n.of(context).procWorking),
              ],
            );
          },
            ),
      )));
  }

  _onExtractAllPages() async {
    final noRangesTypes = [SplitType.FIXED_RANGE, SplitType.EXTRACT_ALL_PAGES, SplitType.SPLIT_BY_BOOKMARK];
    final uploadFile = await readForUpload(widget.file);
    if (uploadFile == null) return;
    if (!mounted) return;
    runTool((cancelToken) => SplitPdfEvent(splitPdf: SplitPdf(
      outFileName: outFileNameC.text.isEmpty ? 'splitted_file' : outFileNameC.text,
      type: type!,
      fixed: type == SplitType.FIXED_RANGE ? ranges.first.from : null,
      ranges: noRangesTypes.contains(type) ? null : ranges,
      file: uploadFile,
    ), cancelToken: cancelToken));
  }
}

