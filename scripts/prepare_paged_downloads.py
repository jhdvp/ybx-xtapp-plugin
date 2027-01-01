"""Prepare source-only Legacy and Studio sideload candidates from exact stable receipts."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PROFILE = ROOT / "profiles/paged-downloads"
INPUTS = (("ybx", "legacy-1.7.6.json", "source_files", "2.18"),
          ("ybx-studio", "1.7.5.json", "files", "2.26"))
MARKER = b"-- INSERT SHARED DOWNLOAD INDEX\n"


def prepare(out):
    if out.exists() or out.is_symlink():
        raise FileExistsError(out)
    with tempfile.TemporaryDirectory() as td:
        staged = Path(td)
        for edition, receipt, key, _ in INPUTS:
            files = json.loads((ROOT / "releases" / receipt).read_bytes())[key]
            for name, digest in files.items():
                rel = Path(name)
                if rel.is_absolute() or ".." in rel.parts:
                    raise ValueError(f"unsafe source path: {name}")
                data = (ROOT / "source" / edition / rel).read_bytes()
                if hashlib.sha256(data).hexdigest() != digest:
                    raise ValueError(f"{edition}/{name} differs from its reviewed receipt")
                dest = staged / edition / rel
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_bytes(data)
        subprocess.run(["git", "apply", "--no-index", "--unidiff-zero", "--whitespace=error",
                        str(PROFILE / "integration.patch")], cwd=staged, check=True)
        for edition, _, _, api in INPUTS:
            path = staged / edition / "index.lua"
            src = path.read_bytes()
            if src.count(MARKER) != 1:
                raise ValueError(f"missing unique index anchor in {edition}")
            path.write_bytes(src.replace(MARKER, (PROFILE / "download_index.lua").read_bytes()))
            manifest = json.loads((path.parent / "manifest.json").read_bytes())
            if (manifest["app_id"], manifest["api"], manifest["version"]) != ("ybx", api, "1.7.9"):
                raise ValueError(f"unexpected {edition} candidate identity")
        shutil.copyfile(PROFILE / "stock_queue.lua", staged / "ybx-studio/app/stock_queue.lua")
        subprocess.run(["git", "apply", "--no-index", "--whitespace=error",
                        str(PROFILE / "stock.integration.patch")], cwd=staged, check=True)
        subprocess.run(["git", "apply", "--no-index", "--whitespace=error",
                        str(PROFILE / "catalog-health.integration.patch")], cwd=staged, check=True)
        subprocess.run(["git", "apply", "--no-index", "--whitespace=error",
                        str(PROFILE / "source-status.patch")], cwd=staged, check=True)
        shutil.copyfile(PROFILE / "catalog_status.lua", staged / "ybx-studio/app/catalog_status.lua")
        subprocess.run(["git", "apply", "--no-index", "--whitespace=error",
                        str(PROFILE / "legacy-status.patch")], cwd=staged, check=True)
        subprocess.run(["git", "apply", "--no-index", "--whitespace=error",
                        str(PROFILE / "stock-identity.integration.patch")], cwd=staged, check=True)
        legacy = staged / "ybx/index.lua"
        marker = b"-- INLINE CATALOG STATUS"
        if legacy.read_bytes().count(marker) != 1:
            raise ValueError("expected one Legacy catalog module anchor")
        legacy.write_bytes(legacy.read_bytes().replace(marker, (PROFILE / "catalog_status.lua").read_bytes()))
        subprocess.run(["git", "apply", "--no-index", "--whitespace=error",
                        str(PROFILE / "stock-drain.integration.patch")], cwd=staged, check=True)
        subprocess.run(["git", "apply", "--no-index", "--whitespace=error",
                        str(PROFILE / "native-reader-snapshot.integration.patch")], cwd=staged, check=True)
        subprocess.run(["git", "apply", "--no-index", "--whitespace=error",
                        str(PROFILE / "file-stat.integration.patch")], cwd=staged, check=True)
        shutil.copytree(staged, out)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("out", type=Path)
    prepare(cli.parse_args().out)
