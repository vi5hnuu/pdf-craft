class AppRoute{
  final String name;
  final String path;//relative
  AppRoute({required this.name,required this.path});
}

class AppRoutes{
  static AppRoute splashRoute=AppRoute(name: 'splash', path: '/splash');
  static AppRoute onboardingRoute=AppRoute(name: 'onboarding', path: '/onboarding');
  static AppRoute updateRequiredRoute=AppRoute(name: 'update-required', path: '/update-required');
  static AppRoute batchProcessRoute=AppRoute(name: 'batch-process', path: '/batch-process');

  static AppRoute errorRoute=AppRoute(name: 'error', path: '/error');

  static AppRoute searchRoute=AppRoute(name: 'search', path: '/search');

  static AppRoute fileManagement=AppRoute(name: 'file-management', path: '/file-management');

  static AppRoute mergePdfRoute=AppRoute(name: 'merge-pdf-tool', path: '/merge-pdf-tool');
  static AppRoute organizePagesRoute=AppRoute(name: 'organize-pages-tool', path: '/organize-pages-tool');
  static AppRoute extractPagesRoute=AppRoute(name: 'extract-pages-tool', path: '/extract-pages-tool');
  static AppRoute deletePagesRoute=AppRoute(name: 'delete-pages-tool', path: '/delete-pages-tool');
  static AppRoute removeMetadataRoute=AppRoute(name: 'remove-metadata-tool', path: '/remove-metadata-tool');
  static AppRoute extractImagesRoute=AppRoute(name: 'extract-images-tool', path: '/extract-images-tool');
  static AppRoute sanitizePdfRoute=AppRoute(name: 'sanitize-pdf-tool', path: '/sanitize-pdf-tool');
  static AppRoute splitBySizeRoute=AppRoute(name: 'split-by-size-tool', path: '/split-by-size-tool');
  static AppRoute reversePagesRoute=AppRoute(name: 'reverse-pages-tool', path: '/reverse-pages-tool');
  static AppRoute mirrorPagesRoute=AppRoute(name: 'mirror-pages-tool', path: '/mirror-pages-tool');
  static AppRoute resizePageRoute=AppRoute(name: 'resize-page-tool', path: '/resize-page-tool');
  static AppRoute scalePdfRoute=AppRoute(name: 'scale-pdf-tool', path: '/scale-pdf-tool');
  static AppRoute insertPdfRoute=AppRoute(name: 'insert-pdf-tool', path: '/insert-pdf-tool');
  static AppRoute extractEmbeddedRoute=AppRoute(name: 'extract-embedded-tool', path: '/extract-embedded-tool');
  static AppRoute analyzePdfRoute=AppRoute(name: 'analyze-pdf-tool', path: '/analyze-pdf-tool');

  // Read-only inspectors — they report on a PDF rather than producing one.
  static AppRoute permissionInspectorRoute=AppRoute(name: 'permission-inspector-tool', path: '/permission-inspector-tool');
  static AppRoute securityScannerRoute=AppRoute(name: 'security-scanner-tool', path: '/security-scanner-tool');
  static AppRoute formInspectorRoute=AppRoute(name: 'form-inspector-tool', path: '/form-inspector-tool');
  static AppRoute structureInspectorRoute=AppRoute(name: 'structure-inspector-tool', path: '/structure-inspector-tool');
  static AppRoute objectExplorerRoute=AppRoute(name: 'object-explorer-tool', path: '/object-explorer-tool');
  static AppRoute pdfToJsonRoute=AppRoute(name: 'pdf-to-json-tool', path: '/pdf-to-json-tool');
  static AppRoute replacePagesRoute=AppRoute(name: 'replace-pages-tool', path: '/replace-pages-tool');
  static AppRoute extractFontsRoute=AppRoute(name: 'extract-fonts-tool', path: '/extract-fonts-tool');
  static AppRoute rotateImageRoute=AppRoute(name: 'rotate-image-tool', path: '/rotate-image-tool');
  static AppRoute flipImageRoute=AppRoute(name: 'flip-image-tool', path: '/flip-image-tool');
  static AppRoute addBorderRoute=AppRoute(name: 'add-border-tool', path: '/add-border-tool');
  static AppRoute pdfToJpgRoute=AppRoute(name: 'pdf-to-jpg-tool', path: '/pdf-to-jpg-tool');
  static AppRoute imageToPdfRoute=AppRoute(name: 'image-to-pdf-tool', path: '/image-to-pdf-tool');
  static AppRoute pageNumbersRoute=AppRoute(name: 'page-numbers-tool', path: '/page-numbers-tool');
  static AppRoute splitPdfRoute=AppRoute(name: 'split-pdf-tool', path: '/split-pdf-tool');
  static AppRoute unprotectPdfRoute=AppRoute(name: 'unprotect-pdf-tool', path: '/unprotect-pdf-tool');
  static AppRoute protectPdfRoute=AppRoute(name: 'protect-pdf-tool', path: '/protect-pdf-tool');
  static AppRoute rotatePdfRoute=AppRoute(name: 'rotate-pdf-tool', path: '/rotate-pdf-tool');
  static AppRoute compressPdfRoute=AppRoute(name: 'compress-pdf-tool', path: '/compress-pdf-tool');
  static AppRoute watermarkPdfRoute=AppRoute(name: 'watermark-pdf-tool', path: '/watermark-pdf-tool');
  static AppRoute extractTextRoute=AppRoute(name: 'extract-text-tool', path: '/extract-text-tool');
  static AppRoute grayscalePdfRoute=AppRoute(name: 'grayscale-pdf-tool', path: '/grayscale-pdf-tool');
  static AppRoute cropPdfRoute=AppRoute(name: 'crop-pdf-tool', path: '/crop-pdf-tool');
  static AppRoute pdfInfoRoute=AppRoute(name: 'pdf-info-tool', path: '/pdf-info-tool');
  static AppRoute editMetadataRoute=AppRoute(name: 'edit-metadata-tool', path: '/edit-metadata-tool');
  static AppRoute headerFooterRoute=AppRoute(name: 'header-footer-tool', path: '/header-footer-tool');
  static AppRoute repairPdfRoute=AppRoute(name: 'repair-pdf-tool', path: '/repair-pdf-tool');
  static AppRoute flattenPdfRoute=AppRoute(name: 'flatten-pdf-tool', path: '/flatten-pdf-tool');
  static AppRoute fillPdfFormRoute=AppRoute(name: 'fill-pdf-form-tool', path: '/fill-pdf-form-tool');
  static AppRoute addBlankPagesRoute=AppRoute(name: 'add-blank-pages-tool', path: '/add-blank-pages-tool');
  static AppRoute stampPdfRoute=AppRoute(name: 'stamp-pdf-tool', path: '/stamp-pdf-tool');
  static AppRoute qrStampPdfRoute=AppRoute(name: 'qr-stamp-pdf-tool', path: '/qr-stamp-pdf-tool');
  static AppRoute annotatePdfRoute=AppRoute(name: 'annotate-pdf-tool', path: '/annotate-pdf-tool');
  static AppRoute formPdfRoute=AppRoute(name: 'form-pdf-tool', path: '/form-pdf-tool');
  static AppRoute placeImageRoute=AppRoute(name: 'place-image-tool', path: '/place-image-tool');
  static AppRoute imageOverlayRoute=AppRoute(name: 'image-overlay-tool', path: '/image-overlay-tool');
  static AppRoute imageStudioRoute=AppRoute(name: 'image-studio', path: '/image-studio');
  static AppRoute pdfToWordRoute=AppRoute(name: 'pdf-to-word-tool', path: '/pdf-to-word-tool');
  static AppRoute pdfToExcelRoute=AppRoute(name: 'pdf-to-excel-tool', path: '/pdf-to-excel-tool');
  static AppRoute pdfToPptxRoute=AppRoute(name: 'pdf-to-pptx-tool', path: '/pdf-to-pptx-tool');
  static AppRoute signPdfRoute=AppRoute(name: 'sign-pdf-tool', path: '/sign-pdf-tool');
  static AppRoute removeBlankPagesRoute=AppRoute(name: 'remove-blank-pages-tool', path: '/remove-blank-pages-tool');
  static AppRoute optimizePdfRoute=AppRoute(name: 'optimize-pdf-tool', path: '/optimize-pdf-tool');
  static AppRoute nUpPdfRoute=AppRoute(name: 'n-up-pdf-tool', path: '/n-up-pdf-tool');

  static AppRoute redactPdfRoute=AppRoute(name: 'redact-pdf-tool', path: '/redact-pdf-tool');
  static AppRoute duplicatePagesRoute=AppRoute(name: 'duplicate-pages-tool', path: '/duplicate-pages-tool');
  static AppRoute bookmarksEditorRoute=AppRoute(name: 'bookmarks-editor', path: '/bookmarks-editor');
  static AppRoute pdfCompareRoute=AppRoute(name: 'pdf-compare', path: '/pdf-compare');

  static AppRoute driveRoute=AppRoute(name: 'google-drive', path: '/google-drive');
  static AppRoute cloudRoute=AppRoute(name: 'cloud', path: '/cloud');
  static AppRoute pdfFilePreviewRoute=AppRoute(name: 'pdf-file-preview', path: '/pdf-file-preview/:pdfFilePath');



  static AppRoute filesRoute=AppRoute(name: 'files', path: '/files');
  static AppRoute filesListingRoute=AppRoute(name: 'list', path: 'list');
  static AppRoute recentsRoute=AppRoute(name: 'recents', path: '/recents');
  static AppRoute resultsRoute=AppRoute(name: 'results', path: '/results');
  static AppRoute incomingFilesRoute=AppRoute(name: 'incoming-files', path: '/incoming-files');

  static AppRoute toolsRoute=AppRoute(name: 'tools', path: '/tools');

  static AppRoute scannerRoute=AppRoute(name: 'scanner', path: '/scanner');

  static AppRoute settingsRoute=AppRoute(name: 'setting', path: '/setting');
  static AppRoute creditsRoute=AppRoute(name: 'credits', path: '/credits');
  static AppRoute autofillProfileRoute=AppRoute(name: 'autofill-profile', path: '/autofill-profile');
  static AppRoute authRoute=AppRoute(name: 'auth', path: '/auth');
  static AppRoute accountRoute=AppRoute(name: 'account', path: '/account');


}