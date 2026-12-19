import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../config/api_config.dart';
import 'api_client.dart';
import 'reverb_ws_stub.dart'
    if (dart.library.io) 'reverb_ws_io.dart' as ws_impl;

enum ReverbState { idle, connecting, connected, reconnecting, disabled }

typedef ReverbHandler = void Function(Map<String, dynamic> payload);

/// Native Dart WebSocket client speaking the Pusher v7 protocol to Laravel Reverb.
///
/// Discovers `/realtime/config` lazily on first subscription, authenticates
/// private channels via `/broadcasting/auth` with the Sanctum bearer token,
/// pauses gracefully when backgrounded, and falls back silently to polling
/// whenever Reverb is disabled or unreachable.
class ReverbClient with WidgetsBindingObserver {
  ReverbClient._();

  static final ReverbClient instance = ReverbClient._();

  /// Set true in widget tests to prevent real network connections or timers.
  static bool testMode = false;

  final ValueNotifier<ReverbState> stateNotifier =
      ValueNotifier<ReverbState>(ReverbState.idle);

  ReverbState get state => stateNotifier.value;
  bool get isConnected => state == ReverbState.connected;

  final Map<String, Map<String, Set<ReverbHandler>>> _channels = {};
  final Set<String> _subscribedOnWire = {};

  ws_impl.ReverbSocket? _socket;
  StreamSubscription<dynamic>? _socketSub;
  Timer? _reconnectTimer;
  Timer? _pingTimer;
  String? _socketId;
  String? _appKey;
  String _wsPath = '/app';
  bool _configFetched = false;
  bool _enabled = false;
  bool _connecting = false;
  bool _observerRegistered = false;
  bool _paused = false;
  int _reconnectAttempts = 0;

  void _ensureObserver() {
    if (_observerRegistered) return;
    try {
      WidgetsBinding.instance.addObserver(this);
      _observerRegistered = true;
    } catch (_) {
      // Safe when invoked before binding initialization.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _paused = true;
      _teardownSocket(keepStateIdle: true);
    } else if (state == AppLifecycleState.resumed) {
      if (_paused) {
        _paused = false;
        if (_channels.isNotEmpty) {
          _reconnectAttempts = 0;
          unawaited(_ensureConnected());
        }
      }
    }
  }

  /// Subscribe to [event] on [channel] (use `'*'` for all events on the channel).
  /// Returns a disposer callback that unsubscribes when no listeners remain.
  VoidCallback subscribe(String channel, String event, ReverbHandler handler) {
    final eventMap = _channels.putIfAbsent(channel, () => {});
    final listeners = eventMap.putIfAbsent(event, () => {});
    final isNewChannel = eventMap.values.fold<int>(0, (n, s) => n + s.length) == 0;
    listeners.add(handler);

    if (!testMode && !kIsWeb) {
      _ensureObserver();
      if (_socketId != null && state == ReverbState.connected) {
        if (isNewChannel || !_subscribedOnWire.contains(channel)) {
          unawaited(_subscribeChannelOnWire(channel));
        }
      } else if (!_paused) {
        unawaited(_ensureConnected());
      }
    }

    return () {
      final evMap = _channels[channel];
      final set = evMap?[event];
      set?.remove(handler);
      if (set != null && set.isEmpty) {
        evMap?.remove(event);
      }
      if (evMap != null && evMap.isEmpty) {
        _channels.remove(channel);
        _unsubscribeChannelOnWire(channel);
      }
      if (_channels.isEmpty) {
        _teardownSocket(keepStateIdle: true);
      }
    };
  }

  /// Disconnect and reset auth/config cache (call on logout / login change).
  void disconnect() {
    _teardownSocket(keepStateIdle: true);
    _configFetched = false;
    _enabled = false;
    _appKey = null;
    _reconnectAttempts = 0;
  }

  void _setState(ReverbState next) {
    if (stateNotifier.value != next) {
      stateNotifier.value = next;
    }
  }

  Future<void> _loadConfig() async {
    if (_configFetched) return;
    try {
      final res = await ApiClient.instance.get('/realtime/config');
      final data = res['data'] is Map
          ? Map<String, dynamic>.from(res['data'] as Map)
          : const <String, dynamic>{};
      final enabled = data['enabled'] == true;
      final key = (data['key'] ?? '').toString().trim();
      final path = (data['path'] ?? '/app').toString().trim();
      _configFetched = true;
      if (enabled && key.isNotEmpty) {
        _enabled = true;
        _appKey = key;
        _wsPath = path.startsWith('/') ? path : '/$path';
      } else {
        _enabled = false;
        _setState(ReverbState.disabled);
      }
    } catch (_) {
      // Transient failure — retry on next reconnect window without caching disabled.
      _enabled = false;
    }
  }

  String _buildWsUrl() {
    final apiUri = Uri.parse(ApiConfig.baseUrl);
    final wsScheme = apiUri.scheme == 'https' ? 'wss' : 'ws';
    var basePath = apiUri.path;
    if (basePath.endsWith('/api')) {
      basePath = basePath.substring(0, basePath.length - 4);
    } else if (basePath.endsWith('/api/')) {
      basePath = basePath.substring(0, basePath.length - 5);
    }
    if (basePath.endsWith('/')) {
      basePath = basePath.substring(0, basePath.length - 1);
    }
    final cleanWsPath = _wsPath.endsWith('/')
        ? _wsPath.substring(0, _wsPath.length - 1)
        : _wsPath;
    final wsUri = Uri(
      scheme: wsScheme,
      host: apiUri.host,
      port: apiUri.hasPort ? apiUri.port : null,
      path: '$basePath$cleanWsPath/$_appKey',
      queryParameters: const {
        'protocol': '7',
        'client': 'deepct-flutter',
        'version': '1.0',
        'flash': 'false',
      },
    );
    return wsUri.toString();
  }

  Future<void> _ensureConnected() async {
    if (testMode || kIsWeb || _paused || _connecting) return;
    if (_channels.isEmpty) return;
    if (_socket != null && state == ReverbState.connected) return;

    _connecting = true;
    try {
      await _loadConfig();
      if (!_enabled || _appKey == null || _paused || _channels.isEmpty) {
        return;
      }

      _setState(_reconnectAttempts > 0
          ? ReverbState.reconnecting
          : ReverbState.connecting);

      final socket = await ws_impl.connectReverbSocket(_buildWsUrl());
      if (socket == null) {
        _setState(ReverbState.disabled);
        return;
      }

      if (_paused || _channels.isEmpty) {
        await socket.close();
        return;
      }

      _socket = socket;
      _socketSub = socket.stream.listen(
        _handleMessage,
        onError: (_) => _handleDisconnect(),
        onDone: _handleDisconnect,
        cancelOnError: true,
      );
    } catch (_) {
      _scheduleReconnect();
    } finally {
      _connecting = false;
    }
  }

  void _handleMessage(dynamic raw) {
    if (raw is! String) return;
    Map<String, dynamic> frame;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      frame = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return;
    }

    final event = frame['event']?.toString() ?? '';
    final channel = frame['channel']?.toString();
    final rawData = frame['data'];
    Map<String, dynamic> dataMap = const {};
    if (rawData is Map) {
      dataMap = Map<String, dynamic>.from(rawData);
    } else if (rawData is String && rawData.isNotEmpty) {
      try {
        final parsed = jsonDecode(rawData);
        if (parsed is Map) {
          dataMap = Map<String, dynamic>.from(parsed);
        }
      } catch (_) {
        // Ignore non-JSON string data.
      }
    }

    if (event == 'pusher:connection_established') {
      final socketId = dataMap['socket_id']?.toString();
      if (socketId != null && socketId.isNotEmpty) {
        _socketId = socketId;
        _reconnectAttempts = 0;
        _setState(ReverbState.connected);
        _startPingTimer();
        for (final ch in List<String>.from(_channels.keys)) {
          unawaited(_subscribeChannelOnWire(ch));
        }
      }
      return;
    }

    if (event == 'pusher:ping') {
      _sendJson({'event': 'pusher:pong', 'data': {}});
      return;
    }

    if (event == 'pusher:pong' || event.startsWith('pusher_internal:')) {
      return;
    }

    if (channel != null && _channels.containsKey(channel)) {
      final eventMap = _channels[channel]!;
      final exact = eventMap[event];
      if (exact != null) {
        for (final fn in List<ReverbHandler>.from(exact)) {
          try {
            fn(dataMap);
          } catch (_) {}
        }
      }
      final wildcard = eventMap['*'];
      if (wildcard != null) {
        for (final fn in List<ReverbHandler>.from(wildcard)) {
          try {
            fn(dataMap);
          } catch (_) {}
        }
      }
    }
  }

  Future<void> _subscribeChannelOnWire(String channel) async {
    final socketId = _socketId;
    if (_socket == null || socketId == null || _subscribedOnWire.contains(channel)) {
      return;
    }
    _subscribedOnWire.add(channel);

    if (channel.startsWith('private-') || channel.startsWith('presence-')) {
      try {
        final auth = await ApiClient.instance.post(
          '/broadcasting/auth',
          data: {
            'socket_id': socketId,
            'channel_name': channel,
          },
        );
        final token = auth['auth']?.toString();
        if (token == null || token.isEmpty || _socket == null || _socketId != socketId) {
          _subscribedOnWire.remove(channel);
          return;
        }
        _sendJson({
          'event': 'pusher:subscribe',
          'data': {
            'channel': channel,
            'auth': token,
            if (auth['channel_data'] != null) 'channel_data': auth['channel_data'],
          },
        });
      } catch (_) {
        _subscribedOnWire.remove(channel);
      }
    } else {
      _sendJson({
        'event': 'pusher:subscribe',
        'data': {'channel': channel},
      });
    }
  }

  void _unsubscribeChannelOnWire(String channel) {
    _subscribedOnWire.remove(channel);
    if (_socket != null && state == ReverbState.connected) {
      _sendJson({
        'event': 'pusher:unsubscribe',
        'data': {'channel': channel},
      });
    }
  }

  void _sendJson(Map<String, dynamic> payload) {
    try {
      _socket?.send(jsonEncode(payload));
    } catch (_) {
      // Handled by socket disconnect callback.
    }
  }

  void _startPingTimer() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (_socket != null && state == ReverbState.connected) {
        _sendJson({'event': 'pusher:ping', 'data': {}});
      }
    });
  }

  void _handleDisconnect() {
    _pingTimer?.cancel();
    _pingTimer = null;
    _socketSub = null;
    _socket = null;
    _socketId = null;
    _subscribedOnWire.clear();
    if (!_paused && _channels.isNotEmpty && _enabled) {
      _scheduleReconnect();
    } else {
      _setState(_enabled || !_configFetched ? ReverbState.idle : ReverbState.disabled);
    }
  }

  void _scheduleReconnect() {
    if (_paused || _channels.isEmpty || _reconnectTimer != null) return;
    _setState(ReverbState.reconnecting);
    final delayMs = (1500 * (1 << _reconnectAttempts.clamp(0, 4))).clamp(1500, 30000);
    _reconnectAttempts++;
    _reconnectTimer = Timer(Duration(milliseconds: delayMs), () {
      _reconnectTimer = null;
      unawaited(_ensureConnected());
    });
  }

  void _teardownSocket({bool keepStateIdle = false}) {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    final sub = _socketSub;
    _socketSub = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    final sock = _socket;
    _socket = null;
    if (sock != null) {
      unawaited(sock.close());
    }
    _socketId = null;
    _subscribedOnWire.clear();
    if (keepStateIdle) {
      _setState(ReverbState.idle);
    }
  }
}
