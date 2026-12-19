import 'dart:async';

/// Platform abstraction for a plain WebSocket stream so Flutter Web and
/// VM/Android builds both compile cleanly without extra pub packages.
abstract class ReverbSocket {
  Stream<dynamic> get stream;
  void send(String text);
  Future<void> close();
}

Future<ReverbSocket?> connectReverbSocket(String url) async => null;
