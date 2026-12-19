import 'dart:async';
import 'dart:io';

import 'reverb_ws_stub.dart';
export 'reverb_ws_stub.dart' show ReverbSocket;

class _IoReverbSocket implements ReverbSocket {
  final WebSocket _ws;

  _IoReverbSocket(this._ws);

  @override
  Stream<dynamic> get stream => _ws;

  @override
  void send(String text) {
    if (_ws.readyState == WebSocket.open) {
      _ws.add(text);
    }
  }

  @override
  Future<void> close() async {
    try {
      await _ws.close();
    } catch (_) {
      // Best-effort close.
    }
  }
}

Future<ReverbSocket?> connectReverbSocket(String url) async {
  final ws = await WebSocket.connect(url).timeout(const Duration(seconds: 10));
  ws.pingInterval = const Duration(seconds: 25);
  return _IoReverbSocket(ws);
}
