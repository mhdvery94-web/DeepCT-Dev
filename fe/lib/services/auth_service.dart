import 'dart:convert';
import 'package:dio/dio.dart';
import '../config/api_config.dart';
import '../models/user_model.dart';
import 'app_language.dart';
import 'connection_monitor.dart';
import 'secure_store.dart';

class AuthService {
  final Dio _dio = Dio(
    BaseOptions(
      baseUrl: ApiConfig.baseUrl,
      connectTimeout: const Duration(milliseconds: ApiConfig.connectTimeout),
      receiveTimeout: const Duration(milliseconds: ApiConfig.receiveTimeout),
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        // Skip ngrok's HTML interstitial; see ApiClient for the full note.
        'ngrok-skip-browser-warning': 'true',
      },
    ),
  );

  // Storage keys
  static const String _tokenKey = 'auth_token';
  static const String _userKey = 'user_data';

  AuthService() {
    // Add interceptor untuk auto-add token ke requests
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          options.headers['Accept-Language'] = AppLanguage.code;
          if (options.path != ApiConfig.login) {
            final token = await getToken();
            if (token != null) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          }
          return handler.next(options);
        },
        onError: (error, handler) {
          if (error.response?.statusCode == 401) {
            // Clear local credentials without calling POST /logout recursively
            // (a 401 on /logout would re-enter onError in an infinite loop).
            clearLocalSession();
          }
          return handler.next(error);
        },
      ),
    );
  }

  /// Login user
  Future<Map<String, dynamic>> login(String email, String password) async {
    try {
      final response = await _dio.post(
        ApiConfig.login,
        data: {'email': email, 'password': password},
      );
      ConnectionMonitor.instance.reportConnected();

      if (response.data['success'] == true) {
        final token = response.data['data']['token'];
        final userData = response.data['data']['user'];

        // Save token dan user data. Through SecureStore: the sign-in has
        // already succeeded by this line, and a keystore that refuses the
        // write must not turn a working login into a failed one.
        await SecureStore.write(_tokenKey, token);
        await SecureStore.write(_userKey, jsonEncode(userData));

        return {
          'success': true,
          'user': UserModel.fromJson(userData),
          'token': token,
        };
      } else {
        return {
          'success': false,
          'message': response.data['message'] ??
              AppLanguage.say(id: 'Login gagal.', en: 'Sign in failed.'),
        };
      }
    } on DioException catch (e) {
      if (e.response != null) {
        ConnectionMonitor.instance.reportConnected();
      } else if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.connectionError) {
        ConnectionMonitor.instance.reportDisconnected();
      }
      return {'success': false, 'message': _handleError(e)};
    }
  }

  /// Clear cached credentials locally without making any network request.
  Future<void> clearLocalSession() async {
    await SecureStore.delete(_tokenKey);
    await SecureStore.delete(_userKey);
  }

  /// Logout user
  Future<void> logout() async {
    try {
      final token = await getToken();
      if (token != null) {
        await _dio.post(
          ApiConfig.logout,
          options: Options(
            sendTimeout: const Duration(seconds: 5),
            receiveTimeout: const Duration(seconds: 5),
          ),
        );
      }
    } catch (e) {
      // Ignore error, just clear local data
    } finally {
      await clearLocalSession();
    }
  }

  /// Get current user from API
  Future<UserModel?> getCurrentUser({Duration? timeout}) async {
    try {
      final response = await _dio.get(
        ApiConfig.user,
        options: timeout != null
            ? Options(sendTimeout: timeout, receiveTimeout: timeout)
            : null,
      );

      if (response.data is Map && response.data['success'] == true) {
        return UserModel.fromJson(
          Map<String, dynamic>.from(response.data['data'] as Map),
        );
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// Check if user is logged in
  Future<bool> isLoggedIn() async {
    final token = await getToken();
    return token != null;
  }

  /// Get stored token
  Future<String?> getToken() async {
    return await SecureStore.read(_tokenKey);
  }

  /// Turns a failed request into a sentence in the user's language.
  String _handleError(DioException error) {
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return AppLanguage.connectionTimedOut;
    }

    if (error.type == DioExceptionType.connectionError) {
      return AppLanguage.connectionLost;
    }

    final status = error.response?.statusCode;
    final data = error.response?.data;

    if (status == 500) return AppLanguage.serverError;
    if (status == 502 || status == 503 || status == 504) {
      return AppLanguage.serverUnreachable;
    }

    // A validation error names the field that needs attention.
    if (status == 422 && data is Map && data['errors'] is Map) {
      for (final messages in (data['errors'] as Map).values) {
        if (messages is List && messages.isNotEmpty) return '${messages.first}';
      }
    }

    // Wrong password, inactive account, signed in elsewhere, too many
    // attempts: the server explains each of them, already translated.
    if (data is Map && data['message'] is String) {
      return data['message'] as String;
    }

    if (status == 401) {
      return AppLanguage.say(
        id: 'Email atau kata sandi salah.',
        en: 'Incorrect email or password.',
      );
    }

    // Everything else, including a body that is not JSON. The code is what an
    // administrator needs to look the failure up.
    return AppLanguage.requestFailed(status);
  }
}
