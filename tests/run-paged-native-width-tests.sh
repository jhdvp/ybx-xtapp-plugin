#!/usr/bin/env bash
# Run with a native Lua interpreter of the explicitly expected numerical ABI.
# All reader, storage and network interactions in these suites are synthetic.
set -euo pipefail
if [ "$#" -ne 4 ]; then
  echo "usage: $0 LUA_EXECUTABLE STAGED_ROOT INTEGER_BYTES FLOAT_BYTES" >&2
  exit 2
fi
LUA="$(realpath "$1")"
STAGE="$(realpath "$2")"
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
export YBX_TEST_INTEGER_BYTES="$3" YBX_TEST_FLOAT_BYTES="$4"
"$LUA" -e 'assert(string.packsize("j")==tonumber(os.getenv("YBX_TEST_INTEGER_BYTES")));assert(string.packsize("n")==tonumber(os.getenv("YBX_TEST_FLOAT_BYTES")));print(_VERSION,math.maxinteger,string.packsize("n"))'
"$LUA" "$ROOT/tests/PagedIndexIntegerWidthTest.lua" "$ROOT/profiles/paged-downloads/download_index.lua"
"$LUA" "$ROOT/tests/PagedDownloadIndexTest.lua" "$ROOT/profiles/paged-downloads/download_index.lua"
for edition in ybx ybx-studio; do
  for mode in stock crosspoint; do
    "$LUA" "$ROOT/tests/PagedLibraryGuiTest.lua" "$STAGE/$edition" 32 "$mode"
  done
done
(cd "$STAGE/ybx-studio" && "$LUA" "$ROOT/tests/StockPositionLedgerTest.lua")
"$LUA" "$ROOT/tests/ReaderEventSnapshotTest.lua" "$STAGE"
