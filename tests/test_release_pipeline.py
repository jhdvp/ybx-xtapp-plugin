import hashlib
import importlib.util
import json
from pathlib import Path
import shutil
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))
from validate_source import validate, find_package
import validate_source as validator
spec = importlib.util.spec_from_file_location('publish', ROOT / 'scripts/publish_xtapp.py')
publish = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publish)
SOURCE = ROOT / 'source/ybx-studio'
# Current release identity comes from the canonical Studio manifest, never a
# hard-coded version. Root supplies the matching receipt and Studio export
# after export; until then the current-export cases are pending, not skipped.
CURRENT_VERSION = json.loads((SOURCE / 'manifest.json').read_text(encoding='utf-8'))['version']
PACKAGE = ROOT / 'package' / f'YBX-{CURRENT_VERSION}.xtapp'
HISTORICAL_PACKAGE = ROOT / 'package/YBX-1.6.17.xtapp'


class ReleasePipelineTests(unittest.TestCase):
    def test_current_official_export_passes(self):
        self.assertEqual(validate(), [])
        self.assertEqual(publish.source_version(), CURRENT_VERSION)
        errors = []
        self.assertEqual(find_package(errors, CURRENT_VERSION), PACKAGE)
        self.assertFalse(errors)

    def test_immutable_historical_exports_still_match_receipts(self):
        for version in ('1.6.19', '1.7.0'):
            receipt = json.loads((ROOT / 'releases' / f'{version}.json').read_text(encoding='utf-8'))
            package = ROOT / 'package' / f'YBX-{version}.xtapp'
            self.assertEqual(receipt['version'], version)
            self.assertEqual(receipt['package_sha256'],
                             hashlib.sha256(package.read_bytes()).hexdigest())

    def test_same_size_source_edit_requires_new_export(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp) / 'source'
            shutil.copytree(SOURCE, source, ignore=shutil.ignore_patterns('docs'))
            p = source / 'index.lua'
            p.write_bytes(p.read_bytes().replace(b'YBX.app', b'YBX.xyz', 1))
            self.assertTrue(any('source/assets differ' in e for e in validate(source, PACKAGE)))

    def test_modified_ciphertext_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'bad.xtapp'
            data = bytearray(PACKAGE.read_bytes()); data[5000] ^= 1; p.write_bytes(data)
            self.assertTrue(any('SHA-256' in e for e in validate(SOURCE, p)))

    def test_legacy_receipt_binds_same_length_export_and_source(self):
        # Synthetic container only: structurally equivalent ciphertext lengths
        # are not proof of identity. The official packages stay outside Git.
        legacy = ROOT / 'source/ybx'
        manifest = json.loads((legacy / 'manifest.json').read_text())
        version = manifest['version']
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            releases = root / 'releases'
            releases.mkdir()
            receipt_path = releases / f'legacy-{version}.json'
            staged_lock = (validator.WRAP_OPEN + (legacy / 'src/sleep_card.lua').read_bytes()
                           + validator.WRAP_CLOSE + (legacy / 'src/lockscreen.lua').read_bytes())
            code_len = (validator.XTCO_HEAD + 2 * validator.XTCO_ENTRY
                        + (legacy / 'index.lua').stat().st_size + len(staged_lock))
            packed = dict(manifest, lockscreen={'enabled': True, 'entry': 'lockscreen.lua'})
            man = json.dumps(packed).encode()
            icons = bytearray(validator.XTAB_HEAD + validator.XTAB_NAME)
            icons[:4] = validator.XTAB_MAGIC
            struct.pack_into('<I', icons, 8, 1)
            icons[validator.XTAB_HEAD:validator.XTAB_HEAD+10] = b'app_icon_s'
            payload = bytearray(validator.HEADER_SIZE)
            payload[:4] = validator.MAGIC
            code_off = validator.HEADER_SIZE + len(man)
            icons_off = code_off + code_len
            struct.pack_into('<HHII', payload, 4, 1, validator.HEADER_SIZE,
                             icons_off + len(icons), validator.FEATURE_CODE)
            struct.pack_into('<IIII', payload, 0x10, validator.HEADER_SIZE, len(man),
                             code_off, code_len)
            struct.pack_into('<II', payload, 0x30, icons_off, len(icons))
            payload += man + b'x' * code_len + icons
            artifact = root / 'candidate.xtapp'
            artifact.write_bytes(payload)
            receipt = {'version': version, 'api': manifest['api'], 'app_id': manifest['app_id'],
                       'channel': 'legacy', 'source': 'source/ybx',
                       'package_size': len(payload),
                       'package_sha256': hashlib.sha256(payload).hexdigest(),
                       'source_files': {name: hashlib.sha256((legacy / name).read_bytes()).hexdigest()
                                        for name in validator.REQUIRED if name != 'README.txt'}}
            with patch.object(validator, 'ROOT', root):
                # No receipt is not permission to fall back to length alone.
                self.assertTrue(validate(legacy, artifact))
                receipt_path.write_text(json.dumps(receipt))
                self.assertEqual(validate(legacy, artifact), [])
                old = bytearray(payload); old[code_off + 2] ^= 1
                artifact.write_bytes(old)
                self.assertTrue(any('SHA-256 differs' in e for e in validate(legacy, artifact)))
                artifact.write_bytes(payload[:-1])
                self.assertTrue(any('size or SHA-256 differs' in e for e in validate(legacy, artifact)))
                artifact.write_bytes(payload)
                altered = root / 'legacy'
                shutil.copytree(legacy, altered)
                lock = altered / 'src/lockscreen.lua'
                original_version = b'v=' + version.encode()
                new_version = b'v=' + (b'9' if version[0] != '9' else b'8') + version[1:].encode()
                original_lock = lock.read_bytes()
                self.assertIn(original_version, original_lock)
                lock.write_bytes(original_lock.replace(original_version, new_version, 1))
                self.assertTrue(any('source/assets differ' in e for e in validate(altered, artifact)))
                receipt_path.write_text('[]')
                self.assertTrue(any('receipt identity' in e for e in validate(legacy, artifact)))
                receipt['channel'] = 'gancao'
                receipt_path.write_text(json.dumps(receipt))
                self.assertTrue(any('receipt identity' in e for e in validate(legacy, artifact)))

    def test_legacy_source_only_is_bound_to_canonical_receipt(self):
        legacy = ROOT / 'source/ybx'
        version = json.loads((legacy / 'manifest.json').read_text())['version']
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = root / 'source'
            shutil.copytree(legacy, source)
            releases = root / 'releases'
            releases.mkdir()
            receipt = releases / f'legacy-{version}.json'
            canonical = ROOT / 'releases' / receipt.name
            shutil.copyfile(canonical, receipt)
            self.assertFalse((root / 'package').exists())
            with patch.object(validator, 'ROOT', root):
                self.assertEqual(validate(source), [])
                lock = source / 'src/lockscreen.lua'
                original = lock.read_bytes()
                lock.write_bytes(original + b'-- changed\n')
                self.assertTrue(any('legacy source/assets differ' in e
                                    for e in validate(source)))
                lock.write_bytes(original)
                receipt.unlink()
                self.assertTrue(validate(source))
                receipt.write_text('[]')
                self.assertTrue(any('receipt identity' in e for e in validate(source)))
                shutil.copyfile(canonical, receipt)
                self.assertEqual(validate(source), [])
                (root / 'package').mkdir()
                self.assertTrue(any('package not found' in e for e in validate(source)))
                self.assertTrue(any('package not found' in e
                                    for e in validate(source, root / 'absent.xtapp')))

    def test_pre_receipt_legacy_exports_still_allow_header_validation(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            errors = []
            with patch.object(validator, 'ROOT', root):
                self.assertTrue(validator.validate_legacy_receipt(
                    root / 'historical.xtapp', b'historical',
                    {'version': '1.7.5'}, root / 'source', errors))
            self.assertEqual(errors, [])

    def test_wrong_version_rejected_before_site_mutation(self):
        with tempfile.TemporaryDirectory() as tmp:
            site = Path(tmp) / 'site'
            # The immutable 1.6.17 export must never be relabelled as current.
            with self.assertRaises(Exception):
                publish.publish(HISTORICAL_PACKAGE, CURRENT_VERSION, '', False, False, site)
            self.assertFalse(site.exists())

    def test_dry_run_writes_nothing(self):
        with tempfile.TemporaryDirectory() as tmp:
            site = Path(tmp) / 'site'
            before = hashlib.sha256(PACKAGE.read_bytes()).hexdigest()
            publish.publish(PACKAGE, CURRENT_VERSION, 'check', False, True, site)
            self.assertFalse(site.exists())
            self.assertEqual(hashlib.sha256(PACKAGE.read_bytes()).hexdigest(), before)

    def test_immutable_version_cannot_be_replaced(self):
        with tempfile.TemporaryDirectory() as tmp:
            site = Path(tmp) / 'site'
            static = site / publish.STATIC_SUBDIR
            static.mkdir(parents=True)
            (static / f'YBX-{CURRENT_VERSION}.xtapp').write_bytes(b'previous export')
            with self.assertRaises(SystemExit):
                publish.publish(PACKAGE, CURRENT_VERSION, 'check', False, False, site)
            self.assertFalse((static / 'gancao').exists())

    def test_isolated_site_receives_exact_export(self):
        with tempfile.TemporaryDirectory() as tmp:
            site = Path(tmp) / 'site'
            publish.publish(PACKAGE, CURRENT_VERSION, 'check', False, False, site)
            static = site / publish.STATIC_SUBDIR
            latest = json.loads((static / 'gancao' / 'latest.json').read_text())
            target = static / f'YBX-{CURRENT_VERSION}.xtapp'
            self.assertEqual(target.read_bytes(), PACKAGE.read_bytes())
            self.assertEqual(latest['version'], CURRENT_VERSION)
            self.assertEqual(latest['sha256'], hashlib.sha256(target.read_bytes()).hexdigest())


if __name__ == '__main__':
    unittest.main()
