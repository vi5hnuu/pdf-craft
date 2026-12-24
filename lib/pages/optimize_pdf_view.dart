import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pdf_craft/theme/app_spacing.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:pdf_craft/l10n/tool_strings.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/models/request/optimize_pdf.dart';
import 'package:pdf_craft/singletons/ads_singleton.dart';
import 'package:pdf_craft/state/pdf-state/pdf_bloc.dart';
import 'package:pdf_craft/utils/tool_result_handler.dart';
import 'package:pdf_craft/utils/tool_view_mixin.dart';
import 'package:pdf_craft/utils/http_states.dart';
import 'package:pdf_craft/widgets/tool_pane.dart';

class OptimizePdfView extends StatefulWidget {
  final File file;
  const OptimizePdfView({super.key, required this.file});

  @override
  State<OptimizePdfView> createState() => _OptimizePdfViewState();
}

class _OptimizePdfViewState extends State<OptimizePdfView>
    with ToolResultHandler, ToolViewMixin {
  String _sizeKb = '';

  @override
  void initState() {
    super.initState();
    AdsSingleton().dispatch(LoadInterstitialAd());
    try {
      _sizeKb = (widget.file.lengthSync() / 1024).toStringAsFixed(1);
    } catch (_) {}
    resetToolState([HttpStates.optimizePdf]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filename = widget.file.path.split('/').last;
    final sizeKb = _sizeKb;

    return Scaffold(
      appBar: AppBar(title: Text(ToolStrings.name(context, 'optimize'))),
      body: ToolPane(child: BlocConsumer<PdfBloc, PdfState>(
        buildWhen: (p, c) => p.httpStates[HttpStates.optimizePdf] != c.httpStates[HttpStates.optimizePdf],
        listenWhen: (p, c) => p.httpStates[HttpStates.optimizePdf] != c.httpStates[HttpStates.optimizePdf],
        listener: (context, state) => handleToolState(
            state.httpStates[HttpStates.optimizePdf], successMessage: L10n.current.optimizeDone),
        builder: (context, state) {
          final loading = state.httpStates[HttpStates.optimizePdf]?.loading == true;
          return Stack(children: [
            Padding(
              padding: AppSpacing.screenPadding,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.picture_as_pdf_outlined),
                    title: Text(filename, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('$sizeKb KB', style: theme.textTheme.bodySmall),
                  ),
                ),
                const SizedBox(height: 24),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Icon(Icons.info_outline, size: 18, color: theme.colorScheme.primary),
                        const SizedBox(width: 8),
                        Text(L10n.of(context).whatThisDoes, style: theme.textTheme.titleSmall),
                      ]),
                      const SizedBox(height: 8),
                      Text(
                        L10n.of(context).optimizeExplainer,
                        style: theme.textTheme.bodySmall?.copyWith(height: 1.6),
                      ),
                    ]),
                  ),
                ),
                const Spacer(),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: loading ? null : _onApply,
                    icon: loading
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.auto_fix_high),
                    label: Text(loading ? L10n.of(context).optimizing : ToolStrings.name(context, 'optimize')),
                  ),
                ),
              ]),
            ),
            processingOverlay(state.httpStates[HttpStates.optimizePdf], label: L10n.of(context).procWorking),
          ]);
        },
      )),
    );
  }

  Future<void> _onApply() async {
    final baseName = widget.file.path.split('/').last.replaceAll('.pdf', '');
    final file = await readForUpload(widget.file);
    if (file == null || !mounted) return;
    runTool((cancelToken) => OptimizePdfEvent(
      optimizePdf: OptimizePdf(
        outFileName: '${baseName}_optimized',
        file: file,
      ),
      cancelToken: cancelToken,
    ));
  }
}
