import 'package:pdf_craft/singletons/rate_app_service.dart';
import 'dart:math';
import 'package:pdf_craft/singletons/crash_reporter.dart';

import 'package:dio/dio.dart';
import 'package:pdf_craft/l10n/locale_manager.dart';
import 'package:pdf_craft/models/http_state.dart';
import 'package:pdf_craft/singletons/auth_service.dart';
import 'package:pdf_craft/singletons/credit_service.dart';
import 'package:pdf_craft/singletons/full_screen_ad_policy.dart';
import 'package:pdf_craft/singletons/logger_singleton.dart';
import 'package:pdf_craft/utils/network_utils.dart';

class DioSingleton {
  // No send timeout: a 50 MB upload on a slow connection legitimately takes minutes, and its
  // progress is visible. Connecting and waiting for the result were unbounded, so a stalled
  // server left the overlay spinning until the user gave up.
  final Dio dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 20),
    receiveTimeout: const Duration(minutes: 3),
  ));
  static final DioSingleton _instance = DioSingleton._();

  DioSingleton._() {
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) async {
        // Reject immediately if device has no internet — avoids confusing timeout errors
        if (!await NetworkUtils.isOnline()) {
          return handler.reject(DioException(
            requestOptions: options,
            message: HttpState.msgNoInternet,
            type: DioExceptionType.connectionError,
          ));
        }
        // Tell the API which language the user reads, so server messages can be localized.
        options.headers['Accept-Language'] = LocaleManager().resolvedLocale.languageCode;
        // Attach the current access token so pdf-studio can authenticate the request.
        // If none yet (cold start / first launch), establish one first so the request
        // never goes out unauthenticated.
        // A request that opts out of auth is sent as-is. The app-config call does: it is public,
        // and establishing a session for it at launch would race the very check that decides
        // whether this build may run at all.
        if (options.extra['skipAuth'] == true) {
          LoggerSingleton().logger.i('REQUEST [${options.method}] => PATH: ${options.path}');
          return handler.next(options);
        }
        var token = AuthService().accessTokenSync;
        token ??= await AuthService().ensureSession();
        if (token != null) {
          options.headers['Authorization'] = 'Bearer $token';
        }
        // Give every mutating call a stable key so a retry — ours after a 401, or the
        // user's after a timeout — is charged once, not twice. The server enforces this
        // with a unique constraint on (userId, idempotencyKey); previously only the
        // rewarded-ad call sent one, so a retried tool run was billed again.
        //
        // Assigned once per RequestOptions: a retry reuses the same object and therefore
        // the same key, which is precisely what makes it idempotent.
        if (options.method.toUpperCase() != 'GET' &&
            !options.headers.containsKey('Idempotency-Key')) {
          options.headers['Idempotency-Key'] = _idempotencyKey();
        }
        LoggerSingleton().logger.i('REQUEST [${options.method}] => PATH: ${options.path}');
        return handler.next(options);
      },
      onResponse: (response, handler) async {
        LoggerSingleton().logger.i('RESPONSE [${response.statusCode}] => PATH: ${response.requestOptions.path}');
        // Every charged response carries the balance left. Reading it here keeps the figure
        // shown in the UI correct after any tool run: most tool screens handle their own
        // completion and never asked for a refresh, so the balance went stale until
        // something else happened to fetch it.
        final remaining = response.headers.value('X-Credits-Remaining');
        if (remaining != null) {
          final value = int.tryParse(remaining);
          if (value != null) {
            CreditService().setBalance(value);
            // The run that produced this response was paid for — no interstitial after it.
            FullScreenAdPolicy().recordCharge();
            // The user has just been charged. "Please rate us" immediately after reads as
            // "pay us, now praise us", so the rating prompt stands down for a while.
            RateAppService().noteMonetisation();
          }
        }
        return handler.next(response);
      },
      onError: (DioException e, handler) async {
        // On a 401, refresh the token once and transparently retry the request.
        if (e.response?.statusCode == 401 && e.requestOptions.extra['__retried'] != true) {
          // Deliberately not refreshAccessToken(): that falls back to creating a guest, and
          // replaying this request under a different account would run it as someone the user
          // never signed in as — and be charged again, since the server dedupes on
          // (userId, idempotencyKey). Null here means the identity could not be kept, so the
          // 401 is passed through instead.
          final newToken = await AuthService().refreshForSameIdentity();
          if (newToken != null) {
            try {
              final req = e.requestOptions;
              req.extra['__retried'] = true;
              req.headers['Authorization'] = 'Bearer $newToken';
              // FormData bodies are single-use (their streams are consumed on send);
              // clone before retrying or the re-upload would send an empty/corrupt body.
              if (req.data is FormData) {
                req.data = (req.data as FormData).clone();
              }
              final response = await dio.fetch(req);
              return handler.resolve(response);
            } on DioException catch (retryErr) {
              LoggerSingleton().logger.w('Retry after refresh failed: $retryErr');
              CrashReporter().recordNonFatal(retryErr, StackTrace.current,
                  reason: 'Retry after token refresh failed');
              // Report what actually went wrong on the retry. Falling through to the original
              // 401 told the caller only that a token had expired, which by then had been
              // handled and said nothing about why the second attempt failed.
              return handler.next(retryErr);
            } catch (retryErr) {
              LoggerSingleton().logger.w('Retry after refresh failed: $retryErr');
              CrashReporter().recordNonFatal(retryErr, StackTrace.current,
                  reason: 'Retry after token refresh failed');
            }
          }
        }
        LoggerSingleton().logger.e('ERROR [${e.response?.statusCode}] => PATH: ${e.requestOptions.path}', error: e.error);
        return handler.next(e);
      },
    ));
  }

  factory DioSingleton() {
    return _instance;
  }

  /// Random enough that two devices never collide, short enough for the server's
  /// idempotency_key column (VARCHAR(100)).
  static String _idempotencyKey() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${DateTime.now().millisecondsSinceEpoch.toRadixString(16)}-$hex';
  }
}
