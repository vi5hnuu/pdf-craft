import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pdf_craft/l10n/enum_labels.dart';
import 'package:pdf_craft/theme/app_spacing.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:open_file/open_file.dart';
import 'package:pdf_craft/l10n/tool_strings.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/models/enums/direction.dart';
import 'package:pdf_craft/models/enums/quality.dart';
import 'package:pdf_craft/models/request/pdf_to_jpg.dart';
import 'package:pdf_craft/singletons/ads_singleton.dart';
import 'package:pdf_craft/state/pdf-state/pdf_bloc.dart';
import 'package:pdf_craft/utils/constants.dart';
import 'package:pdf_craft/utils/tool_result_handler.dart';
import 'package:pdf_craft/utils/tool_view_mixin.dart';
import 'package:pdf_craft/utils/http_states.dart';
import 'package:pdf_craft/utils/utility.dart';
import 'package:pdf_craft/widgets/page_range_selector.dart';
import 'package:pdf_craft/widgets/tool_pane.dart';
import 'package:pdf_craft/utils/responsive.dart';

class PdfToJpgView extends StatefulWidget {
  final File file;
  final String? outFileName;

  // const MergePdfView({super.key,required this.files,this.outFileName}):assert(files.length>1);
  const PdfToJpgView({super.key, required this.file, this.outFileName});

  @override
  State<PdfToJpgView> createState() => _PdfToJpgViewState();
}

class _PdfToJpgViewState extends State<PdfToJpgView>
    with ToolResultHandler, ToolViewMixin {
  late PdfBloc bloc=BlocProvider.of<PdfBloc>(context);

  /// 0-indexed pages to render. Empty means the whole document.
  final Set<int> _pages = <int>{};
  TextEditingController gapController=TextEditingController();
  int qualityDpi=Quality.LOW.dpi;
  bool isSingle=false;
  String? direction=Direction.VERTICAL.direction;
  final TextEditingController outFileNameC=TextEditingController();

  @override
  void initState() {
    AdsSingleton().dispatch(LoadInterstitialAd());
    super.initState();
    resetToolState([HttpStates.pdfToJpg]);
  }

  @override
  void dispose() {
    gapController.dispose();
    outFileNameC.dispose();
    super.dispose();
  }

  final _formKey = GlobalKey<FormState>();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(ToolStrings.name(context, 'pdf-to-jpg')),
      ),
      body: ToolPane(child: BlocConsumer<PdfBloc,PdfState>(
          buildWhen: (previous, current) => previous.httpStates[HttpStates.pdfToJpg]!=current.httpStates[HttpStates.pdfToJpg],
          listenWhen: (previous, current) => previous.httpStates[HttpStates.pdfToJpg]!=current.httpStates[HttpStates.pdfToJpg],
          // The output is an image (or a zip of them), so it opens externally.
      listener: (context, state) => handleToolState(
            state.httpStates[HttpStates.pdfToJpg],
            successMessage: L10n.current.toolDone,
            onDone: _openFile,
          ),
      builder: (context, state) {
        return Stack(
          children: [
            Form(
              key: _formKey,
              child: Padding(
              padding: AppSpacing.screenPadding,
              child: Flex(direction: Axis.vertical,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12.0),
                    child: TextFormField(keyboardType: TextInputType.text,
                      decoration: InputDecoration(labelText: L10n.of(context).outputFileName,border: const OutlineInputBorder()),
                      controller: outFileNameC),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.max,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(L10n.of(context).imageQuality, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                              const SizedBox(width: 12),
                              Flexible(
                                child: DropdownButtonFormField(
                                    
                                    decoration: const InputDecoration(border: OutlineInputBorder()),initialValue: qualityDpi,
                                    items: Quality.values.map((quality)=>DropdownMenuItem(value: quality.dpi,child: Text(quality.localizedLabel(context)),)).toList(), onChanged: (value){
                                  if(value!=null) setState(() =>qualityDpi=value);
                                }),
                              )
                            ],
                          ),
                          const SizedBox(height: 16),//isSingle
                          if(isSingle) Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Expanded(
                                  child: Text(L10n.of(context).imageGap,
                                      style: const TextStyle(
                                          fontSize: 16, fontWeight: FontWeight.bold))),
                              const SizedBox(width: 12),
                              Flexible(
                                child: TextFormField(keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(border: OutlineInputBorder()),
                                    controller: gapController,
                                    // Empty stays valid and means no gap, which is what the
                                    // request already sent. Only a non-number or a negative is
                                    // rejected — previously the message could never appear and
                                    // the request silently substituted 0.
                                    validator: (value) {
                                      final text = (value ?? '').trim();
                                      if (text.isEmpty) return null;
                                      final gap = int.tryParse(text);
                                      return gap != null && gap >= 0
                                          ? null
                                          : L10n.of(context).invalidGap;
                                    }),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),//isSingle
                          Padding(
                            padding: const EdgeInsets.only(bottom: 16.0),
                            child: Row(
                              children: [
                                Expanded(
                                    child: Text(L10n.of(context).generateSingleImage,
                                        style: const TextStyle(fontSize: 20))),
                                const SizedBox(width: 16,),
                                Switch(value: isSingle, onChanged: (value)=>setState(() =>isSingle=value))
                              ],
                            ),
                          ),
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 300),
                            child: !isSingle
                                ? const SizedBox.shrink()
                                : Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                  child: Text(L10n.of(context).joinImages,
                                      style: const TextStyle(
                                          fontSize: 16, fontWeight: FontWeight.bold))),
                              const SizedBox(width: 16,),
                              Flexible(child: DropdownButtonFormField(
                                  
                                  decoration: const InputDecoration(border: OutlineInputBorder()),initialValue: direction,items: Direction.values.map((direction)=>DropdownMenuItem(value: direction.direction,child: Text(direction.localizedLabel(context)),)).toList(), onChanged: (value){
                                if(value!=null) setState(()=>direction=value);
                              }))
                            ],
                          ),
                          ),
                          if(!isSingle)_diagram(context, "assets/tools/image-group-zip.webp"),
                          if(isSingle && direction==Direction.HORIZONTAL.direction)_diagram(context, "assets/tools/image-horizontal-list.webp"),
                          if(isSingle && direction==Direction.VERTICAL.direction) _diagram(context, "assets/tools/image-vertical-list.webp"),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    // Rendering is the costliest thing this tool does, so converting 200 pages
                    // to get one was expensive in both time and credits.
                    child: PageRangeSelector(
                      file: widget.file,
                      selected: _pages,
                      onChanged: (pages) => setState(() {
                        _pages
                          ..clear()
                          ..addAll(pages);
                      }),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.all(16),
                    width: double.infinity,
                    child: FilledButton(onPressed: (isSingle && direction==null) ? null : _onPdfToJpf, child: Text(ToolStrings.name(context, 'pdf-to-jpg'))),
                  )
                ],),
            ),
            ),
            processingOverlay(state.httpStates[HttpStates.pdfToJpg], label: L10n.of(context).procWorking),
          ],
        );
      },)),
    );
  }

  /// One of the three mode diagrams.
  ///
  /// cacheWidth bounds the decode: the source is 500x500 and this is drawn at the content
  /// width, so without it Flutter held a full-size ARGB bitmap for each one it had shown.
  Widget _diagram(BuildContext context, String asset) => Image.asset(
        asset,
        fit: BoxFit.fitWidth,
        cacheWidth:
            (toolContentWidthOf(context) * MediaQuery.devicePixelRatioOf(context)).round(),
      );

  void _onPdfToJpf() async {
    if (_formKey.currentState?.validate() != true) return;
    final file = await readForUpload(widget.file);
    if (file == null || !mounted) return;
    runTool((cancelToken) => PdfToJpgEvent(pdfToJpg: PdfToJpg(file: file, meta: PdfToJpgMeta(outFileName: outFileNameC.text.isEmpty ? "pdfToJpg_file" : outFileNameC.text, quality: Quality.fromDpi(qualityDpi), single: isSingle, direction: isSingle ?  Direction.fromJson(direction!) : null, imageGap: isSingle ? int.tryParse(gapController.value.text) ?? 0 : null, pages: _pages.toList()..sort())), cancelToken: cancelToken));
  }

  void _openFile(File file) {
    OpenFile.open(file.path,type: Constants.extrnalOpenSupportedFiles[Utility.fileExtension(file)] ?? '*/*');
  }
}
