import 'dart:convert';

import 'package:dio/dio.dart';

/// A JSON request part that can carry image bytes (signatures, image marks).
///
/// Sent with a filename so the server treats it as an uploaded part, bounded by the multipart
/// size limit. Without one Tomcat reads it as a plain form field, which is capped at 2 MB, and a
/// request with a photo in it was refused.
MultipartFile jsonFilePart(Object json) => MultipartFile.fromString(
      jsonEncode(json),
      filename: 'info.json',
      contentType: DioMediaType.parse('application/json'),
    );
