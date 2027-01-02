"""Offline source generation checks; no Studio or package build."""
import importlib.util
import pathlib
import shutil
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


store = load("prepare_store_workspace", ROOT / "scripts/prepare_store_workspace.py")
paged = load("prepare_paged_downloads", ROOT / "scripts/prepare_paged_downloads.py")
fixture = load("prepare_paged_fixture", ROOT / "tests/prepare_paged_1711_fixture.py")
STORE_1711 = "4c6c3c6863a5b3f3edd39152d9786859c2458c2f4522aaf9453fcaf41515fc1e"


class StoreWorkspace(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.root = pathlib.Path(cls.tmp.name)
        paged.prepare(cls.root / "canonical-1710")
        fixture.prepare(cls.root / "canonical-1710", cls.root / "candidate-1711")
        cls.before = store.read_stage(cls.root / "candidate-1711")

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def test_exact_repeatable_candidate_and_unchanged_dual_source(self):
        source = self.root / "candidate-1711"
        dest = self.root / "store"
        second = self.root / "store-again"
        store.prepare(source, dest, fixture.CANDIDATE_INVENTORY)
        store.prepare(source, second, fixture.CANDIDATE_INVENTORY)
        files = store.read_stage(dest)
        self.assertEqual(len(files), 30)
        self.assertEqual(store.inventory_digest(files), STORE_1711)
        self.assertEqual(files, store.read_stage(second))
        self.assertEqual(self.before, store.read_stage(source))
        self.assertEqual(files["manifest.json"], self.before["ybx-studio/manifest.json"])
        self.assertEqual(files["app/store_update_help.lua"], (ROOT / "profiles/global-store/store_update_help.lua").read_bytes())

    def test_wrong_digest_and_existing_output(self):
        source = self.root / "candidate-1711"
        dest = self.root / "wrong-digest"
        with self.assertRaises(ValueError):
            store.prepare(source, dest, "0" * 64)
        self.assertFalse(dest.exists())
        dest.mkdir()
        with self.assertRaises(FileExistsError):
            store.prepare(source, dest, fixture.CANDIDATE_INVENTORY)
        self.assertEqual(list(dest.iterdir()), [])

    def mutate(self, name, old, new):
        source = self.root / ("mutated-" + name.replace("/", "-"))
        shutil.copytree(self.root / "candidate-1711", source)
        path = source / name
        data = path.read_bytes()
        self.assertEqual(data.count(old), 1)
        path.write_bytes(data.replace(old, new))
        return source

    def test_mixed_version_fails_even_with_matching_digest(self):
        source = self.mutate("ybx/manifest.json", b'"1.7.11"', b'"1.7.12"')
        path = source / "ybx/index.lua"
        path.write_bytes(path.read_bytes().replace(b"local VERSION = '1.7.11'", b"local VERSION = '1.7.12'"))
        dest = self.root / "no-mixed"
        with self.assertRaisesRegex(ValueError, "versions differ"):
            store.prepare(source, dest, store.inventory_digest(store.read_stage(source)))
        self.assertFalse(dest.exists())

    def test_legacy_lockscreen_version_gate(self):
        source = self.mutate("ybx/src/lockscreen.lua", b"v=1.7.11'", b"v=1.7.10'")
        dest = self.root / "no-lockscreen-drift"
        with self.assertRaisesRegex(ValueError, "lock-screen version differs"):
            store.prepare(source, dest, store.inventory_digest(store.read_stage(source)))
        self.assertFalse(dest.exists())

    def test_overlay_drift_fails_closed(self):
        source = self.mutate("ybx-studio/index.lua", b"function F.update_fetch(path,save,done,alive)\n", b"function F.update_fetch(path,save,done,alive,changed)\n")
        dest = self.root / "no-overlay-drift"
        with self.assertRaises(subprocess.CalledProcessError):
            store.prepare(source, dest, store.inventory_digest(store.read_stage(source)))
        self.assertFalse(dest.exists())

    def test_no_nested_output_or_symlink_input(self):
        source = self.root / "candidate-1711"
        with self.assertRaises(ValueError):
            store.prepare(source, source / "nested", fixture.CANDIDATE_INVENTORY)
        copied = self.root / "symlinks"
        shutil.copytree(source, copied)
        (copied / "extra").symlink_to(source / "ybx/index.lua")
        with self.assertRaisesRegex(ValueError, "symlink"):
            store.prepare(copied, self.root / "no-symlink", fixture.CANDIDATE_INVENTORY)


if __name__ == "__main__":
    unittest.main()
