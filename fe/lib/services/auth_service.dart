import 'dart:convert';
import 'package:dio/dio.dart';
import '../config/api_config.dart';
import '../models/user_model.dart';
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
          'message': response.data['message'] ?? 'Login failed',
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

  /// Handle Dio errors
  String _handleError(DioException error) {
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return 'Koneksi ke server habis waktu (timeout). Pastikan jaringan internet & VPN NetBird aktif lalu coba lagi.';
    }

    if (error.type == DioExceptionType.connectionError) {
      return 'Koneksi ke server terputus. Pastikan jaringan internet & VPN NetBird aktif lalu coba lagi.';
    }

    if (error.response != null) {
      final statusCode = error.response?.statusCode;
      final data = error.response?.data;

      if (statusCode == 401) {
        return 'Invalid credentials. Please check your email and password.';
      }

      if (statusCode == 403) {
        return 'Access denied. You don\'t have permission.';
      }

      if (statusCode == 422) {
        // Validation error
        if (data is Map && data['errors'] != null) {
          final errors = data['errors'] as Map;
          return errors.values.first.first.toString();
        }
        return data['message'] ?? 'Validation error';
      }

      // The account is already signed in elsewhere. The server explains what
      // to do, so show its wording rather than inventing our own.
      if (statusCode == 409) {
        return data is Map && data['message'] != null
            ? data['message'].toString()
            : 'This account is already signed in on another device.';
      }

      if (statusCode == 502 || statusCode == 503 || statusCode == 504) {
        return 'Server sedang tidak dapat dijangkau (HTTP $statusCode). Coba beberapa saat lagi.';
      }

      if (statusCode == 500) {
        return 'Server error. Please try again later.';
      }

      if (data is Map && data['message'] != null) {
        return data['message'].toString();
      }

      // A body that is not JSON is almost always ngrok's interstitial, which
      // it serves with HTTP 200 to anything it takes for a browser. Say so
      // rather than "An error occurred", which names nothing.
      if (data is String && data.contains('ngrok')) {
        return 'The tunnel answered instead of the API. The backend is '
            'probably not running behind ${ApiConfig.baseUrl}.';
      }

      return 'The server answered ${statusCode ?? 'oddly'} and this app could '
          'not read it.';
    }

    // No response at all, and not one of the network types above: a
    // `PlatformException` from secure storage used to land here and read as
    // "An unexpected error occurred", which sent someone through the backend,
    // the tunnel and the database looking for a fault that was not there.
    // Name the address and the real error instead.
    return 'Could not complete the request to ${ApiConfig.baseUrl} '
        '(${error.error ?? error.type.name}).';
  }
}
