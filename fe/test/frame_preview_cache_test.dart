import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:fe/utils/frame_preview_cache.dart';

void main() {
  test(
    'coalesces concurrent fetches and reuses cached preview bytes',
    () async {
      final cache = FramePreviewCache(maxBytes: 16);
      var loads = 0;

      Future<Uint8List> load() async {
        loads++;
        return Uint8List.fromList([1, 2, 3]);
      }

      final results = await Future.wait([
        cache.fetch('prediction:1:frame:160', load),
        cache.fetch('prediction:1:frame:160', load),
      ]);

      expect(loads, 1);
      expect(identical(results[0], results[1]), isTrue);
      expect(
        identical(
          await cache.fetch('prediction:1:frame:160', load),
          results.first,
        ),
        isTrue,
      );
      expect(loads, 1);
    },
  );

  test(
    'evicts least recently used previews to stay within the byte limit',
    () async {
      final cache = FramePreviewCache(maxBytes: 4);
      var loadsB = 0;
      Future<Uint8List> twoBytes() async => Uint8List(2);

      await cache.fetch('a', twoBytes);
      await cache.fetch('b', () async {
        loadsB++;
        return Uint8List(2);
      });
      await cache.fetch('a', twoBytes);
      await cache.fetch('c', twoBytes);
      await cache.fetch('b', () async {
        loadsB++;
        return Uint8List(2);
      });

      expect(loadsB, 2);
    },
  );

  test(
    'does not retain an individual preview larger than the cache limit',
    () async {
      final cache = FramePreviewCache(maxBytes: 2);
      var loads = 0;

      Future<Uint8List> load() async {
        loads++;
        return Uint8List(3);
      }

      await cache.fetch('large', load);
      await cache.fetch('large', load);

      expect(loads, 2);
    },
  );
}
