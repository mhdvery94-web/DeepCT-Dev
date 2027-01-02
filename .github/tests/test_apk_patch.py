"""Run: python .github/tests/test_apk_patch.py"""
import bz2
import hashlib
import importlib.util
from pathlib import Path
import struct
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('apk_patch', ROOT / 'scripts/apk_patch.py')
apk_patch = importlib.util.module_from_spec(spec)
spec.loader.exec_module(apk_patch)


def offset(value):
    return (abs(value) | (1 << 63 if value < 0 else 0)).to_bytes(8, 'little')


def bsdiff(records, new_size):
    control = b''.join(offset(len(a)) + offset(len(c)) + offset(s) for a, c, s in records)
    blocks = [bz2.compress(b) for b in (control, b''.join(r[0] for r in records), b''.join(r[1] for r in records))]
    return b'BSDIFF40' + offset(len(blocks[0])) + offset(len(blocks[1])) + offset(new_size) + b''.join(blocks)


def apk(body, certificate):
    """The parts of an APK the signer lookup reads."""
    data = struct.pack('<I', 0) + struct.pack('<II', len(certificate) + 4, len(certificate)) + certificate
    value = struct.pack('<III', len(data) + 8, len(data) + 4, len(data)) + data
    pair = struct.pack('<QI', len(value) + 4, 0x7109871a) + value
    size = struct.pack('<Q', len(pair) + 24)
    block = size + pair + size + b'APK Sig Block 42'
    return body + block + b'PK\x05\x06' + bytes(12) + struct.pack('<I', len(body) + len(block)) + bytes(2)


class ApkPatch(unittest.TestCase):
    def test_repacked_patch_reproduces_the_new_file(self):
        old = bytes(range(200)) * 2
        # Backwards seek, a changed byte, inserted bytes and a read past the end.
        records = [(bytes(9) + b'\x01', b'baru', -5), (bytes(20), b'', 365), (bytes(30), b'!', 0)]
        expected = old[:9] + b'\x0a' + b'baru' + old[5:25] + old[390:400] + bytes(20) + b'!'
        patch = apk_patch.repack(bsdiff(records, len(expected)))
        self.assertEqual(apk_patch.apply(old, patch), expected)

    def test_only_older_builds_with_the_same_signature_get_a_patch(self):
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            files = {25: apk(b'a' * 900, b'debug'), 26: apk(b'b' * 900, b'release'), 27: apk(b'c' * 900, b'release')}
            for build, content in files.items():
                (folder / f'deepct-ai-v2.0.0-build{build}.apk').write_bytes(content)
            (folder / 'deepct-ai-build24-to-26.patch').write_bytes(b'stale')

            with mock.patch.object(apk_patch, 'make', return_value=b'patch') as make:
                result = apk_patch.publish(folder, 'deepct-ai-v2.0.0-build27.apk', 27)
                again = apk_patch.publish(folder, 'deepct-ai-v2.0.0-build27.apk', 27)

            self.assertEqual(make.call_count, 1)
            self.assertEqual(result, again)
            self.assertEqual(result['sha256'], hashlib.sha256(files[27]).hexdigest())
            self.assertEqual(result['patches'], [{
                'from_version_code': 26,
                'from_sha256': hashlib.sha256(files[26]).hexdigest(),
                'filename': 'deepct-ai-build26-to-27.patch',
                'size_bytes': 5,
                'sha256': hashlib.sha256(b'patch').hexdigest(),
            }])
            self.assertEqual([p.name for p in folder.glob('*.patch')], ['deepct-ai-build26-to-27.patch'])

    def test_a_missing_bsdiff_program_does_not_stop_the_release(self):
        with tempfile.TemporaryDirectory() as folder:
            for build in (26, 27):
                (Path(folder) / f'deepct-ai-v2.0.0-build{build}.apk').write_bytes(apk(bytes([build]) * 900, b'release'))
            with mock.patch.object(apk_patch.subprocess, 'run', side_effect=FileNotFoundError('bsdiff')):
                self.assertEqual(apk_patch.publish(folder, 'deepct-ai-v2.0.0-build27.apk', 27)['patches'], [])


if __name__ == '__main__':
    unittest.main()
