import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pdf_craft/theme/app_spacing.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:pdf_craft/l10n/tool_strings.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf_craft/routes.dart';
import 'package:pdf_craft/models/request/flatten_pdf.dart';
import 'package:pdf_craft/models/request/get_form_fields.dart';
import 'package:pdf_craft/singletons/ads_singleton.dart';
import 'package:pdf_craft/state/pdf-state/pdf_bloc.dart';
import 'package:pdf_craft/utils/tool_result_handler.dart';
import 'package:pdf_craft/utils/tool_view_mixin.dart';
import 'package:pdf_craft/utils/http_states.dart';
import 'package:pdf_craft/widgets/tool_pane.dart';

/// Flatten PDF. If the PDF already has fillable form fields, they're listed so
/// the user can fill them and flatten in one step; otherwise it's a plain flatten.
class FlattenPdfView extends StatefulWidget {
  final File file;
  const FlattenPdfView({super.key, required this.file});

  @override
  State<FlattenPdfView> createState() => _FlattenPdfViewState();
}

class _FlattenPdfViewState extends State<FlattenPdfView>
    with ToolResultHandler, ToolViewMixin {
  final TextEditingController _outFileNameC = TextEditingController();

  List<Map<String, dynamic>>? _fields; // null = still loading

  @override
  void initState() {
    super.initState();
    AdsSingleton().dispatch(LoadInterstitialAd());
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadFields());
    resetToolState([HttpStates.flattenPdf, HttpStates.getFormFields]);
  }

  Future<void> _loadFields() async {
    final uploadFile = await readForUpload(widget.file);
    if (uploadFile == null) return;
    if (!mounted) return;
    runTool((cancelToken) => GetFormFieldsEvent(getFormFields: GetFormFields(file: uploadFile), cancelToken: cancelToken));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(ToolStrings.name(context, 'flatten'))),
      body: ToolPane(child: BlocConsumer<PdfBloc, PdfState>(
        buildWhen: (p, c) =>
            p.httpStates[HttpStates.flattenPdf] != c.httpStates[HttpStates.flattenPdf] ||
            p.httpStates[HttpStates.getFormFields] != c.httpStates[HttpStates.getFormFields],
        listenWhen: (p, c) =>
            p.httpStates[HttpStates.flattenPdf] != c.httpStates[HttpStates.flattenPdf] ||
            p.httpStates[HttpStates.getFormFields] != c.httpStates[HttpStates.getFormFields],
        listener: (context, state) {
          // Populate the discovered fields.
          final gs = state.httpStates[HttpStates.getFormFields];
          if (gs?.done == true && _fields == null) {
            final raw = gs?.extras?['fields'];
            setState(() => _fields = (raw is List) ? raw.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList() : []);
          } else if (gs?.error != null && _fields == null) {
            setState(() => _fields = []); // fall back to plain flatten
          }

          // Navigate on either flatten path completing. Each key is cleared once handled, so a
          // finished run cannot announce itself again when the other path later completes.
          for (final key in [HttpStates.flattenPdf]) {
            final fs = state.httpStates[key];
            if (fs?.done != true && fs?.error == null) continue;
            handleToolState(fs, successMessage: L10n.current.toolDone);
            resetToolState([key]);
          }
        },
        builder: (context, state) {
          final busy = _isBusy(state);
          return Stack(children: [
            _fields == null ? const Center(child: CircularProgressIndicator()) : _buildBody(theme, busy),
            processingOverlay(state.httpStates[HttpStates.flattenPdf],
              label: L10n.of(context).flatteningPdf,
            ),
          ]);
        },
      )),
    );
  }

  bool _isBusy(PdfState s) =>
      s.httpStates[HttpStates.flattenPdf]?.loading == true;

  Widget _buildBody(ThemeData theme, bool busy) {
    final hasFields = _fields != null && _fields!.isNotEmpty;
    return Padding(
      padding: AppSpacing.screenPadding,
      child: Column(children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextFormField(
                controller: _outFileNameC,
                decoration: InputDecoration(labelText: L10n.of(context).outputFileNameOptional, border: const OutlineInputBorder()),
              ),
              const SizedBox(height: 16),
              if (hasFields) ...[
                // Filling happens in the Fill PDF Form tool, which gives each field its proper
                // input; this screen only flattens.
                Card(
                  child: Padding(
                    padding: AppSpacing.screenPadding,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(L10n.of(context).flattenFieldsCount(_fields!.length),
                          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text(L10n.of(context).flattenFillFirst, style: theme.textTheme.bodySmall),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.edit_note),
                        label: Text(ToolStrings.name(context, 'fill-pdf')),
                        onPressed: () => GoRouter.of(context).pushReplacementNamed(
                          AppRoutes.fillPdfFormRoute.name,
                          extra: {'files': <File>[widget.file]},
                        ),
                      ),
                    ]),
                  ),
                ),
              ] else
                Text(
                  L10n.of(context).flattenExplainer,
                  style: const TextStyle(fontSize: 13, height: 1.5),
                ),
            ]),
          ),
        ),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: busy ? null : _onFlatten,
            icon: const Icon(Icons.layers_clear),
            label: Text(ToolStrings.name(context, 'flatten')),
          ),
        ),
      ]),
    );
  }

  void _onFlatten() async {
    final uploadFile = await readForUpload(widget.file);
    if (uploadFile == null) return;
    if (!mounted) return;
    runTool((cancelToken) => FlattenPdfEvent(
      flattenPdf: FlattenPdf(
        outFileName: _outFileNameC.text.isNotEmpty ? _outFileNameC.text : null,
        file: uploadFile,
      ), cancelToken: cancelToken));
  }

  @override
  void dispose() {
    _outFileNameC.dispose();
    super.dispose();
  }
}
