import 'dart:typed_data';
import 'dart:ui' as ui;

/// Keeps a picked image within what the server accepts for an inline image.
///
/// Images inside a request are capped by bytes and by pixel size. A phone photo is often over
/// both, so it is scaled down until it fits; an image already within limits is sent untouched,
/// which keeps a small JPEG small (re-encoding is PNG only).
abstract final class ImageFit {
  /// Limits for a signature drawn into a form field.
  static const signature = (maxSide: 1200, maxBytes: 480 * 1024);

  /// Limits for an image placed on a page by Annotate.
  static const pageImage = (maxSide: 2400, maxBytes: 6 * 1024 * 1024);

  /// [bytes] as-is when within [limits], otherwise scaled down until it is. Null when the bytes
  /// are not a readable image.
  static Future<Uint8List?> within(Uint8List bytes, ({int maxSide, int maxBytes}) limits) async {
    final ui.ImageDescriptor descriptor;
    try {
      descriptor = await ui.ImageDescriptor.encoded(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      return null;
    }
    try {
      final longest = descriptor.width > descriptor.height ? descriptor.width : descriptor.height;
      if (longest <= limits.maxSide && bytes.length <= limits.maxBytes) return bytes;
      var side = longest < limits.maxSide ? longest : limits.maxSide;
      while (side >= 64) {
        final png = await _encode(descriptor, side, longest);
        if (png != null && png.length <= limits.maxBytes) return png;
        side = (side * 0.7).round();
      }
      return null;
    } finally {
      descriptor.dispose();
    }
  }

  static Future<Uint8List?> _encode(ui.ImageDescriptor d, int side, int longest) async {
    final scale = side / longest;
    final codec = await d.instantiateCodec(
        targetWidth: (d.width * scale).round(), targetHeight: (d.height * scale).round());
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    codec.dispose();
    return data?.buffer.asUint8List();
  }
}
