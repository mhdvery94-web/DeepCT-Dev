import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';

import '../config/api_config.dart';
import 'reverb_client.dart';

/// Live connectivity state between the mobile app and the DeepCT-AI server.
enum ServerConnectionState {
  /// Server `/health` or an API request / WebSocket succeeded.
  connected,

  /// Actively probing `/health` or reconnecting the realtime WebSocket.
  reconnecting,

  /// Server unreachable (e.g. offline, NetBird VPN inactive, or timeout).
  disconnected,
}

/// Lightweight singleton that monitors live reachability of the DeepCT-AI API
/// and Laravel Reverb WebSocket, powering the color-only status dot across
/// landing, login, and authenticated shells.
class ConnectionMonitor with WidgetsBindingObserver {
  ConnectionMonitor._();

  static final ConnectionMonitor instance = ConnectionMonitor._();

  /// Disable real timers/network calls in automated widget tests.
  static bool testMode = false;

  final ValueNotifier<ServerConnectionState> stateNotifier =
      ValueNotifier<ServerConnectionState>(ServerConnectionState.connected);

  ServerConnectionState get state => stateNotifier.value;

  final Dio _probeDio = Dio(
    BaseOptions(
      baseUrl: ApiConfig.baseUrl,
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
      headers: const {
        'Accept': 'application/json',
        'ngrok-skip-browser-warning': 'true',
      },
    ),
  );

  Timer? _timer;
  bool _started = false;
  bool _probing = false;
  bool _paused = false;

  bool get _shouldSkipNetwork {
    if (testMode || ReverbClient.testMode) return true;
    try {
      final name = WidgetsBinding.instance.runtimeType.toString();
      if (name.contains('Test')) return true;
    } catch (_) {
      return true;
    }
    return false;
  }

  /// Idempotently begin monitoring connectivity and lifecycle transitions.
  void start() {
    if (_started || _shouldSkipNetwork) return;
    _started = true;
    try {
      WidgetsBinding.instance.addObserver(this);
    } catch (_) {
      // Safe if invoked before binding initialization.
    }
    ReverbClient.instance.stateNotifier.addListener(_onReverbStateChanged);
    unawaited(checkNow(showReconnecting: true));
    _scheduleNext();
  }

  void _setState(ServerConnectionState next) {
    if (stateNotifier.value != next) {
      stateNotifier.value = next;
    }
  }

  void _onReverbStateChanged() {
    final ws = ReverbClient.instance.state;
    if (ws == ReverbState.connected) {
      _setState(ServerConnectionState.connected);
      _scheduleNext();
    } else if (ws == ReverbState.connecting || ws == ReverbState.reconnecting) {
      if (stateNotifier.value != ServerConnectionState.disconnected) {
        _setState(ServerConnectionState.reconnecting);
      }
      _scheduleNext();
    }
  }

  /// Called by [ApiClient] and [AuthService] whenever any HTTP response is
  /// received from the server (proving network & VPN connectivity).
  void reportConnected() {
    if (_shouldSkipNetwork) return;
    _setState(ServerConnectionState.connected);
    if (_started) _scheduleNext();
  }

  /// Called by [ApiClient] and [AuthService] on network timeout or socket error.
  void reportDisconnected() {
    if (_shouldSkipNetwork) return;
    _setState(ServerConnectionState.disconnected);
    if (_started) _scheduleNext();
  }

  /// Perform an immediate lightweight `GET /health` reachability probe.
  Future<bool> checkNow({bool showReconnecting = false}) async {
    if (_shouldSkipNetwork) return state == ServerConnectionState.connected;
    if (_probing) return state == ServerConnectionState.connected;
    _probing = true;

    if (showReconnecting || stateNotifier.value != ServerConnectionState.connected) {
      _setState(ServerConnectionState.reconnecting);
    }

    try {
      final response = await _probeDio.get<dynamic>('/health');
      final ok = (response.statusCode ?? 0) >= 200 &&
          (response.statusCode ?? 0) < 300;
      _setState(
        ok
            ? ServerConnectionState.connected
            : ServerConnectionState.disconnected,
      );
      return ok;
    } catch (_) {
      _setState(ServerConnectionState.disconnected);
      return false;
    } finally {
      _probing = false;
      if (_started && !_paused) {
        _scheduleNext();
      }
    }
  }

  void _scheduleNext() {
    _timer?.cancel();
    if (_paused || _shouldSkipNetwork) return;

    // Fast 5s retry while disconnected/reconnecting; gentle 25s heartbeat when
    // healthy (skipped completely if Reverb WebSocket is already connected).
    final isDisconnected =
        stateNotifier.value == ServerConnectionState.disconnected;
    final delay = isDisconnected
        ? const Duration(seconds: 5)
        : const Duration(seconds: 25);

    _timer = Timer(delay, () {
      if (_paused || _shouldSkipNetwork) return;
      if (stateNotifier.value == ServerConnectionState.connected &&
          ReverbClient.instance.isConnected) {
        _scheduleNext();
        return;
      }
      unawaited(checkNow(showReconnecting: isDisconnected));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _paused = true;
      _timer?.cancel();
    } else if (state == AppLifecycleState.resumed) {
      if (_paused) {
        _paused = false;
        unawaited(checkNow(showReconnecting: true));
      }
    }
  }
}
