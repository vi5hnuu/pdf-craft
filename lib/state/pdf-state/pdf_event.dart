part of 'pdf_bloc.dart';

@immutable
abstract class PdfEvent {
  final CancelToken? cancelToken;
  const PdfEvent({this.cancelToken});
}

/// Clears the given [HttpStates] keys back to "idle" so a freshly opened tool
/// screen never reacts to a previous run's leftover done/error state (which
/// could otherwise trigger a phantom navigation or snackbar). Dispatched from
/// [ToolViewMixin]/tool initState before kicking off a new operation.
class ResetHttpStateEvent extends PdfEvent {
  final List<String> keys;
  const ResetHttpStateEvent({required this.keys});
}



class MergePdfEvent extends PdfEvent{
  final MergePdf mergePdf;
  const MergePdfEvent({required this.mergePdf, super.cancelToken});
}

class ReorderPdfEvent extends PdfEvent{
  final ReorderPdf reorderPdf;

  /// Which [HttpStates] key this run reports under.
  ///
  /// Five screens reach the reorder endpoint — delete, reverse, organize, extract-pages and
  /// the split range picker — and they all shared one key. That gave two real races whenever
  /// one was open beneath another, which is exactly what "use in another tool" produces: a
  /// newly mounted screen's resetToolState wiped the other's in-flight `loading`, taking its
  /// overlay and Cancel button away while the request carried on and the credit was still
  /// spent; and once both had dispatched, both consumed the single result — two previews
  /// pushed, two snackbars, two interstitials, two balance refreshes.
  ///
  /// Same shape as [InspectPdfEvent.stateKey]. Defaults to the shared key, so a caller that
  /// does not care is unaffected.
  final String stateKey;

  const ReorderPdfEvent({
    required this.reorderPdf,
    this.stateKey = HttpStates.reorderPdf,
    super.cancelToken,
  });
}

class SplitPdfEvent extends PdfEvent{
  final SplitPdf splitPdf;
  const SplitPdfEvent({required this.splitPdf, super.cancelToken});
}

class PdfToJpgEvent extends PdfEvent{
  final PdfToJpg pdfToJpg;
  const PdfToJpgEvent({required this.pdfToJpg, super.cancelToken});
}

class ImageToPdfEvent extends PdfEvent{
  final ImageToPdf imageToPdf;

  /// The Scanner tab merges scans through this endpoint too; its own key keeps it from
  /// consuming (or resetting) an Image to PDF run, as [ReorderPdfEvent.stateKey] does.
  final String stateKey;

  const ImageToPdfEvent({
    required this.imageToPdf,
    this.stateKey = HttpStates.imageToPdf,
    super.cancelToken,
  });
}

class PageNumbersEvent extends PdfEvent{
  final PageNumbers pageNumber;
  const PageNumbersEvent({required this.pageNumber, super.cancelToken});
}

class RotatePdfEvent extends PdfEvent{
  final RotatePdf rotatePdf;
  const RotatePdfEvent({required this.rotatePdf, super.cancelToken});
}

class UnprotectPdfEvent extends PdfEvent{
  final UnProtectPdf unlockPdf;
  const UnprotectPdfEvent({required this.unlockPdf, super.cancelToken});
}

class ProtectPdfEvent extends PdfEvent{
  final ProtectPdf protectPdf;
  const ProtectPdfEvent({required this.protectPdf, CancelToken? cancelToken});
}

class CompressPdfEvent extends PdfEvent{
  final CompressPdf compressPdf;
  const CompressPdfEvent({required this.compressPdf, super.cancelToken});
}

class WatermarkPdfEvent extends PdfEvent{
  final WatermarkPdf watermarkPdf;
  const WatermarkPdfEvent({required this.watermarkPdf, super.cancelToken});
}

class ExtractTextEvent extends PdfEvent{
  final ExtractText extractText;
  const ExtractTextEvent({required this.extractText, super.cancelToken});
}

class GrayscalePdfEvent extends PdfEvent{
  final GrayscalePdf grayscalePdf;
  const GrayscalePdfEvent({required this.grayscalePdf, super.cancelToken});
}

class CropPdfEvent extends PdfEvent{
  final CropPdf cropPdf;
  const CropPdfEvent({required this.cropPdf, super.cancelToken});
}

class GetMetadataEvent extends PdfEvent {
  final GetMetadata getMetadata;

  /// Which screen's request state this run reports into.
  final String stateKey;
  const GetMetadataEvent({
    required this.getMetadata,
    this.stateKey = HttpStates.getMetadata,
    super.cancelToken,
  });
}

class EditMetadataEvent extends PdfEvent {
  final EditMetadata editMetadata;
  const EditMetadataEvent({required this.editMetadata, super.cancelToken});
}

class HeaderFooterEvent extends PdfEvent {
  final HeaderFooter headerFooter;
  const HeaderFooterEvent({required this.headerFooter, super.cancelToken});
}

class RepairPdfEvent extends PdfEvent {
  final RepairPdf repairPdf;
  const RepairPdfEvent({required this.repairPdf, super.cancelToken});
}

class FlattenPdfEvent extends PdfEvent {
  final FlattenPdf flattenPdf;
  const FlattenPdfEvent({required this.flattenPdf, super.cancelToken});
}

class AddBlankPagesEvent extends PdfEvent {
  final AddBlankPages addBlankPages;
  const AddBlankPagesEvent({required this.addBlankPages, super.cancelToken});
}

class StampPdfEvent extends PdfEvent {
  final StampPdf stampPdf;
  const StampPdfEvent({required this.stampPdf, super.cancelToken});
}

class PlaceImageEvent extends PdfEvent {
  final PlaceImage placeImage;
  const PlaceImageEvent({required this.placeImage, super.cancelToken});
}

class CompressImageEvent extends PdfEvent {
  final CompressImage compressImage;
  const CompressImageEvent({required this.compressImage, super.cancelToken});
}

class ConvertToJpgEvent extends PdfEvent {
  final ConvertToJpg convertToJpg;
  const ConvertToJpgEvent({required this.convertToJpg, super.cancelToken});
}

class ConvertFromJpgEvent extends PdfEvent {
  final ConvertFromJpg convertFromJpg;
  const ConvertFromJpgEvent({required this.convertFromJpg, super.cancelToken});
}

class ResizeImageEvent extends PdfEvent {
  final ResizeImage resizeImage;
  const ResizeImageEvent({required this.resizeImage, super.cancelToken});
}

class RotateImageEvent extends PdfEvent {
  final RotateImage rotateImage;
  const RotateImageEvent({required this.rotateImage, super.cancelToken});
}

class FlipImageEvent extends PdfEvent {
  final FlipImage flipImage;
  const FlipImageEvent({required this.flipImage, super.cancelToken});
}

class BorderImageEvent extends PdfEvent {
  final BorderImage borderImage;
  const BorderImageEvent({required this.borderImage, super.cancelToken});
}

class GetFormFieldsEvent extends PdfEvent {
  final GetFormFields getFormFields;

  /// Which screen's request state this run reports into; each screen listens to its own.
  final String stateKey;
  const GetFormFieldsEvent({
    required this.getFormFields,
    this.stateKey = HttpStates.getFormFields,
    super.cancelToken,
  });
}

/// Asks the server where a printed form expects answers.
class DetectFormFieldsEvent extends PdfEvent {
  final GetFormFields file;
  const DetectFormFieldsEvent({required this.file, super.cancelToken});
}

class FillFlattenEvent extends PdfEvent {
  final FillFlatten fillFlatten;
  const FillFlattenEvent({required this.fillFlatten, super.cancelToken});
}

class PdfToOfficeEvent extends PdfEvent {
  final PdfToOffice pdfToOffice;
  const PdfToOfficeEvent({required this.pdfToOffice, super.cancelToken});
}

class RedactPdfEvent extends PdfEvent {
  final RedactPdf redactPdf;
  const RedactPdfEvent({required this.redactPdf, super.cancelToken});
}

class DuplicatePagesEvent extends PdfEvent {
  final DuplicatePages duplicatePages;
  const DuplicatePagesEvent({required this.duplicatePages, super.cancelToken});
}

class GetBookmarksEvent extends PdfEvent {
  final GetBookmarks getBookmarks;
  const GetBookmarksEvent({required this.getBookmarks, super.cancelToken});
}

class EditBookmarksEvent extends PdfEvent {
  final EditBookmarks editBookmarks;
  const EditBookmarksEvent({required this.editBookmarks, super.cancelToken});
}

class CreateFormEvent extends PdfEvent {
  final CreateForm createForm;
  const CreateFormEvent({required this.createForm, super.cancelToken});
}

class RemoveMetadataEvent extends PdfEvent {
  final RemoveMetadata removeMetadata;
  const RemoveMetadataEvent({required this.removeMetadata, super.cancelToken});
}

class ExtractImagesEvent extends PdfEvent {
  final ExtractImages extractImages;
  const ExtractImagesEvent({required this.extractImages, super.cancelToken});
}

class SanitizePdfEvent extends PdfEvent {
  final SanitizePdf sanitizePdf;
  const SanitizePdfEvent({required this.sanitizePdf, super.cancelToken});
}

class SplitBySizeEvent extends PdfEvent {
  final SplitBySize splitBySize;
  const SplitBySizeEvent({required this.splitBySize, super.cancelToken});
}

class MirrorPdfEvent extends PdfEvent {
  final MirrorPdf mirrorPdf;
  const MirrorPdfEvent({required this.mirrorPdf, super.cancelToken});
}

class ResizePageEvent extends PdfEvent {
  final ResizePage resizePage;
  const ResizePageEvent({required this.resizePage, super.cancelToken});
}

class ScalePdfEvent extends PdfEvent {
  final ScalePdf scalePdf;
  const ScalePdfEvent({required this.scalePdf, super.cancelToken});
}

class InsertPdfEvent extends PdfEvent {
  final InsertPdf insertPdf;
  const InsertPdfEvent({required this.insertPdf, super.cancelToken});
}

class ExtractEmbeddedFilesEvent extends PdfEvent {
  final ExtractEmbeddedFiles extractEmbeddedFiles;
  const ExtractEmbeddedFilesEvent({required this.extractEmbeddedFiles, super.cancelToken});
}

class AnnotatePdfEvent extends PdfEvent {
  final AnnotatePdf annotatePdf;
  const AnnotatePdfEvent({required this.annotatePdf, super.cancelToken});
}

class AnalyzePdfEvent extends PdfEvent {
  final AnalyzePdf analyzePdf;
  const AnalyzePdfEvent({required this.analyzePdf, super.cancelToken});
}

/// Runs one of the read-only inspectors.
///
/// Parameterised by [url] and [stateKey] rather than split into six near-identical events: the
/// bloc's handling is the same for all of them — post, store the JSON, report the error.
class InspectPdfEvent extends PdfEvent {
  final InspectPdf inspect;
  final String url;
  final String stateKey;
  const InspectPdfEvent({
    required this.inspect,
    required this.url,
    required this.stateKey,
    super.cancelToken,
  });
}

class ReplacePagesEvent extends PdfEvent {
  final ReplacePages replacePages;
  const ReplacePagesEvent({required this.replacePages, super.cancelToken});
}

class ExtractFontsEvent extends PdfEvent {
  final ExtractFonts extractFonts;
  const ExtractFontsEvent({required this.extractFonts, super.cancelToken});
}

class FilterImageEvent extends PdfEvent {
  final FilterImage filterImage;
  const FilterImageEvent({required this.filterImage, super.cancelToken});
}

class RemoveBlankPagesEvent extends PdfEvent {
  final RemoveBlankPages removeBlankPages;
  const RemoveBlankPagesEvent({required this.removeBlankPages, super.cancelToken});
}

class OptimizePdfEvent extends PdfEvent {
  final OptimizePdf optimizePdf;
  const OptimizePdfEvent({required this.optimizePdf, super.cancelToken});
}

class NUpPdfEvent extends PdfEvent {
  final NUp nUp;
  const NUpPdfEvent({required this.nUp, super.cancelToken});
}