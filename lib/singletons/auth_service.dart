import 'package:pdf_craft/singletons/credit_service.dart';
import 'dart:async';
import 'package:pdf_craft/singletons/crash_reporter.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:pdf_craft/services/cloud/google_drive_service.dart';
import 'package:pdf_craft/singletons/google_account.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/models/auth/auth_user.dart';
import 'package:pdf_craft/services/auth/auth_api.dart';
import 'package:pdf_craft/services/auth/token_storage.dart';
import 'package:pdf_craft/singletons/full_screen_ad_policy.dart';
import 'package:pdf_craft/singletons/pro_service.dart';
import 'package:pdf_craft/singletons/signature_store.dart';
import 'package:pdf_craft/singletons/logger_singleton.dart';

/// Owns the app's authentication state and tokens.
///
/// The app is guest-first: [bootstrap] silently creates an anonymous account on first
/// launch so every product request has a valid token. Users can later [login],
/// [register] or [signInWithGoogle] to a full account. The shared Dio interceptor reads
/// [accessTokenSync] and calls [refreshAccessToken] on a 401.
class AuthService extends ChangeNotifier {
  static final AuthService _instance = AuthService._();
  AuthService._();
  factory AuthService() => _instance;

  final AuthApi _api = AuthApi();
  final TokenStorage _storage = TokenStorage();

  AuthUser? _user;
  String? _accessToken; // in-memory copy for the sync interceptor read
  Future<_RefreshOutcome>? _inFlightRefresh; // single-flight guard
  Future<void>? _bootstrapping; // single-flight guard for bootstrap()
  bool _sessionExpired = false; // a full account's session just expired

  AuthUser? get user => _user;
  bool get isGuest => _user?.isGuest ?? true;
  bool get isSignedInFull => _user != null && !_user!.isGuest;
  String? get accessTokenSync => _accessToken;

  /// True when a signed-in (full) account's session expired and the app fell back to a
  /// guest. A top-level watcher surfaces a "sign in again / continue as guest" prompt.
  bool get sessionExpired => _sessionExpired;

  /// Dismisses the session-expired signal (after the user has chosen how to proceed).
  void acknowledgeSessionExpired() {
    if (_sessionExpired) {
      _sessionExpired = false;
      notifyListeners();
    }
  }

  /// Loads persisted tokens + the real stored profile, or creates a guest session if
  /// none exist. Never fabricates account state — a restored guest stays a guest until
  /// the server says otherwise (hydration below just refreshes it).
  ///
  /// Not awaited before the first frame (it used to be, and a slow or unreachable auth server
  /// kept the app on a blank launch screen until the 20s connect timeout). Single-flighted so
  /// [ensureSession] can wait for it instead of racing it.
  Future<void> bootstrap() => _bootstrapping ??= _bootstrap();

  Future<void> _bootstrap() async {
    _accessToken = await _storage.accessToken;
    if (_accessToken == null) {
      // Through the single-flighted refresh (it creates a guest when there is no refresh token),
      // so a request that asks for a session at the same moment shares this call rather than
      // creating a second guest account.
      await refreshAccessToken();
      return;
    }
    // Restore the real stored profile (if any) so we never guess account state.
    final storedUser = await _storage.userJson;
    if (storedUser != null) {
      try {
        _user = AuthUser.fromJson((jsonDecode(storedUser) as Map).cast<String, dynamic>());
      } catch (_) {/* corrupt — will be refreshed below */}
    }
    notifyListeners();
    // Refresh (or, if there was no stored profile, fetch) the real profile from the server.
    unawaited(_hydrateUser());
  }

  /// Guarantees a usable access token exists, creating a guest session (or restoring
  /// from a stored refresh token) if needed. Safe to call repeatedly and concurrently —
  /// the underlying refresh is single-flighted. Used by the Dio interceptor so a request
  /// never goes out token-less on a cold start.
  Future<String?> ensureSession() async {
    // Let a still-running bootstrap finish first (it may be restoring a stored token), so an
    // early request doesn't trigger a needless refresh or a duplicate guest.
    final bootstrapping = _bootstrapping;
    if (bootstrapping != null) {
      try {
        await bootstrapping;
      } catch (_) {/* offline at launch — fall through and try again below */}
    }
    if (_accessToken != null) return _accessToken;
    return refreshAccessToken();
  }

  /// Fetches the real profile from /me and updates [user]; best-effort.
  Future<void> _hydrateUser() async {
    final token = _accessToken;
    if (token == null) return;
    try {
      await _setUser(AuthUser.fromJson(await _api.getMe(token)));
    } on AuthException catch (e) {
      if (e.statusCode == 401) {
        final refreshed = await refreshAccessToken();
        if (refreshed != null) {
          try {
            await _setUser(AuthUser.fromJson(await _api.getMe(refreshed)));
          } catch (_) {/* keep stored profile */}
        }
      }
    } catch (_) {/* keep stored profile */}
  }

  /// Sets the current user, persists it, and notifies listeners.
  Future<void> _setUser(AuthUser user) async {
    // Account id only — never the email — so a crash can be correlated without
    // identifying the person.
    unawaited(CrashReporter().setUser(user.id));
    _user = user;
    await _storage.saveUser(jsonEncode(user.toJson()));
    notifyListeners();
  }

  Future<void> _createGuest() async {
    await _dropPerAccountState();
    final data = await _api.createGuest();
    await _applyTokens(data);
  }

  /// Forgets everything held for the account being left behind.
  ///
  /// One place, because the paths that change identity do not agree on which of them to call.
  /// _resetToGuest cleared the entitlement and the signature, and the two _createGuest calls
  /// inside _doRefresh bypassed it entirely — so a session that ended with a rejected refresh
  /// handed the next identity the previous one's ad-free entitlement and their handwritten
  /// signature. Nothing anywhere cleared the credit balance, which is why a brand-new guest
  /// could be shown the credits of the account it had just replaced.
  Future<void> _dropPerAccountState() async {
    await ProService().clear();
    await SignatureStore().clear();
    CreditService().clearForIdentityChange();
  }

  // ── Full-account flows ────────────────────────────────────────────────────────

  Future<void> login(String identifier, String password) async {
    final data = await _api.login(identifier, password);
    await _applyTokens(data);
  }

  /// Returns the server message (account created, verify e-mail).
  Future<String> register({
    required String email,
    required String password,
    String? firstName,
    String? lastName,
    String? username,
  }) =>
      _api.register(
          email: email, password: password,
          firstName: firstName, lastName: lastName, username: username);

  /// Signs in with Google.
  ///
  /// [forcePicker] is for an explicit "use a different account": it clears the app's Google
  /// session first, which is also how any connected Drive session gets dropped. That is
  /// correct when somebody is deliberately switching account and wrong as a side effect of an
  /// ordinary login, which is why it is a parameter and not the default — see [GoogleAccount].
  Future<void> signInWithGoogle({bool forcePicker = false}) async {
    // The account picker is a separate activity; returning from it must not trigger an ad.
    final GoogleSignInAccount? account;
    try {
      account = await FullScreenAdPolicy()
          .runExternal(() => GoogleAccount().signIn(forcePicker: forcePicker));
    } on PlatformException catch (e) {
      // Play services reports a misconfigured project as a bare status code. Untranslated, it
      // surfaced as "Google sign-in failed." and said nothing about the actual cause, which is
      // always a registration problem rather than anything the user did.
      throw AuthException(switch (e.code) {
        // DEVELOPER_ERROR (10): no OAuth client in the Google Cloud project matches this
        // package name and signing certificate. Debug, upload and Play App Signing keys each
        // need their own SHA-1 registered.
        'sign_in_failed' when e.message?.contains('10') == true =>
          L10n.current.authGoogleNotRegistered,
        'sign_in_required' || 'network_error' => L10n.current.errUnreachable,
        _ => L10n.current.authGoogleFailed,
      });
    }
    if (account == null) throw AuthException(L10n.current.authGoogleCancelled);
    final auth = await account.authentication;
    final idToken = auth.idToken;
    if (idToken == null) throw AuthException(L10n.current.authGoogleNoCreds);
    final data = await _api.googleLogin(idToken);
    await _applyTokens(data);
  }

  /// Upgrades the current guest into a full account, preserving the userId (and thus
  /// the credit balance). The existing tokens stay valid; the user should verify e-mail.
  /// Returns the server-facing next step message.
  Future<String> convertGuest({
    required String email,
    required String password,
    String? firstName,
    String? lastName,
  }) async {
    // Ensure a (guest) session exists to convert. If launch happened offline the guest
    // may not have been created yet — establish one now rather than failing outright.
    final token = _accessToken ?? await ensureSession();
    if (token == null) {
      throw AuthException(L10n.current.errUnreachable);
    }
    final data = await _api.convert(token,
        email: email, password: password, firstName: firstName, lastName: lastName);
    await _setUser(AuthUser.fromJson(data));
    return L10n.current.authVerifyEmailSent;
  }

  Future<String> forgotPassword(String email) => _api.forgotPassword(email);

  Future<String> reVerify(String email) => _api.reVerify(email);

  /// Re-fetches the profile from the server (e.g. to pick up a just-completed e-mail
  /// verification). Returns true once the account is verified/enabled.
  Future<bool> refreshProfile() async {
    await _hydrateUser();
    return _user?.enabled ?? false;
  }

  /// Updates the display name (and persists the refreshed profile).
  Future<void> updateProfile({String? firstName, String? lastName}) async {
    final token = _accessToken ?? await ensureSession();
    if (token == null) {
      throw AuthException(L10n.current.errUnreachable);
    }
    await _setUser(AuthUser.fromJson(
        await _api.updateProfile(token, firstName: firstName, lastName: lastName)));
  }

  /// Changes the password of a full (LOCAL) account.
  Future<void> changePassword(String oldPassword, String newPassword) async {
    final token = _accessToken ?? await ensureSession();
    if (token == null) {
      throw AuthException(L10n.current.errUnreachable);
    }
    await _api.changePassword(token, oldPassword, newPassword);
    // The server revokes every session (incl. this one's refresh token) on a password
    // change. Re-establish a fresh session with the new password so the user isn't
    // silently dropped to a guest when the current access token expires.
    final email = _user?.email;
    if (email != null) {
      try {
        await login(email, newPassword);
      } catch (_) {/* non-fatal — they can sign in manually with the new password */}
    }
  }

  /// Permanently deletes the account, then drops back to a fresh guest session.
  ///
  /// Throws [AuthException] when the server did not confirm the deletion. Failures used to be
  /// swallowed (and with no token the call was skipped entirely) while the app still said
  /// "Account deleted" — the account lived on, which a deletion request must never do.
  Future<void> deleteAccount() async {
    // Only ever this account's own token. A plain refresh falls back to a new guest when the
    // session has expired, and deleting with that token deleted the throwaway guest while the
    // real account lived on behind an "Account deleted" message.
    final token = _accessToken ?? await refreshForSameIdentity();
    if (token == null) throw AuthException(L10n.current.accountDeleteFailed, 401);
    try {
      await _api.deleteAccount(token);
    } on AuthException catch (e) {
      if (e.statusCode != 401) rethrow;
      final refreshed = await refreshForSameIdentity();
      if (refreshed == null) throw AuthException(L10n.current.accountDeleteFailed, 401);
      await _api.deleteAccount(refreshed);
    }
    await GoogleAccount().signOut();
    await GoogleDriveService().forgetSession();
    await _resetToGuest();
  }

  /// Signs out to a fresh guest session so the app stays usable.
  Future<void> logout() async {
    final refresh = await _storage.refreshToken;
    if (refresh != null) await _api.logout(refresh);
    // Sign out of Google too, or the app's own sign-out is a half measure: the cached Google
    // account survives it, so "Continue with Google" immediately signs the same person back in
    // without asking — which on a shared device hands the next person the previous account.
    // This is app-wide and therefore drops any Drive session as well, which is what signing
    // out should do.
    await GoogleAccount().signOut();
    await GoogleDriveService().forgetSession();
    await _resetToGuest();
  }

  /// Clears local session state (reflecting it immediately) then re-establishes a guest
  /// session. Resilient to being offline — a session is re-obtained lazily on the next
  /// request via [ensureSession].
  Future<void> _resetToGuest() async {
    await _storage.clear();
    _accessToken = null;
    _user = null;
    // Per-account state is dropped by _createGuest below, which every path that changes
    // identity goes through — including the two inside _doRefresh that do not come past here.
    notifyListeners();
    try {
      await _createGuest();
    } catch (_) {/* lazily re-established later */}
  }

  // ── Token refresh (called by the Dio interceptor on 401) ───────────────────────

  /// Any usable access token, single-flighted so concurrent 401s share one call.
  ///
  /// Creates a guest session when the stored one is gone, so becoming a guest counts as
  /// success here. That is what session bootstrap wants; a caller about to **retry** a
  /// request must use [refreshForSameIdentity] instead.
  Future<String?> refreshAccessToken() async => (await _sharedRefresh()).token;

  /// A token for the identity the caller already had, or null if it could not be kept.
  ///
  /// Returns null when a signed-in account's session was lost, and when the refresh could not
  /// be completed at all. Replaying a request as a different *account* runs paid work as
  /// somebody the user never signed in as, and the server's idempotency key is
  /// (userId, idempotencyKey), so the replay is charged again rather than deduplicated.
  ///
  /// One guest becoming another is not that, and does retry: the user was anonymous either way,
  /// and refusing it would fail requests that used to succeed — a guest whose stored refresh
  /// token has gone is the ordinary case, not an edge one.
  Future<String?> refreshForSameIdentity() async {
    final outcome = await _sharedRefresh();
    return outcome.sameIdentity ? outcome.token : null;
  }

  Future<_RefreshOutcome> _sharedRefresh() {
    return _inFlightRefresh ??= _doRefresh().whenComplete(() => _inFlightRefresh = null);
  }

  Future<_RefreshOutcome> _doRefresh() async {
    // Remember whether a *full* account is at stake, before anything overwrites _user.
    //
    // This is what "same identity" turns on, rather than whether the user id changed. Becoming
    // a different guest crosses no account boundary the user could notice: they were anonymous
    // before and are anonymous now, and the retry it allows is what used to happen. Losing a
    // signed-in account is the case that must never be replayed — that is the one where the
    // request would run, and be charged, as somebody the user never signed in as.
    final wasFull = _user != null && !_user!.isGuest;

    final refresh = await _storage.refreshToken;
    if (refresh == null) {
      await _createGuest();
      return _RefreshOutcome(_accessToken, sameIdentity: !wasFull);
    }
    try {
      final data = await _api.refresh(refresh);
      await _applyTokens(data);
      return _RefreshOutcome(_accessToken, sameIdentity: true);
    } on AuthException catch (e) {
      if (e.statusCode != 401 && e.statusCode != 403) {
        return _keepSession(e);
      }
      LoggerSingleton().logger.w('Refresh token rejected, falling back to guest: $e');
      await _storage.clear();
      await _createGuest(); // keep the app usable
      // A real account just lost its session — flag it so the UI can offer to sign in
      // again (rather than silently leaving them as a guest).
      if (wasFull) {
        _sessionExpired = true;
        notifyListeners();
      }
      return _RefreshOutcome(_accessToken, sameIdentity: !wasFull);
    } catch (e) {
      // Anything that is not the server rejecting the token — a malformed response, say — is
      // treated as transient for the same reason.
      return _keepSession(e);
    }
  }

  /// Leaves the stored session untouched after a refresh that failed for a reason other than
  /// the server rejecting the token.
  ///
  /// Only a 401/403 means the refresh token is actually dead. This used to catch everything
  /// and clear storage, so a timeout, an unreachable server or a 5xx threw away a perfectly
  /// valid refresh token and dropped the user to a new guest — a brief backend blip signed a
  /// real account out permanently, and they had to know their password to get back in. Keeping
  /// the token means the next request simply refreshes again and recovers on its own.
  _RefreshOutcome _keepSession(Object error) {
    LoggerSingleton().logger.w('Refresh could not be completed, keeping the session: $error');
    return const _RefreshOutcome(null, sameIdentity: false);
  }

  // ── shared ──────────────────────────────────────────────────────────────────

  Future<void> _applyTokens(Map<String, dynamic> data) async {
    final access = data['accessToken'] as String;
    final refresh = data['refreshToken'] as String;
    _user = AuthUser.fromJson((data['user'] as Map).cast<String, dynamic>());
    _accessToken = access;
    await _storage.save(
        accessToken: access, refreshToken: refresh, userJson: jsonEncode(_user!.toJson()));
    notifyListeners();
  }
}

/// Result of a token refresh: the token now usable, and whether it still belongs to the
/// identity the caller started with.
///
/// The two are separate because "we have a token" and "we have *your* token" have different
/// correct answers — bootstrap is happy with a fresh guest, a request retry is not.
class _RefreshOutcome {
  final String? token;
  final bool sameIdentity;
  const _RefreshOutcome(this.token, {required this.sameIdentity});
}
