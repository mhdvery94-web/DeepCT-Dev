import 'dart:collection';
import 'dart:typed_data';

class FramePreviewCache {
  FramePreviewCache({required this.maxBytes});

  final int maxBytes;
  final LinkedHashMap<String, Uint8List> _cached = LinkedHashMap();
  final Map<String, Future<Uint8List>> _inFlight = {};
  int _cachedBytes = 0;

  Future<Uint8List> fetch(String key, Future<Uint8List> Function() load) {
    final cached = _cached.remove(key);
    if (cached != null) {
      _cached[key] = cached;
      return Future<Uint8List>.value(cached);
    }

    final existing = _inFlight[key];
    if (existing != null) return existing;

    late final Future<Uint8List> request;
    request = Future<Uint8List>.sync(load)
        .then((bytes) {
          if (bytes.length <= maxBytes) {
            _cached[key] = bytes;
            _cachedBytes += bytes.length;
            while (_cachedBytes > maxBytes) {
              final oldestKey = _cached.keys.first;
              _cachedBytes -= _cached.remove(oldestKey)!.length;
            }
          }
          return bytes;
        })
        .whenComplete(() {
          if (identical(_inFlight[key], request)) _inFlight.remove(key);
        });
    _inFlight[key] = request;
    return request;
  }
}
