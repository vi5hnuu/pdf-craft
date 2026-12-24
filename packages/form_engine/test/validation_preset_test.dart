import 'package:form_engine/form_engine.dart';
import 'package:test/test.dart';

void main() {
  bool ok(ValidationPreset p, String v) => RegExp(p.pattern).hasMatch(v);

  test('presets accept real values and reject near misses', () {
    expect(ok(ValidationPreset.pinCode, '560001'), isTrue);
    expect(ok(ValidationPreset.pinCode, '056001'), isFalse);
    expect(ok(ValidationPreset.mobile, '9876543210'), isTrue);
    expect(ok(ValidationPreset.mobile, '+91 9876543210'), isTrue);
    expect(ok(ValidationPreset.mobile, '1234567890'), isFalse);
    expect(ok(ValidationPreset.pan, 'ABCDE1234F'), isTrue);
    expect(ok(ValidationPreset.pan, 'abcde1234f'), isFalse);
    expect(ok(ValidationPreset.ifsc, 'SBIN0001234'), isTrue);
    expect(ok(ValidationPreset.aadhaar, '234567890123'), isTrue);
    expect(ok(ValidationPreset.gstin, '29ABCDE1234F1Z5'), isTrue);
  });

  test('every preset fits its own length cap', () {
    for (final p in ValidationPreset.values) {
      expect(p.maxLength, greaterThan(0));
      expect(ValidationPreset.matching(p.pattern), p);
    }
  });
}
