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

  Future<void> load() async {
    if (_loaded) return;
    final raw = await _storage.read(key: _key);
    if (raw != null) {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      _values = {
        for (final f in ProfileField.values)
          if (decoded[f.name] is String) f: decoded[f.name] as String,
      };
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> save(Map<ProfileField, String> values) async {
    _values = {
      for (final e in values.entries)
        if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
    };
    await _storage.write(
        key: _key, value: jsonEncode({for (final e in _values.entries) e.key.name: e.value}));
    notifyListeners();
  }

  Future<void> clear() async {
    _values = {};
    await _storage.delete(key: _key);
    notifyListeners();
  }
}
