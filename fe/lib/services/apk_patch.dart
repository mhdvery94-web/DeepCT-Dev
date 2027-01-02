import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Rebuilds a new APK from the installed one and a small update file.
///
/// The format is described in `scripts/apk_patch.py`, which writes it. Throws
/// [FormatException] when the file is not one of ours or is cut short. Check
/// the SHA-256 of the result before using it: this only follows instructions.
Future<void> applyApkPatch({
  required String oldPath,
  required String patchPath,
  required String newPath,
}) async {
  final old = await File(oldPath).open();
  final out = await File(newPath).open(mode: FileMode.write);
  final patch = _Bytes(File(patchPath).openRead().transform(gzip.decoder));

  try {
    if (String.fromCharCodes(await patch.take(9)) != 'DCTPATCH1') {
      throw const FormatException('Not an update file');
    }
    final newSize = (await patch.take(8)).buffer.asByteData().getUint64(0, Endian.little);
    final oldSize = await old.length();

    var written = 0;
    var position = 0;
    while (written < newSize) {
      final record = (await patch.take(16)).buffer.asByteData();
      final add = record.getUint32(0, Endian.little);
      final copy = record.getUint32(4, Endian.little);
      // Both can be zero: bsdiff also writes records that only move.
      if (written + add + copy > newSize) {
        throw const FormatException('Damaged update file');
      }

      for (var done = 0; done < add;) {
        final block = await patch.take(math.min(add - done, _blockBytes));
        // Positions outside the old file count as zero, as in bsdiff.
        final first = position + done;
        final from = first.clamp(0, oldSize);
        final to = (first + block.length).clamp(0, oldSize);
        if (to > from) {
          old.setPositionSync(from);
          final source = old.readSync(to - from);
          final shift = from - first;
          for (var i = 0; i < source.length; i++) {
            block[i + shift] += source[i]; // Uint8List wraps at 256
          }
        }
        out.writeFromSync(block);
        done += block.length;
      }
      for (var done = 0; done < copy;) {
        final block = await patch.take(math.min(copy - done, _blockBytes));
        out.writeFromSync(block);
        done += block.length;
      }

      written += add + copy;
      position += add + record.getInt64(8, Endian.little);
    }
  } finally {
    await patch.close();
    await old.close();
    await out.close();
  }
}

const _blockBytes = 256 * 1024;

/// Reads exact amounts from a stream of arbitrary chunks.
class _Bytes {
  _Bytes(Stream<List<int>> source) : _chunks = StreamIterator(source);

  final StreamIterator<List<int>> _chunks;
  List<int> _chunk = const [];
  int _at = 0;

  /// The next [count] bytes, in a buffer the caller may change.
  Future<Uint8List> take(int count) async {
    final result = Uint8List(count);
    for (var filled = 0; filled < count;) {
      if (_at == _chunk.length) {
        if (!await _chunks.moveNext()) {
          throw const FormatException('The update file is cut short');
        }
        _chunk = _chunks.current;
        _at = 0;
        continue;
      }
      final size = math.min(count - filled, _chunk.length - _at);
      result.setRange(filled, filled + size, _chunk, _at);
      filled += size;
      _at += size;
    }
    return result;
  }

  Future<void> close() => _chunks.cancel();
}
