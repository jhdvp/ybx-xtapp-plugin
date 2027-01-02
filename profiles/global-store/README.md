# Global Store update profile (API 2.26)

Global listing [180 · YBX](https://inkapp.xteink.com/180-ybx-your-books-extended)
uses app ID `u-b32d2851`. Its existing 1.7.4 installation and the sideload edition
(`ybx`) have **different private files**. Installing a sideload package is not an
in-place upgrade of the Store copy. Do not uninstall YBX or replace it with a
different app ID. No change to a server feed can rewrite an installed app.

## Prepare, without publishing

From the repository root, against the pinned 1.7.5 source receipt:

    python3 scripts/prepare_global_store.py /tmp/ybx-global-store-1.7.5
    node tests/run-studio-tests.js --global-store /tmp/ybx-global-store-1.7.5

The destination must not exist. This generates **source only**, not a signed
package, Studio preview, device install, Store submission or approval. No
credentials or network are needed for staging. The canonical sideload source,
published packages, and API 2.18 bridge are not changed.

SDK 2.26 section 29 specifies `ctx.files.path` as `/AppFiles/<app_id>`.
The staged update screen points the Store identity to InkApp, keeps the normal
OTA only for the exact sideload identity, and disables download if the identity
is missing or unexpected. It does not interpret locale, hostname or user settings
as installation identity; it cannot change the behavior of already-installed
1.7.4 before that copy has been updated.

## Before Store rollout (owner + physical device required)

1. Use the existing **Global** project/listing (`u_c410dcba5c524789a6586fa34d935bcf`);
   verify both the existing and candidate manifest use app ID `u-b32d2851`,
   version transition 1.7.4 → 1.7.5 and unchanged minimum API 2.26. Keep original
   source/export and the available recovery procedure. Do not use a new listing,
   the separate CN demo project or a sideload export.
2. With the owner's authorization, export and inspect the actual Studio package.
   On supported physical X4 Pro and X4 Classic, test an **in-place** update of
   the existing Store identity using the vendor-supported test route. Seed a
   test account, a downloaded book/position and preferences; verify before and
   after restart that pairing, book/files and state persist. Confirm the new
   update screen never downloads the sideload package. A clean install or a
   host test is not evidence of state preservation by firmware.
3. Record versions, package digest, hardware/firmware and results. If the test
   route or recovery is unavailable, stop before submission rather than assuming
   a Store rollback is available. Submit/release the existing listing only on
   approval and after the physical checks. Then read back the public listing
   and perform a real device update through the Store.

## Current dual-release workspace (opt-in, source only)

Use a reviewed, matching Legacy/API 2.18 and Gancao/API 2.26 canonical
source stage, and its reviewed combined inventory SHA-256. For example, the
receipt-pinned 1.7.11 test fixture is generated separately from 1.7.10 using
`tests/prepare_paged_1711_fixture.py`. Do not relabel an old encrypted export.

    python3 scripts/prepare_store_workspace.py /tmp/ybx-dual-stage /tmp/ybx-store-workspace --expected-inventory-sha256 REVIEWED_DIGEST
    python3 tests/test_store_workspace.py

This opt-in path retains the verified existing Studio workspace source identity
`ybx` and applies only the Store update-origin guard and helper. The installed
Global Store identity must still be independently verified by the official
export/listing, not inferred from that source manifest. The ordinary sideload
source is untouched. The historical 1.7.5 generator above remains unchanged.
The generator requires equal versions in both manifests and entrypoints and in
the Legacy lock-screen query, verifies the entire input inventory, rejects
profile drift and never overwrites an existing output. New versions still need
review of the overlay and relevant runtime tests. Export both variants and
verify official package/resource receipts before any approved Market submission.
