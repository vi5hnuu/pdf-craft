import 'dart:io';

import 'package:pdf_craft/models/request/get_metadata.dart';
import 'package:flutter/material.dart';
import 'package:pdf_craft/theme/app_spacing.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:pdf_craft/l10n/tool_strings.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/models/request/edit_metadata.dart';
import 'package:pdf_craft/singletons/ads_singleton.dart';
import 'package:pdf_craft/state/pdf-state/pdf_bloc.dart';
import 'package:pdf_craft/utils/tool_result_handler.dart';
import 'package:pdf_craft/utils/tool_view_mixin.dart';
import 'package:pdf_craft/utils/http_states.dart';
import 'package:pdf_craft/widgets/tool_pane.dart';

class EditMetadataView extends StatefulWidget {
  final File file;
  const EditMetadataView({super.key, required this.file});

  @override
  State<EditMetadataView> createState() => _EditMetadataViewState();
}

class _EditMetadataViewState extends State<EditMetadataView>
    with ToolResultHandler, ToolViewMixin {
  final _outFileNameC = TextEditingController();
  final _titleC      = TextEditingController();
  final _authorC     = TextEditingController();
  final _subjectC    = TextEditingController();
  final _keywordsC   = TextEditingController();
  final _creatorC    = TextEditingController();
  final _producerC   = TextEditingController();

  /// Whether the document's current values were loaded. Only then does an empty field mean
  /// "remove this"; otherwise it means "not known, leave it".
  bool _prefilled = false;

  @override
  void initState() {
    AdsSingleton().dispatch(LoadInterstitialAd());
    super.initState();
    resetToolState([HttpStates.editMetadata, HttpStates.editMetadataLoad]);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadCurrent());
  }

  /// Fills the fields with what the document already says, so the user edits rather than
  /// retypes. They used to start empty, and saving overwrote properties nobody had seen.
  Future<void> _loadCurrent() async {
    final upload = await readForUpload(widget.file);
    if (upload == null || !mounted) return;
    runTool((token) => GetMetadataEvent(
          getMetadata: GetMetadata(file: upload),
          stateKey: HttpStates.editMetadataLoad,
          cancelToken: token,
        ));
  }

  /// Puts the PDF's current values into fields the user has not typed in yet. The load uploads the
  /// whole file and can finish after typing has started; it must not replace that.
  void _onCurrentLoaded(Map<String, dynamic> meta) {
    void put(TextEditingController c, String key) {
      if (c.text.isEmpty) c.text = meta[key]?.toString() ?? '';
    }

    setState(() {
      put(_titleC, 'title');
      put(_authorC, 'author');
      put(_subjectC, 'subject');
      put(_keywordsC, 'keywords');
      put(_creatorC, 'creator');
      put(_producerC, 'producer');
      _prefilled = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(ToolStrings.name(context, 'edit-metadata'))),
      body: ToolPane(child: BlocConsumer<PdfBloc, PdfState>(
        buildWhen: (p, c) => p.httpStates[HttpStates.editMetadata] != c.httpStates[HttpStates.editMetadata],
        listenWhen: (p, c) =>
            p.httpStates[HttpStates.editMetadata] != c.httpStates[HttpStates.editMetadata] ||
            p.httpStates[HttpStates.editMetadataLoad] != c.httpStates[HttpStates.editMetadataLoad],
        listener: (context, state) {
          final load = state.httpStates[HttpStates.editMetadataLoad];
          if (load?.done == true || load?.error != null) {
            final meta = load?.extras?['metadata'];
            if (meta is Map) _onCurrentLoaded(meta.cast<String, dynamic>());
            resetToolState([HttpStates.editMetadataLoad]);
            return;
          }
          handleToolState(state.httpStates[HttpStates.editMetadata], successMessage: L10n.current.toolDone);
        },
        builder: (context, state) {
          return Stack(
            children: [
              Padding(
                padding: AppSpacing.screenPadding,
                child: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _field(_outFileNameC, L10n.of(context).outputFileNameOptional),
                            const SizedBox(height: 12),
                            const Divider(),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(L10n.of(context).documentProperties, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                            ),
                            _field(_titleC,    L10n.of(context).metaTitle),
                            const SizedBox(height: 12),
                            _field(_authorC,   L10n.of(context).metaAuthor),
                            const SizedBox(height: 12),
                            _field(_subjectC,  L10n.of(context).metaSubject),
                            const SizedBox(height: 12),
                            _field(_keywordsC, L10n.of(context).keywordsCommaSeparated),
                            const SizedBox(height: 12),
                            _field(_creatorC,  L10n.of(context).creatorApplication),
                            const SizedBox(height: 12),
                            _field(_producerC, L10n.of(context).metaProducer),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _onSave,
                        icon: const Icon(Icons.save),
                        label: Text(L10n.of(context).saveMetadata),
                      ),
                    ),
                  ],
                ),
              ),
              processingOverlay(state.httpStates[HttpStates.editMetadata], label: L10n.of(context).procWorking),
            ],
          );
        },
      )),
    );
  }

  Widget _field(TextEditingController c, String label) => TextFormField(
        controller: c,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      );

  void _onSave() async {
    final uploadFile = await readForUpload(widget.file);
    if (uploadFile == null) return;
    if (!mounted) return;
    runTool((cancelToken) => EditMetadataEvent(
      editMetadata: EditMetadata(
        outFileName: _outFileNameC.text.isNotEmpty ? _outFileNameC.text : null,
        title:    _value(_titleC),
        author:   _value(_authorC),
        subject:  _value(_subjectC),
        keywords: _value(_keywordsC),
        creator:  _value(_creatorC),
        producer: _value(_producerC),
        file: uploadFile,
      ), cancelToken: cancelToken));
  }

  /// Empty is sent as "clear" once the real values are known, and as "leave it" before.
  String? _value(TextEditingController c) => c.text.isNotEmpty || _prefilled ? c.text : null;

  @override
  void dispose() {
    for (final c in [_outFileNameC, _titleC, _authorC, _subjectC, _keywordsC, _creatorC, _producerC]) {
      c.dispose();
    }
    super.dispose();
  }
}
