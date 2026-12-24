import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The details people type into almost every form.
enum ProfileField { fullName, email, phone, dateOfBirth, address, city, state, pinCode }

/// The user's own details, kept on the device for filling forms in one tap.
///
/// Encrypted storage rather than preferences: an address and a date of birth together are
/// identity data. Nothing here ever leaves the phone except as values the user chose to put
/// into a form.
class AutofillProfile extends ChangeNotifier {
  static final AutofillProfile _instance = AutofillProfile._(
      const FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true)));
  factory AutofillProfile() => _instance;

  @visibleForTesting
  AutofillProfile.forTest(this._storage);

  AutofillProfile._(this._storage);

  static const _key = 'autofill_profile_v1';
  final FlutterSecureStorage _storage;
  Map<ProfileField, String> _values = {};
  bool _loaded = false;

  Map<ProfileField, String> get values => Map.unmodifiable(_values);

  bool get isEmpty => _values.values.every((v) => v.trim().isEmpty);

  /// Reads the saved profile. An unreadable entry (restored from a backup onto a new keystore,
  /// or corrupt) is dropped so the user can save a fresh one instead of being stuck.
  Future<void> load() async {
    if (_loaded) return;
    try {
      final raw = await _storage.read(key: _key);
      if (raw != null) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        _values = {
          for (final f in ProfileField.values)
            if (decoded[f.name] is String) f: decoded[f.name] as String,
        };
      }
    } catch (e) {
      debugPrint('AutofillProfile: dropping unreadable profile: $e');
      _values = {};
      await _storage.delete(key: _key).catchError((_) {});
    }
    _loaded = true;
    notifyListeners();
  }

  /// Saves [values]; false when the device refused the write, leaving the old profile in place.
  Future<bool> save(Map<ProfileField, String> values) async {
    final next = {
      for (final e in values.entries)
        if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
    };
    try {
      await _storage.write(
          key: _key, value: jsonEncode({for (final e in next.entries) e.key.name: e.value}));
    } catch (e) {
      debugPrint('AutofillProfile: save failed: $e');
      return false;
    }
    _values = next;
    notifyListeners();
    return true;
  }

  /// Deletes the profile; false when the device refused.
  Future<bool> clear() async {
    try {
      await _storage.delete(key: _key);
    } catch (e) {
      debugPrint('AutofillProfile: clear failed: $e');
      return false;
    }
    _values = {};
    notifyListeners();
    return true;
  }
}
