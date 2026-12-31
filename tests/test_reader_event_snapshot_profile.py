"""Exact #22 native drain port over #24; no firmware or network."""
import hashlib
import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
PROFILE = ROOT / "profiles/paged-downloads"
SPEC = importlib.util.spec_from_file_location(
    "prepare_paged_downloads", ROOT / "scripts/prepare_paged_downloads.py"
)
PREP = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PREP)
START = b"  local filename='reader-events.jsonl'\n"
END = b"\nlocal function refresh_sleep_card("
# Exact #22 bf333dd3 native body with only its original inline-book lookup
# normalized to the already-existing generated paged download index.
EXPECTED = {
    "ybx": (
        "3ce88ce743c7bd5d33a20ac699fba4403b7707ad4b0ac59629432a9929e05ed7",
        "aa0225fe947f97c7643f69060c3a357c0525d35ac5eb45f372834f83124ad63a",
    ),
    "ybx-studio": (
        "2b53f60753a4f2c9b1fdb84354e1f12e58fefa8a6c437ab4cbd52fb989cf7e15",
        "c91ec3c80359cf751faf75aeaba4d8fed720d48623b4dd82e46a2bf061c40111",
    ),
}


def split_native(source):
    start = source.index(START)
    end = source.index(END, start)
    return source[:start], source[start:end], source[end:]


class NativeSnapshotProfileTest(unittest.TestCase):
    def test_native_source_equivalence_and_patch_isolation(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = Path(tmp) / "stage"
            PREP.prepare(stage)  # includes unchanged receipt SHA verification
            generated = {
                edition: (stage / edition / "index.lua").read_bytes()
                for edition in EXPECTED
            }
            subprocess.run(
                ["git", "apply", "--reverse", "--no-index",
                 str(PROFILE / "native-reader-snapshot.integration.patch")],
                cwd=stage, check=True,
            )
            for edition, (fixed_hash, baseline_hash) in EXPECTED.items():
                with self.subTest(edition=edition):
                    before = (stage / edition / "index.lua").read_bytes()
                    after = generated[edition]
                    pre, old, post = split_native(before)
                    new_pre, new, new_post = split_native(after)
                    self.assertEqual(pre, new_pre)
                    self.assertEqual(post, new_post)
                    self.assertEqual(hashlib.sha256(old).hexdigest(), baseline_hash)
                    self.assertEqual(hashlib.sha256(new).hexdigest(), fixed_hash)


if __name__ == "__main__":
    unittest.main()
