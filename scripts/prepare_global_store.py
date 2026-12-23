"""Generate a local source directory; never contact Studio, a device or a server."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
VER = "1.7.5"
SID = "u-b32d2851"


def prepare(out: Path):
    # The receipt binds exact clean inputs. Select only release files, never a worktree copy.
    receipt = json.loads((ROOT / "releases" / f"{VER}.json").read_bytes())
    src = ROOT / "source/ybx-studio"
    profile = ROOT / "profiles/global-store"
    if out.exists() or out.is_symlink():
        raise FileExistsError(out)
    with tempfile.TemporaryDirectory() as td:
        staged = Path(td)
        for name, sha in receipt["files"].items():
            rel = Path(name)
            if rel.is_absolute() or ".." in rel.parts:
                raise ValueError(f"invalid receipt path: {name}")
            data = (src / rel).read_bytes()
            if hashlib.sha256(data).hexdigest() != sha:
                raise ValueError(f"source differs from reviewed release: {name}")
            dest = staged / rel
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(data)
        subprocess.run(["git", "apply", "--no-index", "--unidiff-zero", "--whitespace=error",
                        str(profile / f"{VER}.patch")], cwd=staged, check=True)
        shutil.copyfile(profile / "store_update_help.lua", staged / "app/store_update_help.lua")
        manifest = json.loads((staged / "manifest.json").read_bytes())
        if (manifest["app_id"], manifest["api"], manifest["version"]) != (SID, "2.26", VER):
            raise ValueError("unexpected staged app identity, API or version")
        shutil.copytree(staged, out)  # refuses to overwrite an existing destination


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("out", type=Path)
    prepare(cli.parse_args().out)
