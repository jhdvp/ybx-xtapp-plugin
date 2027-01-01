# Downloaded library — Studio and Legacy 1.7.10

Both editions build on the paged 1.7.9 source. Legacy embeds the shared status module for API 2.18.

The combined library preserves the warnings array. For each affected source,
the server may additionally supply a code in `warning_reasons`. Individual
shelves request `source_status=1` to include this information on later pages.
Connect, reconnect and inactive subscription notices pause background attempts
for that page. Manual refresh remains available. Timeout, failed and incomplete
responses keep the bounded retry policy. Older servers still show their
non-downloadable notices or the generic partial-library message.

Prepare the two sideload sources without network access, signing, or touching a reader:

    python3 scripts/prepare_paged_downloads.py /tmp/ybx-paged
    python3 scripts/build_ybx_stock_source.py /tmp/ybx-paged-stock --source /tmp/ybx-paged/ybx
    npm ci --no-audit --no-fund --prefix tests
    node tests/run-tests.js tests/PagedDownloadIndexTest.lua profiles/paged-downloads/download_index.lua
    node tests/run-tests.js tests/YbxAppTest.lua /tmp/ybx-paged/ybx/index.lua
    node tests/run-studio-tests.js --candidate /tmp/ybx-paged/ybx-studio

Like the existing Global Store profile, preparation checks every input against its release receipt before applying the integration patch. Both real entrypoints include exactly the same storage implementation. The generated inputs keep sideload identity `ybx`, Legacy API 2.18 and Studio API 2.26. The updater, 32 MiB EPUB limit, public server/position format and firmware are not changed.

Candidate **1.7.8** replaced the private 1.7.7 sideload test: the on-device
Studio error at index.lua:655 was reproduced with native Lua 5.4 configured
for signed 32-bit integers. The decimal FNV-1a offset became a float, so the
first XOR failed. The same unsigned bit pattern expressed as a hex integer
works on both widths. The 41-byte directory, checksum, filter and page bodies
remain byte-compatible with 1.7.7 on 64-bit Lua. Stable files and receipts are
untouched; 1.7.8 was a new candidate, not an overwritten 1.7.7 package.

Candidate **1.7.9** consists of the reviewed catalogue availability changes
plus this version increment. It fixes stale warnings, bounded retry recovery
and old/later callback ordering in Studio; truthful warnings for a partial
server response remain. Legacy changes only its candidate version. No existing
private artifact or stable release is overwritten, and the same persisted
download and position formats are retained.

Actual entrypoint GUI gate, four combinations (Legacy/Studio × stock/CrossPoint):

    node tests/run-paged-library-gui.js /tmp/ybx-paged

The numerical-ABI gate is separate: the CI job builds the official
Lua 5.4.8 source after checking its published SHA-256, with `LUA_32BITS=1`.
Invoke the same test runner with any already built interpreter and its
**expected** integer/float byte widths; it checks the actual configuration
before testing the frozen 1.7.7 page bytes, storage recovery, all four GUI
paths and the Studio position ledger:

    bash tests/run-paged-native-width-tests.sh /path/to/lua32 /tmp/ybx-paged 4 4
    bash tests/run-paged-native-width-tests.sh /path/to/lua32double /tmp/ybx-paged 4 8
    bash tests/run-paged-native-width-tests.sh /path/to/lua64 /tmp/ybx-paged 8 8

This verifies the numerical failure and compatible format in a real Lua VM,
not the reader's exact Lua build or physical SD behavior. Do not reset user
data or downgrade a 1.7.7 paged installation in place. Use recoverable test SD
snapshots, a separately exported and verified candidate, and the hardware gate.

## Data and failure contract

- Up to eight books use the existing inline format. A larger old library migrates at startup, or the ninth new download migrates the inline library. Existing EPUBs remain under their original names in the same file store. No book is copied or renamed. Credentials and EPUB contents are unchanged. Existing stock Studio position reports and acknowledgments are imported separately at the first ledger write; no network call is needed for either migration. Studio keeps previously recorded reader links, scoped to the current session owner. Signing out makes those links unusable for the next account.
- Private SD storage holds eight metadata rows per page. App state holds a compact 41-byte page descriptor: count, active bank, 12-bit per-row ID hints, filename/title lookup filters and a checksum of the exact published page bytes (plus one root checksum for the whole directory). Candidates that pass a filter are compared by exact ID or filename. The three-row UI fetches only the relevant pages and keeps one decoded page. There is no full-library JSON load or rewrite on each draw.
- Both bank filenames are reserved before a page is first published. If file quota stops the initial migration, the original inline library remains accessible for reading or deletion. A writer writes and verifies the **inactive** bank first; only then does a state save publish the new descriptor. An interrupted migration keeps the original inline state or the complete paged state. An unreadable or damaged selected page is an error, never proof that a file is absent. A stale page with matching lookup filters but different bytes is rejected. A pending transfer is recovered against the committed index before deleting an uncommitted partial. Deletion journals the owner's confirmed action and reconciles metadata on next launch if the file is absent; if the EPUB survives, the prior tracking marker is restored without overwriting a new one. A missing/failing state save must not report a successful download. The code does not deduce confirmed provider credit from any of these events.
- This is not unlimited storage. 240 pages × 8 rows is the format maximum (up to 480 private A/B files, below the SDK's 512-file quota). Other app files, available SD space or the state-size limit can cause an earlier explicit save failure. Counts do not reserve storage. Empty slots are reused; a later download may appear in an earlier vacated position.
- Reinstall/uninstall or switching app identity is **not** an upgrade. An old binary cannot understand the paged format. Do not downgrade in place after migration as a rollback method. For an authorized hardware rehearsal, preserve a recoverable copy of the test device's state and private files before upgrading. Keep the existing stable artifacts for unaffected devices.

## Stock Studio position delivery

The old 32-report FIFO could evict its oldest **unacknowledged** position, and its 128-document ACK cache could re-enqueue unchanged progress. Studio now keeps owner-scoped pending reports, stable retry IDs and last confirmed positions in a separate private, double-buffered ledger. The first unsent position and latest successor for one book are retained until acknowledgment; it never invents reading time. Repeated observations, delayed callbacks for an old account, transient HTTP errors, full-card writes and failed/ambiguous state saves are covered by the host suite. Legacy stock still has no native position writer when its host lacks that capability.

The stock ledger supports at most 96 × 24 document slots and reserves two private filenames for each page. The stock ledger and the download index **share** the same device file/state quotas, so neither format maximum is a promise of capacity. The 16 KiB app-state and 512-file private-directory limits and free SD space can all lower real capacity. Hardware testing should measure reader responsiveness and capacity with both a large downloaded library and stock pending positions present.

### Stock document identity recheck (source-only follow-on)

A same-sized replacement must not contribute a new stock position to a
previously cached document digest. Collection checks the known file size and
asks the stock ledger to verify the existing bounded KOReader partial MD5 only
when an observation would actually change its pending head or successor
(including cancellation of a superseded successor). A genuine no-op against
the head, successor or acknowledged position needs **no EPUB sample reads**.
The manual sync result reuses the same recent/linked counts, without a second
scan. A first uncached identity still uses the existing bounded hash.

A detected size/digest change or an unsuccessful read during verification
keeps the previous binding and reports the existing tracking error; the
affected observation is not queued and cannot delete a prior successor.
Other resolvable recent books and already durable reports remain eligible for
normal local queue handling. A real queue write/format error remains a queue
error. Explicitly opening the downloaded file through YBX retains its existing
clear/rebind behavior.

Each necessary recheck reads at most twelve 1-KiB EPUB samples, checks size
before and after hashing, adds no private files and preserves the 32-entry hash
cache. With 18 unchanged cached recent books, the synthetic stock collection
and manual action each perform 18 cheap size checks and zero EPUB sample reads.
This is not a full-file hash or an atomic snapshot of concurrent SD changes:
edits outside the sampled ranges, an evicted cache entry, unchanged readings
without an attempted ledger update and stale native reader metadata are
outside this bounded guard. A physical slow-SD responsiveness and rebind test
is still required. No time observations, position coordinate changes, provider
behavior, release version or existing artifact are part of this source-only
patch.

### Stock position ACK and bounded queue drain (source-only follow-on)

The generated Studio client previously sent only one durable position per
launch/manual action even if more remained. It also inherited the generic
automatic mirror fallback on an ambiguous position PUT. That wire body has
no server-visible stable event ID or original observation time, so an absent
reply does not prove a write was rejected.

On one existing launch/manual action, take one reader scan, then advance at
most 18 frozen reports on subsequent idle ticks. Continue only after a
HTTP 200 JSON reply identifies the exact detached document and supplies a
valid integer server-arrival timestamp, and the existing ledger has
durably acknowledged the precise owner/document/ID/sequence/position.
Freeze and recheck the next strictly later queued sequence under the same
owner and token. No extra reader scan, new ID or position, automatic repeat
after timeout/ambiguous/refused response, or new receipt protocol. A generic,
missing or mismatched 2xx reply leaves the head pending and displays the
localized unconfirmed-receipt message (13 locales). The backend response is evidence of local acceptance
only (including `upstream_held`); the timestamp is not original reading time
or provider delivery. The same document/timestamp reply is present in server
commits `971a7600`, `fbeca388` and `a28d8f39`. Older/unqualified servers lacking
that reply preserve the pending item, rather than inventing acceptance.

Only stock position PUT disables automatic mirror failover on missing
status and accepts exactly one terminal callback per request, including nil
or explicit refusal. Key acquisition accepts one terminal callback per hop;
its normal mirror fallback remains, but old-hop duplicates cannot change the
key or session. Later callbacks cannot alter the ledger, UI or retry clock; established catalogue and other request behavior, manual server
selection and previously confirmed 404/422 refusal/drop policy are unchanged
(the batch stops on either). Existing persistent FIFO/ACK/head/successor
logic remains intact. No guarantee that the server understands the original
time of a later manual/reopen retry: this stock firmware wire protocol does
not carry it. Native CrossPoint measured event drains and Legacy are
unchanged. An unverified later retry must not be presented as safe provider
delivery.

This patch follows the exact Stock identity recheck source stack. The
independent native event-tail work in #22 changed receipt-pinned base
entrypoints directly. The generated snapshot overlay below ports that exact
native change after the stock-drain overlay; do not merge #22 directly into
the pinned base or replace receipts to bypass the existing preparation check. No version/artifact/publish change.
Physical slow-SD, reconnect, actual firmware, native-width and complete
receipt-pinned preparation/release qualification remain separate.

## Native measured-reader snapshot protection (source-only follow-on)

The final generated overlay ports #22 at exact `bf333dd32b64fdbeb5e9f99b17427ba7aff63164`
to both Legacy and Studio without changing any receipt-pinned input, version,
stock position flow, producer or wire format. Only the native reader queue
tail changes: guard both acknowledged-prefix removal and ineligible-tail
cleanup by re-reading the exact observed bytes and checking the same owner
and token. Report read/write failure or drift and preserve the queue rather
than claiming success. Reject owner/token drift before sending. The existing
paged book lookup is retained, including the index-not-ready error and the
reader-map fallback. Legacy 2xx acknowledgement, 409/500/503 retention and
original firmware session identifiers/timestamps/duration are unchanged; a
local time receipt on a non-2xx position response is not a position ACK.

The compare/read/write guard is not an atomic CAS. Host-level producer/write
exclusion, physical SD/suspend/durability and Lua32 remain separate gates.
No generated artifact, version, stable receipt, native producer or transport
change is made here; do not merge the original direct-source #22 into pinned
inputs.

After preparation, run
`lua5.4 tests/ReaderEventSnapshotTest.lua <staged-dir>` from the repository root.
`python3 tests/test_reader_event_snapshot_profile.py` independently prepares
and reverses only this overlay to verify exact normalized #22 native bodies,
unchanged surrounding generated source, and the original #24 native bodies.

## Studio catalogue availability (source-only follow-on)

The aggregate Reading/All list can legitimately report warnings or
incomplete even when an individual source answers: the server fans out
to all connected providers and cabinet/cloud uploads. Only a complete response
to the exact account/page/query/sort clears its own warning. The health overlay
does not persist partial rows or failure metadata; a previous complete snapshot
is shown with the latest known partial status and is eligible for revalidation.
At most two idle retries are scheduled per page until its own verified complete
response; a new failure episode or account gets its own budget. A cooldown
does not consume attempts, and the displayed incomplete page has priority.
Late callbacks from a cancelled request or earlier account cannot replace it.
A recovery updates the matching list without dismissing unrelated errors or
closing a book detail screen. Legacy and the persisted paged/position formats
are unchanged.

The original catalogue recovery changes shipped in 1.7.9.
Previously exported 1.7.8 binaries and their receipts remain unchanged; do not
export or publish modified source as the same 1.7.8 artifact.

## Download file stat uncertainty (source-only follow-on)

A download index lookup distinguishes a verified existing EPUB, a positively
missing/short EPUB, and an unavailable file/index observation. A thrown size
query, an explicit I/O error or an invalid size must not be treated as proof
that the stored filename disappeared. Keep the old row and reader metadata;
an isolated stat failure does not invalidate the rest of the library.

Both generated editions display the existing storage check/retry wording
instead of showing Download for an unavailable observation. Recheck at the
actual download tap and again before committing the completed transfer.
If the old EPUB is now present or its state is unknown, refuse the replacement
and use the existing pending-file recovery path for the newly allocated file.
A verified missing/short file remains eligible for redownload; old hosts
returning nil with no error retain their established missing-file convention.
This is not a lock or atomic snapshot across the device file API and index;
physical SD disconnect/reconnect, slow-card and reboot tests are separate.

## Promotion is separate

Host tests are not physical SD durability tests. Before any stable release, officially export each exact staged source for its existing app identity, verify the binary identity, hashes, icons, source/resource readback and app-specific release gates. On a real supported test device, upgrade in place with a 32-book library, check the 33rd book, restart, open/sync the first and last, delete/redownload, simulate an interrupted write and verify recovery. Also measure load/render/save time on a slow SD and a larger library. No provider writes, OTA promotion or device install are part of the source PR. Global Store is a separate identity/profile; publishing this sideload source there is not authorized by this change.
