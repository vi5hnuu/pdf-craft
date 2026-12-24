import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:pdf_craft/singletons/logger_singleton.dart';

/// Google's User Messaging Platform consent, which AdMob requires before serving ads in the
/// EEA, UK and Switzerland (and uses for US state privacy laws).
///
/// Without it, AdMob serves those users few or no ads at all. The consent message itself is
/// configured in AdMob → Privacy & messaging; this class only asks for it and reports the result.
class AdConsentService extends ChangeNotifier {
  static final AdConsentService _instance = AdConsentService._();
  AdConsentService._();
  factory AdConsentService() => _instance;

  bool _privacyOptionsRequired = false;

  /// Whether Settings must offer a way to change the consent choice (a UMP requirement in
  /// regions where the form was shown).
  bool get privacyOptionsRequired => _privacyOptionsRequired;

  /// Updates consent info and shows the form if this user has not answered it yet.
  ///
  /// Completes when ads may be requested or it is clear they may not; never throws. A failure to
  /// reach Google falls back to whatever the previous session's consent allowed.
  Future<bool> gather() async {
    final done = Completer<void>();
    ConsentInformation.instance.requestConsentInfoUpdate(
      ConsentRequestParameters(),
      () => ConsentForm.loadAndShowConsentFormIfRequired((error) {
        if (error != null) LoggerSingleton().logger.w('Consent form: ${error.message}');
        done.complete();
      }),
      (error) {
        LoggerSingleton().logger.w('Consent info update failed: ${error.message}');
        done.complete();
      },
    );
    await done.future;
    await _refreshPrivacyOptions();
    return canRequestAds();
  }

  Future<bool> canRequestAds() async {
    try {
      return await ConsentInformation.instance.canRequestAds();
    } catch (_) {
      return false;
    }
  }

  /// Opens the form that lets a user change their choice; shown from Settings.
  Future<void> showPrivacyOptions() async {
    await ConsentForm.showPrivacyOptionsForm((error) {
      if (error != null) LoggerSingleton().logger.w('Privacy options form: ${error.message}');
    });
    await _refreshPrivacyOptions();
  }

  Future<void> _refreshPrivacyOptions() async {
    try {
      final status = await ConsentInformation.instance.getPrivacyOptionsRequirementStatus();
      final required = status == PrivacyOptionsRequirementStatus.required;
      if (required != _privacyOptionsRequired) {
        _privacyOptionsRequired = required;
        notifyListeners();
      }
    } catch (_) {}
  }
}
