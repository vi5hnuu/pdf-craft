import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// Fills the PDF's existing form fields with [values] (by field name), drawing any
/// [signatures] into their fields, then flattens unless [flatten] is false.
class FillFlatten {
  final String? outFileName;
  final Map<String, String> values;
  final Map<String, Uint8List> signatures;
  final bool flatten;
  final MultipartFile file;

  FillFlatten({
    this.outFileName,
    required this.values,
    this.signatures = const {},
    this.flatten = true,
    required this.file,
  });

  Map<String, dynamic> toJson() => {
        'fill-flatten-info': MultipartFile.fromString(
          jsonEncode({
            if (outFileName != null) 'out_file_name': outFileName,
            'values': values,
            if (signatures.isNotEmpty)
              'signatures': {for (final e in signatures.entries) e.key: base64Encode(e.value)},
            'flatten': flatten,
          }),
          contentType: DioMediaType.parse('application/json'),
        ),
        'file': file,
      };
}
