# Downloaded library: source candidate 1.7.7 (NOT a release)

Prepare the two sideload sources without network access, signing, or touching a reader:

    python3 scripts/prepare_paged_downloads.py /tmp/ybx-paged
    python3 scripts/build_ybx_stock_source.py /tmp/ybx-paged-stock --source /tmp/ybx-paged/ybx
    npm ci --no-audit --no-fund --prefix tests
    node tests/run-tests.js tests/PagedDownloadIndexTest.lua profiles/paged-downloads/download_index.lua
    node tests/run-tests.js tests/YbxAppTest.lua /tmp/ybx-paged/ybx/index.lua
    node tests/run-studio-tests.js --candidate /tmp/ybx-paged/ybx-studio

Like the existing Global Store profile, preparation checks every input against its release receipt before applying the integration patch. Both real entrypoints include exactly the same storage implementation. The generated inputs keep sideload identity `ybx`, Legacy API 2.18 and Studio API 2.26. The updater, 32 MiB EPUB limit, public server/position format and firmware are not changed.

Actual entrypoint GUI gate, four combinations (Legacy/Studio × stock/CrossPoint):

    node tests/run-paged-library-gui.js /tmp/ybx-paged

## Data and failure contract

- Up to eight books use the existing inline format. A larger old library migrates at startup, or the ninth new download migrates the inline library. Existing EPUBs remain under their original names in the same file store. No book is copied or renamed. Credentials, reported progress and queued reports are not migrated. Studio keeps previously recorded reader links, scoped to the current session owner. Signing out makes those links unusable for the next account.
- Private SD storage holds eight metadata rows per page. App state holds a compact 41-byte page descriptor: count, active bank, 12-bit per-row ID hints, filename/title lookup filters and a checksum of the exact published page bytes (plus one root checksum for the whole directory). Candidates that pass a filter are compared by exact ID or filename. The three-row UI fetches only the relevant pages and keeps one decoded page. There is no full-library JSON load or rewrite on each draw.
- A writer writes and verifies the **inactive** bank first; only then does a state save publish the new descriptor. An interrupted migration keeps the original inline state or the complete paged state. An unreadable or damaged selected page is an error, never proof that a file is absent. A stale page with matching lookup filters but different bytes is rejected. A pending transfer is recovered against the committed index before deleting an uncommitted partial. Deletion journals the owner's confirmed action and reconciles metadata on next launch if the file is absent; if the EPUB survives, the prior tracking marker is restored without overwriting a new one. A missing/failing state save must not report a successful download. The code does not deduce confirmed provider credit from any of these events.
- This is not unlimited storage. 240 pages × 8 rows is the format maximum (up to 480 private A/B files, below the SDK's 512-file quota). Other app files, available SD space or the state-size limit can cause an earlier explicit save failure. Counts do not reserve storage. Empty slots are reused; a later download may appear in an earlier vacated position.
- Reinstall/uninstall or switching app identity is **not** an upgrade. An old binary cannot understand the paged format. Do not downgrade in place after migration as a rollback method. For an authorized hardware rehearsal, preserve a recoverable copy of the test device's state and private files before upgrading. Keep the existing stable artifacts for unaffected devices.

## Promotion is separate

Host tests are not physical SD durability tests. Before any stable release, officially export each exact staged source for its existing app identity, verify the binary identity, hashes, icons, source/resource readback and app-specific release gates. On a real supported test device, upgrade in place with a 32-book library, check the 33rd book, restart, open/sync the first and last, delete/redownload, simulate an interrupted write and verify recovery. Also measure load/render/save time on a slow SD and a larger library. No provider writes, OTA promotion or device install are part of the source PR. Global Store is a separate identity/profile; publishing this sideload source there is not authorized by this change.
