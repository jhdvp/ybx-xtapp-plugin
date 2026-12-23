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
