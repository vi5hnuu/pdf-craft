import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf_craft/l10n/tool_strings.dart';
import 'package:pdf_craft/models/file_selection_config.dart';
import 'package:pdf_craft/models/request/image_studio.dart' show ImageStudioOp;
import 'package:pdf_craft/routes.dart';
import 'package:pdf_craft/singletons/recent_tools_service.dart';
import 'package:pdf_craft/singletons/logger_singleton.dart';
import 'package:pdf_craft/tools/credit_gate.dart';
import 'package:pdf_craft/singletons/credit_service.dart';
import 'package:pdf_craft/utils/constants.dart';
import 'package:pdf_craft/utils/upload_limits.dart';

/// A tool category (used for grouping + accent colour on the Tools screen).
class ToolCategory {
  /// English name — the stable identity used in code and for lookups.
  final String name;
  final IconData icon;
  final Color color;
  const ToolCategory(this.name, this.icon, this.color);

  /// Name in the user's language.
  String localizedName(BuildContext context) => ToolStrings.category(context, name);
}

/// All categories, in display order.
class ToolCategories {
  ToolCategories._();
  static const pdf = ToolCategory('PDF Tools', Icons.picture_as_pdf, Color(0xFFE53935));
  static const enhance = ToolCategory('Enhance', Icons.auto_fix_high, Color(0xFF7B1FA2));
  static const convert = ToolCategory('Convert', Icons.swap_horiz, Color(0xFF0288D1));
  static const security = ToolCategory('Security', Icons.security, Color(0xFF388E3C));
  static const batch = ToolCategory('Batch', Icons.dynamic_feed, Color(0xFF6D4C41));
  static const imageStudio = ToolCategory('Image Studio', Icons.photo_filter, Color(0xFF00897B));

  static const all = [pdf, enhance, convert, security, batch, imageStudio];
}

/// Common extension groups.
const _pdf = ['.pdf'];
const _imagesIn = ['.jpg', '.png', '.jpeg'];

/// Declarative description of a single tool.
///
/// This is the **single source of truth** for the app's tools. The Tools
/// screen, tool search, "recently used tools", the file→tool intellisense menu
/// (which tools apply to the current selection) and rewarded-ad gating all read
/// from here, instead of each re-declaring the tool list.
class ToolDef {
  /// Stable identifier (used to persist recents / favourites). Never reuse.
  final String id;
  final String name;
  final IconData icon;
  final ToolCategory category;

  /// Destination route the tool opens once files are chosen.
  final AppRoute route;

  /// Allowed file extensions (lowercase, dot-prefixed). Empty = any.
  final List<String> extensions;

  /// Whether the tool accepts more than one input file.
  final bool multiSelect;

  /// Minimum files required (only meaningful for multi-select tools).
  final int minSelection;

  /// Maximum files accepted; null = unlimited. Single-select tools use 1.
  final int? maxSelection;

  /// "Heavy" = server-side / expensive operation. Candidates for the optional
  /// rewarded-ad gate (Phase 5). Never gate plain viewing.
  final bool isHeavy;

  /// Extra payload merged into the route arguments (e.g. Image Studio op).
  final Map<String, dynamic>? extra;

  /// Whether the tool uploads its input to the server. Drives the client-side upload size
  /// check ([UploadLimits]) — tools that work purely on-device must not be blocked by it.
  final bool uploads;

  /// Short, human description of what the tool does (shown via the info button
  /// on the tool card). Looked up by [id] so the tool list stays terse.
  String get description => ToolRegistry.descriptions[id] ?? '';

  /// Name and description in the user's language. [name] stays the English identity used in
  /// code, logs and search.
  String localizedName(BuildContext context) => ToolStrings.name(context, id);

  String localizedDescription(BuildContext context) => ToolStrings.description(context, id);

  /// Backend cost id (if this tool calls a priced endpoint), else null.
  String? get creditToolId => ToolRegistry.creditToolIds[id];

  /// Headline credit cost from the live cost table (0 = free / unpriced).
  int get creditCost =>
      creditToolId == null ? 0 : CreditService().costFor(creditToolId!);

  const ToolDef({
    required this.id,
    required this.name,
    required this.icon,
    required this.category,
    required this.route,
    this.extensions = const [],
    this.multiSelect = false,
    this.minSelection = 1,
    this.maxSelection = 1,
    this.isHeavy = false,
    this.extra,
    this.uploads = true,
  });

  /// True when this tool can run on a selection of [count] files whose
  /// extensions are [exts] (all lowercase, dot-prefixed). Drives the
  /// intellisense menu: single-file tools light up only for one file, multi-file
  /// tools light up once their minimum is met, and extension filters are honored.
  bool acceptsSelection(int count, Set<String> exts) {
    if (count < minSelection) return false;
    if (maxSelection != null && count > maxSelection!) return false;
    if (extensions.isNotEmpty && !exts.every(extensions.contains)) return false;
    return true;
  }

  /// Opens the file-picker flow for this tool (used from the Tools screen).
  /// Heavy tools first pass through the opt-in rewarded-ad gate.
  Future<bool> openPicker(BuildContext context) {
    return CreditGate.run(
      context,
      creditToolId: creditToolId,
      toolName: localizedName(context),
      proceed: (routeContext) {
        RecentToolsService().record(id);
        GoRouter.of(routeContext).pushNamed(
          AppRoutes.fileManagement.name,
          extra: FileSelectionConfig(
            path: Constants.rootStoragePath,
            redirectPath: route.path,
            multiSelect: multiSelect,
            minSelection: multiSelect ? minSelection : null,
            limitToExtensions: extensions,
            extra: extra,
            enforceUploadLimits: uploads,
          ),
        );
      },
    );
  }

  /// Opens the tool directly with an already-chosen [files] selection (used by
  /// the file→tool intellisense menu and the incoming-files chooser), skipping
  /// the picker. Heavy tools first pass through the opt-in rewarded-ad gate.
  /// Returns true when the tool was actually opened.
  ///
  /// It used to return nothing and be `void … async`, which made every failure invisible: a
  /// refused upload, a cancelled price dialog and a thrown error all looked identical to the
  /// caller, and callers used that silence to decide it was safe to drop the selection. The
  /// result is what lets the caller keep the selection when the user backs out.
  Future<bool> openWithFiles(BuildContext context, List<File> files) async {
    // A tool route with no files throws `Bad state: No element` inside the route builder, which
    // is a red screen rather than the error page. Refuse here, where it can be handled.
    if (files.isEmpty) return false;
    // Fail fast on files the server would reject for size — before quoting a price or
    // starting a long upload that can only end in an error.
    if (uploads && !await UploadLimits.ensureWithinLimits(context, files)) return false;
    if (!context.mounted) {
      // A caller routing from an element that has already left the tree — typically a bottom
      // sheet that popped itself before launching. It looks exactly like "the tool tile does
      // nothing", and used to fail here in total silence. Say so.
      LoggerSingleton().logger.w(
          'openWithFiles($id): the caller\'s context is no longer mounted, so the tool cannot '
          'be routed to. Launch it from a context that outlives the sheet.');
      return false;
    }
    return CreditGate.run(
      context,
      creditToolId: creditToolId,
      toolName: localizedName(context),
      files: files, // known here, so the quote includes any size surcharge
      proceed: (routeContext) {
        RecentToolsService().record(id);
        // Pass a fresh, modifiable List<File> — selections come in as
        // unmodifiable lists and some tool views reorder/mutate the list.
        GoRouter.of(routeContext).pushNamed(
          route.name,
          extra: <String, dynamic>{'files': List<File>.from(files), ...?extra},
        );
      },
    );
  }
}

/// The full, ordered tool catalogue.
class ToolRegistry {
  ToolRegistry._();

  static final List<ToolDef> tools = [
    // ---- PDF Tools ----
    ToolDef(id: 'merge', name: 'Merge PDF', icon: Icons.merge, category: ToolCategories.pdf, route: AppRoutes.mergePdfRoute, extensions: _pdf, multiSelect: true, minSelection: 2, maxSelection: UploadLimits.maxFiles),
    ToolDef(id: 'split', name: 'Split PDF', icon: Icons.call_split_outlined, category: ToolCategories.pdf, route: AppRoutes.splitPdfRoute, extensions: _pdf),
    ToolDef(id: 'organize', name: 'Organize Pages', icon: Icons.dashboard_customize_outlined, category: ToolCategories.pdf, route: AppRoutes.organizePagesRoute, extensions: _pdf),
    ToolDef(id: 'extract-pages', name: 'Extract Pages', icon: Icons.content_cut_outlined, category: ToolCategories.pdf, route: AppRoutes.extractPagesRoute, extensions: _pdf),
    ToolDef(id: 'delete-pages', name: 'Delete Pages', icon: Icons.delete_outline, category: ToolCategories.pdf, route: AppRoutes.deletePagesRoute, extensions: _pdf),
    ToolDef(id: 'reverse-pages', name: 'Reverse Pages', icon: Icons.swap_vert, category: ToolCategories.pdf, route: AppRoutes.reversePagesRoute, extensions: _pdf),
    ToolDef(id: 'mirror-pages', name: 'Mirror Pages', icon: Icons.flip, category: ToolCategories.pdf, route: AppRoutes.mirrorPagesRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'insert-pdf', name: 'Insert PDF', icon: Icons.post_add, category: ToolCategories.pdf, route: AppRoutes.insertPdfRoute, extensions: _pdf, multiSelect: true, minSelection: 2, maxSelection: 2, isHeavy: true),
    ToolDef(id: 'split-by-size', name: 'Split by Size', icon: Icons.horizontal_split_outlined, category: ToolCategories.pdf, route: AppRoutes.splitBySizeRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'rotate', name: 'Rotate PDF', icon: Icons.rotate_right, category: ToolCategories.pdf, route: AppRoutes.rotatePdfRoute, extensions: _pdf),
    ToolDef(id: 'page-numbers', name: 'Page Numbers', icon: Icons.format_list_numbered, category: ToolCategories.pdf, route: AppRoutes.pageNumbersRoute, extensions: _pdf),
    ToolDef(id: 'crop', name: 'Crop PDF', icon: Icons.crop_outlined, category: ToolCategories.pdf, route: AppRoutes.cropPdfRoute, extensions: _pdf),
    ToolDef(id: 'add-blank', name: 'Add Blank Pages', icon: Icons.note_add_outlined, category: ToolCategories.pdf, route: AppRoutes.addBlankPagesRoute, extensions: _pdf),
    ToolDef(id: 'stamp', name: 'Stamp PDF', icon: Icons.approval_outlined, category: ToolCategories.pdf, route: AppRoutes.stampPdfRoute, extensions: _pdf),
    ToolDef(id: 'qr-stamp', name: 'QR Stamp', icon: Icons.qr_code_2, category: ToolCategories.pdf, route: AppRoutes.qrStampPdfRoute, extensions: _pdf),
    ToolDef(id: 'image-overlay', name: 'Image Overlay', icon: Icons.add_photo_alternate_outlined, category: ToolCategories.pdf, route: AppRoutes.imageOverlayRoute, extensions: _pdf),
    ToolDef(id: 'annotate', name: 'Annotate PDF', icon: Icons.draw_outlined, category: ToolCategories.pdf, route: AppRoutes.annotatePdfRoute, extensions: _pdf),
    ToolDef(id: 'fill-pdf', name: 'Fill PDF Form', icon: Icons.edit_note, category: ToolCategories.pdf, route: AppRoutes.fillPdfFormRoute, extensions: _pdf),
    ToolDef(id: 'fill-form', name: 'Form Editor', icon: Icons.dynamic_form_outlined, category: ToolCategories.pdf, route: AppRoutes.formPdfRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'pdf-info', name: 'PDF Info', icon: Icons.info_outline, category: ToolCategories.pdf, route: AppRoutes.pdfInfoRoute, extensions: _pdf),
    ToolDef(id: 'analyze', name: 'Analyze PDF', icon: Icons.analytics_outlined, category: ToolCategories.pdf, route: AppRoutes.analyzePdfRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'replace-pages', name: 'Replace Pages', icon: Icons.change_circle_outlined, category: ToolCategories.pdf, route: AppRoutes.replacePagesRoute, extensions: _pdf, multiSelect: true, minSelection: 2, maxSelection: 2, isHeavy: true),
    ToolDef(id: 'sign', name: 'Sign PDF', icon: Icons.history_edu, category: ToolCategories.pdf, route: AppRoutes.signPdfRoute, extensions: _pdf),
    ToolDef(id: 'redact', name: 'Redact PDF', icon: Icons.hide_source, category: ToolCategories.pdf, route: AppRoutes.redactPdfRoute, extensions: _pdf),
    ToolDef(id: 'duplicate-pages', name: 'Duplicate Pages', icon: Icons.copy_all_outlined, category: ToolCategories.pdf, route: AppRoutes.duplicatePagesRoute, extensions: _pdf),
    ToolDef(id: 'bookmarks', name: 'Bookmarks', icon: Icons.bookmark_outline, category: ToolCategories.pdf, route: AppRoutes.bookmarksEditorRoute, extensions: _pdf),
    ToolDef(id: 'compare', name: 'Compare PDF', icon: Icons.difference_outlined, category: ToolCategories.pdf, route: AppRoutes.pdfCompareRoute, extensions: _pdf, multiSelect: true, minSelection: 2, maxSelection: 2, uploads: false), // renders both PDFs on-device

    // ---- Enhance ----
    ToolDef(id: 'compress', name: 'Compress PDF', icon: Icons.compress, category: ToolCategories.enhance, route: AppRoutes.compressPdfRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'optimize', name: 'Optimize PDF', icon: Icons.speed_outlined, category: ToolCategories.enhance, route: AppRoutes.optimizePdfRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'remove-blanks', name: 'Remove Blanks', icon: Icons.delete_sweep_outlined, category: ToolCategories.enhance, route: AppRoutes.removeBlankPagesRoute, extensions: _pdf),
    ToolDef(id: 'n-up', name: 'N-Up Layout', icon: Icons.view_module_outlined, category: ToolCategories.enhance, route: AppRoutes.nUpPdfRoute, extensions: _pdf),
    ToolDef(id: 'resize-page', name: 'Resize Page Size', icon: Icons.aspect_ratio, category: ToolCategories.enhance, route: AppRoutes.resizePageRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'scale-pdf', name: 'Scale PDF', icon: Icons.zoom_out_map, category: ToolCategories.enhance, route: AppRoutes.scalePdfRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'watermark', name: 'Watermark', icon: Icons.branding_watermark_outlined, category: ToolCategories.enhance, route: AppRoutes.watermarkPdfRoute, extensions: _pdf),
    ToolDef(id: 'grayscale', name: 'Grayscale', icon: Icons.filter_b_and_w, category: ToolCategories.enhance, route: AppRoutes.grayscalePdfRoute, extensions: _pdf),
    ToolDef(id: 'extract-text', name: 'Extract Text', icon: Icons.text_snippet_outlined, category: ToolCategories.enhance, route: AppRoutes.extractTextRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'header-footer', name: 'Header/Footer', icon: Icons.view_headline, category: ToolCategories.enhance, route: AppRoutes.headerFooterRoute, extensions: _pdf),
    ToolDef(id: 'edit-metadata', name: 'Edit Metadata', icon: Icons.label_outline, category: ToolCategories.enhance, route: AppRoutes.editMetadataRoute, extensions: _pdf),

    // ---- Convert (all server-side / heavy) ----
    ToolDef(id: 'pdf-to-jpg', name: 'PDF to JPG', icon: Icons.photo_library_outlined, category: ToolCategories.convert, route: AppRoutes.pdfToJpgRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'extract-images', name: 'Extract Images', icon: Icons.image_search_outlined, category: ToolCategories.convert, route: AppRoutes.extractImagesRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'extract-embedded', name: 'Extract Attachments', icon: Icons.attachment_outlined, category: ToolCategories.convert, route: AppRoutes.extractEmbeddedRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'extract-fonts', name: 'Extract Fonts', icon: Icons.font_download_outlined, category: ToolCategories.convert, route: AppRoutes.extractFontsRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'image-to-pdf', name: 'Image to PDF', icon: Icons.picture_as_pdf_outlined, category: ToolCategories.convert, route: AppRoutes.imageToPdfRoute, extensions: _imagesIn, multiSelect: true, minSelection: 1, maxSelection: UploadLimits.maxFiles, isHeavy: true),
    ToolDef(id: 'pdf-to-word', name: 'PDF to Word', icon: Icons.description_outlined, category: ToolCategories.convert, route: AppRoutes.pdfToWordRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'pdf-to-excel', name: 'PDF to Excel', icon: Icons.table_chart_outlined, category: ToolCategories.convert, route: AppRoutes.pdfToExcelRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'pdf-to-pptx', name: 'PDF to PowerPoint', icon: Icons.slideshow_outlined, category: ToolCategories.convert, route: AppRoutes.pdfToPptxRoute, extensions: _pdf, isHeavy: true),

    // ---- Security ----
    ToolDef(id: 'protect', name: 'Protect PDF', icon: Icons.lock_outline, category: ToolCategories.security, route: AppRoutes.protectPdfRoute, extensions: _pdf),
    ToolDef(id: 'unprotect', name: 'Unprotect PDF', icon: Icons.lock_open_outlined, category: ToolCategories.security, route: AppRoutes.unprotectPdfRoute, extensions: _pdf),
    ToolDef(id: 'repair', name: 'Repair PDF', icon: Icons.build_circle_outlined, category: ToolCategories.security, route: AppRoutes.repairPdfRoute, extensions: _pdf, isHeavy: true),
    ToolDef(id: 'flatten', name: 'Flatten PDF', icon: Icons.layers_clear, category: ToolCategories.security, route: AppRoutes.flattenPdfRoute, extensions: _pdf),
    ToolDef(id: 'remove-metadata', name: 'Remove Metadata', icon: Icons.cleaning_services_outlined, category: ToolCategories.security, route: AppRoutes.removeMetadataRoute, extensions: _pdf),
    ToolDef(id: 'sanitize', name: 'Sanitize PDF', icon: Icons.security_outlined, category: ToolCategories.security, route: AppRoutes.sanitizePdfRoute, extensions: _pdf, isHeavy: true),

    // ---- Inspectors (read-only: they report on a PDF, they never write one) ----
    // No credits: they produce no document, and someone checking whether a file is safe to open
    // should not have to pay to find out.
    ToolDef(id: 'permission-inspector', name: 'Permission Inspector', icon: Icons.verified_user_outlined, category: ToolCategories.security, route: AppRoutes.permissionInspectorRoute, extensions: _pdf),
    ToolDef(id: 'security-scanner', name: 'Security Scanner', icon: Icons.policy_outlined, category: ToolCategories.security, route: AppRoutes.securityScannerRoute, extensions: _pdf),
    ToolDef(id: 'form-inspector', name: 'Form Inspector', icon: Icons.fact_check_outlined, category: ToolCategories.security, route: AppRoutes.formInspectorRoute, extensions: _pdf),
    ToolDef(id: 'structure-inspector', name: 'Structure Inspector', icon: Icons.account_tree_outlined, category: ToolCategories.security, route: AppRoutes.structureInspectorRoute, extensions: _pdf),
    ToolDef(id: 'object-explorer', name: 'Object Explorer', icon: Icons.data_object, category: ToolCategories.security, route: AppRoutes.objectExplorerRoute, extensions: _pdf),
    ToolDef(id: 'pdf-to-json', name: 'PDF to JSON', icon: Icons.code, category: ToolCategories.security, route: AppRoutes.pdfToJsonRoute, extensions: _pdf, isHeavy: true),

    // ---- Batch ----
    ToolDef(id: 'batch', name: 'Batch Process', icon: Icons.dynamic_feed_outlined, category: ToolCategories.batch, route: AppRoutes.batchProcessRoute, extensions: _pdf, multiSelect: true, minSelection: 2, maxSelection: UploadLimits.maxFiles, isHeavy: true),

    // ---- Image Studio (extra carries the op) ----
    ToolDef(id: 'img-compress', name: 'Compress Image', icon: Icons.compress, category: ToolCategories.imageStudio, route: AppRoutes.imageStudioRoute, extensions: ['.jpg', '.jpeg', '.png', '.bmp', '.gif'], extra: {'op': ImageStudioOp.compress}),
    ToolDef(id: 'img-to-jpg', name: 'Convert to JPG', icon: Icons.image_outlined, category: ToolCategories.imageStudio, route: AppRoutes.imageStudioRoute, extensions: ['.png', '.bmp', '.gif', '.webp'], extra: {'op': ImageStudioOp.convertToJpg}),
    ToolDef(id: 'img-from-jpg', name: 'Convert from JPG', icon: Icons.swap_horiz, category: ToolCategories.imageStudio, route: AppRoutes.imageStudioRoute, extensions: ['.jpg', '.jpeg'], extra: {'op': ImageStudioOp.convertFromJpg}),
    ToolDef(id: 'img-resize', name: 'Resize Image', icon: Icons.photo_size_select_large, category: ToolCategories.imageStudio, route: AppRoutes.imageStudioRoute, extensions: ['.jpg', '.jpeg', '.png', '.bmp'], extra: {'op': ImageStudioOp.resize}),
    ToolDef(id: 'img-filter', name: 'Image Filters', icon: Icons.auto_fix_high, category: ToolCategories.imageStudio, route: AppRoutes.imageStudioRoute, extensions: ['.jpg', '.jpeg', '.png', '.bmp'], extra: {'op': ImageStudioOp.filter}),
    ToolDef(id: 'img-rotate', name: 'Rotate Image', icon: Icons.rotate_right, category: ToolCategories.imageStudio, route: AppRoutes.rotateImageRoute, extensions: ['.jpg', '.jpeg', '.png', '.bmp', '.webp'], isHeavy: true),
    ToolDef(id: 'img-flip', name: 'Flip Image', icon: Icons.flip, category: ToolCategories.imageStudio, route: AppRoutes.flipImageRoute, extensions: ['.jpg', '.jpeg', '.png', '.bmp', '.webp'], isHeavy: true),
    ToolDef(id: 'img-border', name: 'Add Border', icon: Icons.border_outer, category: ToolCategories.imageStudio, route: AppRoutes.addBorderRoute, extensions: ['.jpg', '.jpeg', '.png', '.bmp', '.webp'], isHeavy: true),
  ];

  /// Maps a front-end [ToolDef.id] to the backend tool id whose price lives in the
  /// server cost table (`tool_credit_costs`). Only tools that call a priced backend
  /// endpoint are listed; unlisted tools are free / client-side. Used to show the cost
  /// badge and the confirm-spend prompt. The server remains the source of truth — it
  /// charges the real amount (incl. any size surcharge) regardless of this map.
  static const Map<String, String> creditToolIds = {
    // PDF
    'compress': 'compress-pdf',
    'optimize': 'optimize-pdf',
    'n-up': 'n-up',
    'resize-page': 'resize-page',
    'scale-pdf': 'scale-pdf',
    'watermark': 'watermark-pdf',
    'grayscale': 'grayscale-pdf',
    'analyze': 'analyze-pdf',
    'header-footer': 'header-footer',
    'page-numbers': 'page-numbers',
    'crop': 'crop-pdf',
    'stamp': 'stamp-pdf',
    'mirror-pages': 'mirror-pdf',
    'split-by-size': 'split-by-size',
    'image-overlay': 'place-image',
    // FormEditorView dispatches CreateFormEvent, not FillFlattenEvent — the previous
    // mapping quoted the wrong tool's price.
    'fill-form': 'create-form',
    'fill-pdf': 'fill-flatten',
    'redact': 'redact-pdf',
    // FlattenPdfView dispatches FlattenPdfEvent, which is priced; it was showing as free.
    'flatten': 'flatten-pdf',
    // AnnotatePdfView applies the annotation layer through the stamp endpoint.
    'annotate': 'annotate-pdf', // its own endpoint now; priced the same as the stamp it used to use
    // Convert
    'pdf-to-jpg': 'pdf-to-jpg',
    'image-to-pdf': 'image-to-pdf',
    'pdf-to-word': 'pdf-to-word',
    'pdf-to-excel': 'pdf-to-excel',
    'pdf-to-pptx': 'pdf-to-pptx',
    'extract-images': 'extract-images',
    'extract-embedded': 'extract-embedded-files',
    'extract-fonts': 'extract-fonts',
    // Security
    'protect': 'protect-pdf',
    'unprotect': 'unprotect-pdf',
    'repair': 'repair-pdf',
    // Image studio
    'img-compress': 'compress-image',
    'img-to-jpg': 'convert-to-jpg',
    'img-from-jpg': 'convert-from-jpg',
    'img-filter': 'filter-image',
  };

  /// Short descriptions keyed by tool id — shown by the info button on cards.
  static const Map<String, String> descriptions = {
    'merge': 'Combine several PDFs into one file, in the order you choose.',
    'split': 'Split a PDF into parts by page ranges, fixed size, or bookmarks.',
    'organize': 'Reorder and delete pages on a thumbnail grid, then export.',
    'extract-pages': 'Pick pages to keep and export them as a new PDF.',
    'delete-pages': 'Remove selected pages and keep the rest.',
    'reverse-pages': 'Flip the page order so the last page comes first.',
    'mirror-pages': 'Flip pages horizontally or vertically (a mirror image).',
    'insert-pdf': 'Insert another PDF into this one after a chosen page.',
    'split-by-size': 'Break a PDF into parts each below a size you set.',
    'rotate': 'Rotate all or selected pages by any angle.',
    'page-numbers': 'Add page numbers with position and style options.',
    'crop': 'Trim page margins by dragging crop handles.',
    'add-blank': 'Insert blank pages at chosen positions.',
    'stamp': 'Stamp text or an image onto pages.',
    'qr-stamp': 'Generate a QR code and stamp it onto the PDF.',
    'image-overlay': 'Place and size an image anywhere on a page.',
    'annotate': 'Draw, highlight, add notes and sign — saved as real PDF annotations.',
    'fill-form': 'Build a fillable form — add text, checkbox, radio and more.',
    'fill-pdf': 'Fill any PDF form with the right keyboard, date picker and signature, then save.',
    'pdf-info': 'View the PDF\'s metadata (title, author, dates).',
    'analyze': 'Report page/word counts and blank, duplicate & landscape pages.',
    'replace-pages': 'Replace a page range with the pages of another PDF.',
    'sign': 'Draw or import a signature and place it on the PDF.',
    'redact': 'Cover sensitive areas with black boxes, permanently.',
    'duplicate-pages': 'Duplicate selected pages, with per-page copy counts.',
    'bookmarks': 'View and edit the PDF\'s bookmark outline.',
    'compare': 'Compare two PDFs side by side.',
    'compress': 'Reduce file size by compressing the PDF.',
    'optimize': 'Optimize and clean up the PDF to shrink it.',
    'remove-blanks': 'Detect and remove blank pages.',
    'n-up': 'Place multiple pages per sheet (2-up / 4-up).',
    'resize-page': 'Reflow pages onto A4, Letter or Legal size.',
    'scale-pdf': 'Scale page size and content by a percentage.',
    'watermark': 'Add a text or image watermark across pages.',
    'grayscale': 'Convert the PDF to grayscale.',
    'extract-text': 'Extract all text from the PDF.',
    'header-footer': 'Add headers and footers with page tokens.',
    'edit-metadata': 'Edit the PDF\'s title, author and other metadata.',
    'pdf-to-jpg': 'Convert PDF pages to JPG images.',
    'extract-images': 'Pull embedded images out of the PDF as a ZIP.',
    'extract-embedded': 'Extract file attachments embedded in the PDF.',
    'extract-fonts': 'Extract embedded fonts as a ZIP.',
    'image-to-pdf': 'Combine images into a single PDF.',
    'pdf-to-word': 'Convert the PDF to an editable Word document.',
    'pdf-to-excel': 'Convert the PDF\'s text into an Excel spreadsheet.',
    'pdf-to-pptx': 'Convert the PDF into a PowerPoint presentation.',
    'protect': 'Password-protect the PDF and set permissions.',
    'unprotect': 'Remove the password from a protected PDF.',
    'repair': 'Attempt to repair a damaged or unreadable PDF.',
    'flatten': 'Bake form fields and annotations into the page so they can no longer be changed.',
    'remove-metadata': 'Strip identifying metadata from the PDF.',
    'sanitize': 'Remove JavaScript, attachments and actions from the PDF.',
    'permission-inspector': 'See what the document allows: printing, copying, editing and form filling.',
    'security-scanner': 'Find scripts, attachments, outbound links and signatures before you open or forward it.',
    'form-inspector': 'List every AcroForm field with its type, value and options.',
    'structure-inspector': 'Inspect the document skeleton: pages, fonts, resources and catalog flags.',
    'object-explorer': "Browse the file's raw PDF objects.",
    'pdf-to-json': 'Export the whole document — metadata, pages, text and fields — as JSON.',
    'batch': 'Apply one tool to many PDFs at once.',
    'img-compress': 'Compress an image to a smaller JPEG.',
    'img-to-jpg': 'Convert an image to JPEG.',
    'img-from-jpg': 'Convert a JPEG to PNG or another format.',
    'img-resize': 'Resize an image to specific dimensions.',
    'img-filter': 'Apply filters like grayscale, sepia or sharpen.',
    'img-rotate': 'Rotate an image in 90° steps.',
    'img-flip': 'Mirror an image horizontally or vertically.',
    'img-border': 'Add a coloured border around an image.',
  };

  /// Ids of retired tools, mapped to the tool that replaced them.
  ///
  /// Tool ids are persisted — favourites and recents are stored as bare id strings — so simply
  /// deleting a `ToolDef` silently drops whatever the user had pinned. Retiring one means
  /// forwarding its id instead.
  ///
  /// `reorder` merged into `organize`: both posted the same request to the same endpoint, and
  /// Organize does everything Reorder did plus deleting pages.
  static const Map<String, String> _retiredIds = {'reorder': 'organize'};

  /// The live id for [id], following any retirement. Unknown ids pass through unchanged.
  static String resolveId(String id) => _retiredIds[id] ?? id;

  /// Lookup by stable id (for recents and favourites). Returns null if not found.
  ///
  /// Resolves retired ids, so a favourite saved against a tool that has since been merged still
  /// opens the tool that replaced it rather than quietly disappearing from the row.
  static ToolDef? byId(String id) {
    final live = resolveId(id);
    for (final t in tools) {
      if (t.id == live) return t;
    }
    return null;
  }

  /// Tools in a category, preserving declaration order.
  static List<ToolDef> byCategory(ToolCategory category) =>
      tools.where((t) => t.category == category).toList();

  /// Case-insensitive name search (for the Tools-screen search box).
  ///
  /// Matches the localized name as well as the English one when a [context] is given, so a Hindi
  /// user can type either "मर्ज" or "merge".
  static List<ToolDef> search(String query, {BuildContext? context}) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return tools;
    return tools.where((t) {
      // Descriptions count as well as names. With 66 tools the name is often not the word
      // someone reaches for: "highlight" and "watermark" appear only in Annotate's description,
      // so searching for either found nothing and the tool looked absent. Both languages are
      // searched, so a Hindi user who types an English term still finds the tool.
      if (t.name.toLowerCase().contains(q)) return true;
      if (t.description.toLowerCase().contains(q)) return true;
      if (context == null) return false;
      return t.localizedName(context).toLowerCase().contains(q) ||
          t.localizedDescription(context).toLowerCase().contains(q);
    }).toList();
  }

  /// All tools that apply to a selection of [files] (by count + extensions).
  /// Powers the file→tool intellisense menu.
  static List<ToolDef> toolsForSelection(List<File> files) {
    if (files.isEmpty) return const [];
    final exts = files
        .map((f) {
          final dot = f.path.lastIndexOf('.');
          return dot == -1 ? '' : f.path.substring(dot).toLowerCase();
        })
        .toSet();
    return tools.where((t) => t.acceptsSelection(files.length, exts)).toList();
  }
}
