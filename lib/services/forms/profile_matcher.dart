import 'package:pdf_craft/services/forms/autofill_profile.dart';

/// What a form field asks for, worked out from its name and tooltip.
///
/// Field names are whatever the form's author typed — "applicant_name", "txtEmail", "Mobile No",
/// "पता" — so matching is by keyword over a normalised label, checking the most specific
/// meanings first ("pin code" before "code", "date of birth" before "date").
class ProfileMatch {
  final ProfileField field;

  /// For a name field that wants only part of the full name.
  final NamePart part;

  const ProfileMatch(this.field, [this.part = NamePart.whole]);
}

enum NamePart { whole, first, last }

abstract final class ProfileMatcher {
  /// Labels naming someone other than the user, or not a person at all.
  static const _notTheUser = [
    'father', 'mother', 'spouse', 'husband', 'wife', 'guardian', 'nominee', 'company', 'bank',
    'branch', 'business', 'employer', 'file', 'user name', 'username', 'reference', 'witness',
    'middle', 'emergency', 'alternate', 'office', 'line 2', 'place',
    'पिता', 'माता', 'पति', 'पत्नी', 'स्थान',
  ];

  static const _rules = <(ProfileMatch, List<String>)>[
    (ProfileMatch(ProfileField.email), ['email', 'e mail', 'ईमेल']),
    (ProfileMatch(ProfileField.pinCode), ['pin code', 'pincode', 'pin', 'zip', 'postal code', 'postcode', 'पिन']),
    (ProfileMatch(ProfileField.dateOfBirth), ['date of birth', 'birth date', 'dob', 'birthday', 'जन्म']),
    (ProfileMatch(ProfileField.phone), ['mobile', 'phone', 'contact no', 'contact number', 'tel', 'cell', 'मोबाइल', 'फ़ोन', 'फोन']),
    (ProfileMatch(ProfileField.city), ['city', 'town', 'district', 'शहर', 'ज़िला', 'जिला']),
    (ProfileMatch(ProfileField.state), ['state', 'province', 'राज्य']),
    (ProfileMatch(ProfileField.address), ['address', 'street', 'residence', 'पता']),
    (ProfileMatch(ProfileField.fullName, NamePart.first), ['first name', 'given name', 'fname']),
    (ProfileMatch(ProfileField.fullName, NamePart.last), ['last name', 'surname', 'family name', 'lname']),
    (ProfileMatch(ProfileField.fullName), ['full name', 'name', 'नाम']),
  ];

  /// The profile detail a field with this [name] and [tooltip] asks for, or null.
  static ProfileMatch? match(String name, [String? tooltip]) {
    final label = normalise('$name ${tooltip ?? ''}');
    if (label.isEmpty) return null;
    // "Father's mobile", "Company email", "Place of birth": about someone or something else.
    if (_notTheUser.any((w) => _containsWord(label, w))) return null;
    for (final (match, keywords) in _rules) {
      if (keywords.any((k) => _containsWord(label, k))) return match;
    }
    return null;
  }

  /// The value to fill for [match] from [profile], or null when the profile lacks it.
  static String? valueFor(ProfileMatch match, Map<ProfileField, String> profile) {
    final value = profile[match.field]?.trim();
    if (value == null || value.isEmpty) return null;
    if (match.field != ProfileField.fullName || match.part == NamePart.whole) return value;
    final parts = value.split(RegExp(r'\s+'));
    if (match.part == NamePart.first) return parts.first;
    return parts.length > 1 ? parts.last : null;
  }

  /// Lower case, camelCase split, separators to spaces.
  static String normalise(String raw) => raw
      .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .toLowerCase()
      .replaceAll(RegExp(r"[_\-.:/#()\[\]'’]+"), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Keyword match on word boundaries, so "pin" does not match "shipping", "tel" does not match
  /// "hotel" and "नाम" does not match "उपनाम". Dart's \b is ASCII-only, so boundaries are spaces.
  static bool _containsWord(String label, String keyword) =>
      RegExp('(^| )${RegExp.escape(keyword)}( |\$|[0-9])').hasMatch(label);
}
