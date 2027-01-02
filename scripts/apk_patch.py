"""Builds the small update files the Android app uses to update itself.

    python3 scripts/apk_patch.py RELEASE_DIR APK_FILENAME VERSION_CODE

Prints the `sha256` and `patches` entries for latest.json. One patch is made for
every older APK in RELEASE_DIR that carries the same signature; Android would
refuse the others anyway. A patch that cannot be made is skipped with a warning,
because the app then downloads the complete APK instead.

Needs the `bsdiff` program. Its output is repacked, since bzip2 is not available
in Dart. The repacked file is one gzip stream (integers little-endian):

    "DCTPATCH1"  uint64 size of the new file
    repeated:    uint32 add, uint32 copy, int64 seek
                 `add` bytes to sum with the old file at the current position
                 `copy` bytes to take as they are
                 then move the position in the old file by `seek`

`fe/lib/services/apk_patch.dart` reads this format.
"""
import bz2
import gzip
import hashlib
import json
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile

MAGIC = b'DCTPATCH1'
# A patch close to the full size only adds work on the phone.
WORTHWHILE = 0.6


def _offset(raw):
    """bsdiff stores a magnitude with the sign in the top bit."""
    value = int.from_bytes(raw, 'little')
    return -(value & ~(1 << 63)) if value >> 63 else value


def repack(raw):
    if raw[:8] != b'BSDIFF40':
        raise ValueError('not a bsdiff file')
    control_size, diff_size, new_size = (_offset(raw[i:i + 8]) for i in (8, 16, 24))
    control = bz2.decompress(raw[32:32 + control_size])
    diff = bz2.decompress(raw[32 + control_size:32 + control_size + diff_size])
    extra = bz2.decompress(raw[32 + control_size + diff_size:])

    parts = [MAGIC, struct.pack('<Q', new_size)]
    d = e = 0
    for i in range(0, len(control), 24):
        add, copy, seek = (_offset(control[i + j:i + j + 8]) for j in (0, 8, 16))
        parts += [struct.pack('<IIq', add, copy, seek), diff[d:d + add], extra[e:e + copy]]
        d += add
        e += copy
    return gzip.compress(b''.join(parts), 9, mtime=0)


def apply(old, patch):
    data = memoryview(gzip.decompress(patch))
    if data[:9] != MAGIC:
        raise ValueError('not an update file')
    new_size, = struct.unpack_from('<Q', data, 9)
    at, position, new = 17, 0, bytearray()
    while len(new) < new_size:
        add, copy, seek = struct.unpack_from('<IIq', data, at)
        at += 16
        for start in range(0, add, 65536):
            size = min(65536, add - start)
            delta = bytes(data[at + start:at + start + size])
            first = position + start
            source = bytes(
                old[i] if 0 <= i < len(old) else 0 for i in range(first, first + size)
            ) if first < 0 or first + size > len(old) else old[first:first + size]
            new += source if not any(delta) else bytes((a + b) & 255 for a, b in zip(source, delta))
        at += add
        new += data[at:at + copy]
        at += copy
        position += add + seek
    return bytes(new)


def signer(apk):
    """SHA-256 of the certificate in the APK Signature Scheme v2 block."""
    end = apk.rfind(b'PK\x05\x06')
    directory, = struct.unpack_from('<I', apk, end + 16)
    if end < 0 or apk[directory - 16:directory] != b'APK Sig Block 42':
        return None
    size, = struct.unpack_from('<Q', apk, directory - 24)
    at = directory - size
    while at < directory - 24:
        length, kind = struct.unpack_from('<QI', apk, at)
        if kind == 0x7109871a:
            signed = at + 12 + 12  # past the signers, signer and signed-data lengths
            digests, = struct.unpack_from('<I', apk, signed)
            certificate = signed + 4 + digests + 4
            size, = struct.unpack_from('<I', apk, certificate)
            return hashlib.sha256(apk[certificate + 4:certificate + 4 + size]).hexdigest()
        at += 8 + length
    return None


def make(old_path, new_path):
    with tempfile.TemporaryDirectory() as folder:
        raw = Path(folder) / 'patch'
        subprocess.run(['bsdiff', str(old_path), str(new_path), str(raw)], check=True)
        patch = repack(raw.read_bytes())
    if apply(old_path.read_bytes(), patch) != new_path.read_bytes():
        raise ValueError('the patch does not reproduce the new APK')
    return patch


def publish(release_dir, filename, code):
    release_dir = Path(release_dir)
    new_path = release_dir / filename
    new = new_path.read_bytes()
    certificate = signer(new)
    patches = []

    for old_path in sorted(release_dir.glob('*-build*.apk')):
        build = int(re.search(r'-build(\d+)\.apk$', old_path.name).group(1))
        if build >= code:
            continue
        old = old_path.read_bytes()
        if certificate is None or signer(old) != certificate:
            print(f'build {build}: different signature, no patch', file=sys.stderr)
            continue
        target = release_dir / f'deepct-ai-build{build}-to-{code}.patch'
        try:
            if not target.exists():
                partial = target.with_suffix('.tmp')
                partial.write_bytes(make(old_path, new_path))
                partial.chmod(0o644)
                partial.replace(target)
            patch = target.read_bytes()
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            print(f'::warning::No patch from build {build}: {error}', file=sys.stderr)
            continue
        if len(patch) > len(new) * WORTHWHILE:
            print(f'build {build}: patch is {len(patch)} bytes, not worth offering', file=sys.stderr)
            continue
        print(f'build {build}: patch is {len(patch)} of {len(new)} bytes', file=sys.stderr)
        patches.append({
            'from_version_code': build,
            'from_sha256': hashlib.sha256(old).hexdigest(),
            'filename': target.name,
            'size_bytes': len(patch),
            'sha256': hashlib.sha256(patch).hexdigest(),
        })

    for stale in release_dir.glob('deepct-ai-build*.patch'):
        if stale.name not in {p['filename'] for p in patches}:
            stale.unlink()
    return {'sha256': hashlib.sha256(new).hexdigest(), 'patches': patches}


if __name__ == '__main__':
    print(json.dumps(publish(sys.argv[1], sys.argv[2], int(sys.argv[3]))))
