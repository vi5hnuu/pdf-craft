import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_craft/services/forms/autofill_profile.dart';
import 'package:pdf_craft/services/forms/profile_matcher.dart';

void main() {
  ProfileField? f(String name, [String? tip]) => ProfileMatcher.match(name, tip)?.field;

  test('common field names map to profile details', () {
    expect(f('applicant_name'), ProfileField.fullName);
    expect(f('txtEmail'), ProfileField.email);
    expect(f('Mobile No'), ProfileField.phone);
    expect(f('dob'), ProfileField.dateOfBirth);
    expect(f('Date of Birth'), ProfileField.dateOfBirth);
    expect(f('pin_code'), ProfileField.pinCode);
    expect(f('city'), ProfileField.city);
    expect(f('पता'), ProfileField.address);
    expect(f('text_3', 'Your email'), ProfileField.email);
  });

  test('names of other people and near misses are left alone', () {
    expect(f('father_name'), isNull);
    expect(f('company name'), isNull);
    expect(f('shipping_method'), isNull);
    expect(f('hotel'), isNull);
    expect(f('text_1'), isNull);
  });

  test('first and last names take part of the full name', () {
    final profile = {ProfileField.fullName: 'Asha Rani Verma'};
    expect(ProfileMatcher.valueFor(ProfileMatcher.match('first_name')!, profile), 'Asha');
    expect(ProfileMatcher.valueFor(ProfileMatcher.match('surname')!, profile), 'Verma');
    expect(ProfileMatcher.valueFor(ProfileMatcher.match('name')!, profile), 'Asha Rani Verma');
  });

  test('labels about someone or something else are left alone', () {
    for (final label in [
      "Father's mobile", 'Company email', 'Guardian phone', 'Employer address', 'Middle name',
      'Emergency contact name', 'Address line 2', 'Place of birth', 'पिता का नाम', 'जन्म स्थान',
    ]) {
      expect(f(label), isNull, reason: label);
    }
    expect(f('उपनाम'), isNull);
    expect(f('Profile name'), ProfileField.fullName);
  });
}
