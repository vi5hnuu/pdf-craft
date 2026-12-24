/// Common identity and contact formats a text field can be held to.
///
/// Authors of Indian forms ask for these constantly, and a hand-written regular expression is
/// the part of the inspector almost nobody can use. Each preset is just a pattern and a length,
/// so it lands in the PDF through the existing validation script with nothing new on the wire.
enum ValidationPreset {
  pinCode(r'^[1-9][0-9]{5}$', 6, digitsOnly: true),
  mobile(r'^(\+91[\s-]?)?[6-9][0-9]{9}$', 14),
  pan(r'^[A-Z]{5}[0-9]{4}[A-Z]$', 10),
  ifsc(r'^[A-Z]{4}0[A-Z0-9]{6}$', 11),
  aadhaar(r'^[2-9][0-9]{11}$', 12, digitsOnly: true),
  gstin(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$', 15);

  const ValidationPreset(this.pattern, this.maxLength, {this.digitsOnly = false});

  final String pattern;
  final int maxLength;

  /// Whether a filler only ever types digits, so a numeric keyboard fits.
  final bool digitsOnly;

  /// The preset a field's pattern came from, if any.
  static ValidationPreset? matching(String? pattern) {
    for (final p in values) {
      if (p.pattern == pattern) return p;
    }
    return null;
  }
}
