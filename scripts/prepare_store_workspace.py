"""Derive a separate Store workspace from a reviewed, matching dual sideload stage.

This produces source only. Studio retains the existing workspace/listing ID;
the installed Store package identity must be verified independently on export.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PROFILE = ROOT / "profiles/global-store"


def read_stage(root):
    if root.is_symlink() or not root.is_dir():
        raise ValueError("expected a plain staged directory")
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
    hashes = {name: hashlib.sha256(data).hexdigest() for name, data in files.items()}
    encoded = json.dumps(hashes, sort_keys=True, separators=(",", ":"), ensure_ascii=True)
    return hashlib.sha256(encoded.encode("ascii")).hexdigest()


def verify_dual_version(files):
    versions = []
    for edition, api in (("ybx", "2.18"), ("ybx-studio", "2.26")):
        manifest = json.loads(files[f"{edition}/manifest.json"])
        version = manifest.get("version")
        if (manifest.get("app_id"), manifest.get("api")) != ("ybx", api) or not isinstance(version, str) or not re.fullmatch(r"\d+\.\d+\.\d+", version):
            raise ValueError(f"unexpected {edition} source identity/version")
        lines = re.findall(rb"^local VERSION = '([^']+)'$", files[f"{edition}/index.lua"], re.M)
        if lines != [version.encode("ascii")]:
            raise ValueError(f"unexpected {edition} entrypoint version")
        versions.append(version)
    if versions[0] != versions[1]:
        raise ValueError("Legacy and Gancao source versions differ")
    legacy_lock = files["ybx/src/lockscreen.lua"]
    versions_on_wire = re.findall(rb"sleep-image\?w=480&h=800&v=([0-9.]+)'", legacy_lock)
    if versions_on_wire != [versions[0].encode("ascii")]:
        raise ValueError("Legacy lock-screen version differs")
    return versions[0]


def prepare(source, out, expected_inventory):
    if out.exists() or out.is_symlink():
        raise FileExistsError(out)
    if out.resolve().is_relative_to(source.resolve()):
        raise ValueError("Store output must be outside the canonical stage")
    if not re.fullmatch(r"[0-9a-f]{64}", expected_inventory):
        raise ValueError("expected reviewed inventory SHA-256")
    before = read_stage(source)
    if inventory_digest(before) != expected_inventory:
        raise ValueError("canonical stage differs from reviewed inventory")
    version = verify_dual_version(before)
    if any(not name.startswith(("ybx/", "ybx-studio/")) for name in before):
        raise ValueError("unexpected canonical stage path")
    canonical = {name.removeprefix("ybx-studio/"): data for name, data in before.items()
                 if name.startswith("ybx-studio/")}
    if "app/store_update_help.lua" in canonical:
        raise ValueError("canonical sideload stage already has a Store overlay")
    with tempfile.TemporaryDirectory() as td:
        stage = Path(td)
        for name, data in canonical.items():
            path = stage / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        patch = PROFILE / "workspace.patch"
        subprocess.run(["git", "apply", "--no-index", "--check", "--whitespace=error", str(patch)], cwd=stage, check=True)
        subprocess.run(["git", "apply", "--no-index", "--whitespace=error", str(patch)], cwd=stage, check=True)
        helper = (PROFILE / "store_update_help.lua").read_bytes()
        (stage / "app/store_update_help.lua").write_bytes(helper)
        result = read_stage(stage)
        if set(result) != set(canonical) | {"app/store_update_help.lua"} or {name for name in canonical if result[name] != canonical[name]} != {"index.lua"}:
            raise ValueError("unexpected Store overlay changes")
        # Guard against future partial/offset application: reverse the exact
        # patch in scratch and compare all files with the original canonical.
        (stage / "app/store_update_help.lua").unlink()
        subprocess.run(["git", "apply", "--no-index", "--reverse", "--whitespace=error", str(patch)], cwd=stage, check=True)
        if read_stage(stage) != canonical or read_stage(source) != before:
            raise ValueError("Store overlay did not reverse to reviewed source")
        # Only publish the output directory after all source checks succeeded.
        out.mkdir(mode=0o700)
        for name, data in result.items():
            path = out / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
    if read_stage(out) != result:
        raise ValueError("Store workspace output differs from generated source")
    print(f"Store workspace {version}, API 2.26, {len(result)} files, inventory SHA256 {inventory_digest(result)}")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("source", type=Path, help="reviewed dual Legacy/Gancao stage")
    cli.add_argument("out", type=Path, help="new isolated Store workspace source directory")
    cli.add_argument("--expected-inventory-sha256", required=True, help="canonical dual-stage reviewed inventory digest")
    args = cli.parse_args()
    prepare(args.source, args.out, args.expected_inventory_sha256)
