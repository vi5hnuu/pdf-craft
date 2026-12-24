class HttpStates{
  static const String mergePdf="MERGE_PDF";
  static const String reorderPdf="REORDER_PDF";
  // One key per *screen* that reaches the reorder endpoint, not one per endpoint. Sharing
  // reorderPdf across five screens let a newly opened one wipe another's in-flight state, and
  // let both consume the same result. See ReorderPdfEvent.stateKey.
  static const String deletePages="DELETE_PAGES_VIEW";
  static const String reversePages="REVERSE_PAGES_VIEW";
  static const String organizePages="ORGANIZE_PAGES_VIEW";
  static const String extractPages="EXTRACT_PAGES_VIEW";
  static const String splitPdf="SPLIT_PDF";
  static const String pdfToJpg="PDF_TO_JPG";
  static const String imageToPdf="IMAGE_TO_PDF";
  static const String scanToPdf="SCAN_TO_PDF_VIEW";
  static const String pageNumbers="PAGE_NUMBERS";
  static const String rotatePdf="ROTATE_PDF";
  static const String unprotectPdf="UNLOCK_PDF";
  static const String protectPdf="PROTECT_PDF";
  static const String compressPdf="COMPRESS_PDF";
  static const String watermarkPdf="WATERMARK_PDF";
  static const String extractText="EXTRACT_TEXT";
  static const String grayscalePdf="GRAYSCALE_PDF";
  static const String cropPdf="CROP_PDF";


  static const String getMetadata="GET_METADATA";
  static const String editMetadataLoad="EDIT_METADATA_LOAD";
  static const String editMetadata="EDIT_METADATA";
  static const String headerFooter="HEADER_FOOTER";
  static const String repairPdf="REPAIR_PDF";
  static const String flattenPdf="FLATTEN_PDF";
  static const String addBlankPages="ADD_BLANK_PAGES";
  static const String stampPdf="STAMP_PDF";
  static const String placeImage="PLACE_IMAGE";
  static const String imageStudio="IMAGE_STUDIO";
  static const String pdfToWord="PDF_TO_WORD";
  static const String pdfToExcel="PDF_TO_EXCEL";
  static const String pdfToPptx="PDF_TO_PPTX";

  static const String redactPdf="REDACT_PDF";
  static const String duplicatePages="DUPLICATE_PAGES";
  static const String createForm="CREATE_FORM";
  static const String removeMetadata="REMOVE_METADATA";
  static const String extractImages="EXTRACT_IMAGES";
  static const String sanitizePdf="SANITIZE_PDF";
  static const String splitBySize="SPLIT_BY_SIZE";
  static const String mirrorPdf="MIRROR_PDF";
  static const String resizePage="RESIZE_PAGE";
  static const String scalePdf="SCALE_PDF";
  static const String insertPdf="INSERT_PDF";
  static const String extractEmbedded="EXTRACT_EMBEDDED";
  static const String analyzePdf="ANALYZE_PDF";
  static const String replacePages="REPLACE_PAGES";
  static const String extractFonts="EXTRACT_FONTS";
  static const String rotateImage="ROTATE_IMAGE";
  static const String flipImage="FLIP_IMAGE";
  static const String borderImage="BORDER_IMAGE";
  static const String getFormFields="GET_FORM_FIELDS";

  // Read-only inspectors. Each keeps its own state key so two of them open at once do not
  // overwrite each other's report.
  static const String annotatePdf="ANNOTATE_PDF";

  static const String inspectPermissions="INSPECT_PERMISSIONS";
  static const String scanSecurity="SCAN_SECURITY";
  static const String inspectStructure="INSPECT_STRUCTURE";
  static const String exploreObjects="EXPLORE_OBJECTS";
  static const String pdfToJson="PDF_TO_JSON";
  static const String fillFlatten="FILL_FLATTEN";
  static const String fillFormFields="FILL_FORM_FIELDS";
  static const String formEditorFields="FORM_EDITOR_FIELDS";
  static const String detectFormFields="DETECT_FORM_FIELDS";
  static const String getBookmarks="GET_BOOKMARKS";
  static const String editBookmarks="EDIT_BOOKMARKS";
  static const String filterImage="FILTER_IMAGE";

  static const String removeBlankPages="REMOVE_BLANK_PAGES";
  static const String optimizePdf="OPTIMIZE_PDF";
  static const String nUpPdf="N_UP_PDF";

  static const String loadDirectoryFiles="LOAD_DIRECTORY_FILES";
  static const String moveFileTo="MOVE_FILE_TO";
  static const String deleteFile="DELETE_FILE";
}