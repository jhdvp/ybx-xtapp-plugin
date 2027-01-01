"""Derive the exact reviewed 1.7.11 test fixture; never build a release package.

Both inventories are from the receipt-pinned generated profiles at 36d8cc2f,
with the already reviewed five-field version-only delta. These digests bind this
test to that candidate; a different candidate requires a new reviewed fixture.
"""
import argparse
import hashlib
import json
from pathlib import Path

BASE_INVENTORY = "af3179506498c669a94ecc6540004b2b6229ff834e1864a0147b83e610e3bef3"
CANDIDATE_INVENTORY = "5bee7e6d1a8d369095829862ba60782235e3175132fd0c12159e11f39dd122f1"
VERSION_LINE = b"local VERSION = '1.7.10'\n"
MANIFEST_LINE = b'  "version": "1.7.10",\n'
LOCKSCREEN_QUERY = b"sleep-image?w=480&h=800&v=1.7.10'"
FIELDS = {
    "ybx/index.lua": VERSION_LINE,
    "ybx/manifest.json": MANIFEST_LINE,
    "ybx/src/lockscreen.lua": LOCKSCREEN_QUERY,
    "ybx-studio/index.lua": VERSION_LINE,
    "ybx-studio/manifest.json": MANIFEST_LINE,
}


def read_stage(root):
    if root.is_symlink() or not root.is_dir():
        raise ValueError(f"expected plain staged directory: {root}")
    files = {}
    for path in root.rglob("*"):
        if path.is_symlink():
            raise ValueError(f"unexpected staged symlink: {path}")
        if path.is_dir():
            continue
        if not path.is_file():
            raise ValueError(f"unexpected staged file type: {path}")
        files[path.relative_to(root).as_posix()] = path.read_bytes()
    return files


def inventory_digest(files):
    inventory = {name: hashlib.sha256(data).hexdigest() for name, data in files.items()}
    encoded = json.dumps(inventory, sort_keys=True, separators=(",", ":"), ensure_ascii=True)
    return hashlib.sha256(encoded.encode("ascii")).hexdigest()


def verify_profiles(files, version):
    for edition, api in (("ybx", "2.18"), ("ybx-studio", "2.26")):
        manifest = json.loads(files[f"{edition}/manifest.json"])
        if (manifest["app_id"], manifest["api"], manifest["version"]) != ("ybx", api, version):
            raise ValueError(f"unexpected {edition} identity for fixture {version}")
        line = f"local VERSION = '{version}'\n".encode("ascii")
        if files[f"{edition}/index.lua"].count(line) != 1:
            raise ValueError(f"unexpected {edition} entrypoint version")


def derive_candidate(base):
    if len(base) != 34 or inventory_digest(base) != BASE_INVENTORY:
        raise ValueError("generated 1.7.10 inventory differs from reviewed source")
    verify_profiles(base, "1.7.10")
    candidate = dict(base)
    for path, old in FIELDS.items():
        if base[path].count(old) != 1:
            raise ValueError(f"expected exactly one reviewed version field: {path}")
        candidate[path] = base[path].replace(old, old.replace(b"1.7.10", b"1.7.11"), 1)
    if {name for name in base if base[name] != candidate[name]} != set(FIELDS):
        raise ValueError("unexpected fixture delta")
    verify_profiles(candidate, "1.7.11")
    if inventory_digest(candidate) != CANDIDATE_INVENTORY:
        raise ValueError("derived 1.7.11 inventory differs from reviewed candidate")
    return candidate


def prepare(source, out):
    if out.exists() or out.is_symlink():
        raise FileExistsError(out)
    if out.resolve().is_relative_to(source.resolve()):
        raise ValueError("fixture output must be outside the original stage")
    base = read_stage(source)
    candidate = derive_candidate(base)
    out.mkdir(mode=0o700)
    for name, data in candidate.items():
        target = out / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
    if read_stage(out) != candidate or read_stage(source) != base:
        raise ValueError("fixture or original source changed during staging")
    print(f"PASS: source-only 1.7.11 fixture, {len(candidate)} files, five version fields, "
          f"inventory SHA256 {CANDIDATE_INVENTORY}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    prepare(args.source, args.out)
