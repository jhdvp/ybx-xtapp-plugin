# Reading time: XTApp source and receipt boundary

Source inventory at
[`71fd716d9f7e782a1bf69a8b65cf07748d11c958`](https://github.com/jhdvp/ybx-xtapp-plugin/tree/71fd716d9f7e782a1bf69a8b65cf07748d11c958).
Inspect the source entrypoints, not the current OTA version or the staged
package profiles: the source manifests name Legacy API 2.18 and Studio API
2.26. The host actually exposing the reader capability matters more than
the package label. No physical reader, current deployed API, provider
delivery or stable release is certified here.

## Stock Licorice/Gancao versus CrossPoint-capable hosts

| Source path | Evidence on this source | What it cannot establish |
| --- | --- | --- |
| Legacy on stock (no `crosspoint_reader_events`) | [Legacy app source](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx/index.lua#L880-L923) does not collect native reading sessions; the user can configure ordinary firmware KOSync with the separate key. Cloud statistics and download events are separate. | No active intervals, original timestamps/zones or receipt journal from stock Legacy. |
| Studio on stock | [`ctx.reader` summary, recent books, daily counters](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx-studio/app/reading.lua#L32-L100), [position-only branch](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx-studio/index.lua#L1157-L1210) and optional cumulative comparison diagnostics. | These are counters and positions, not individual active intervals. No source event ID, monotonic interval boundaries, original zone or exact edition proof can be recovered from their deltas. |
| Either edition on a host exposing `crosspoint_reader_events == true` | [Legacy drain](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx/index.lua#L921-L970) / [Studio drain](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx-studio/index.lua#L1212-L1258) relay a **firmware-supplied** native `reader.session` ID, document hash, Unix start, duration seconds and end progress. Neither Lua app infers duration from reading progress. | The conditional protocol is not evidence that a stock host supplies it, that a particular firmware measures active time correctly, or that its queue survives a crash or days offline. No original zone/edition is on this wire. |

The own-reader journal in [ybx-apps #292](https://github.com/jhdvp/ybx-apps/pull/292)
and zone-capture/runtime lanes [#293](https://github.com/jhdvp/ybx-apps/pull/293)
and [#294](https://github.com/jhdvp/ybx-apps/pull/294) concern compiled YBX
Reader clients. Their native session route and ACK are not an XTApp fallback.
A CrossPoint-native plugin and a CrossPoint-capable XTApp wrapper also must
not both submit the same reading observation under different IDs.

## Ordinary stock Studio position sync is not a measured session

Studio reports a downloaded EPUB identity (partial MD5), progress and a
[state-held device label](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx-studio/app/sync.lua#L131-L154)
(UUID, hash or literal `crosspoint` fallback) through Basic-authenticated
`PUT /api/v1/crosspoint/kosync/syncs/progress`. The
[wire body](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx-studio/app/sync.lua#L170-L181)
contains `document, progress, percentage, device, device_id` only. The local
label is not proof of durable device identity across state loss or relink. No duration,
book counters, or fabricated intervals. The owner-scoped bounded queue
`ybx-sync-queue.json` persists a local report ID once, reuses it on retry, and
[evicts the oldest reports over its bound](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx-studio/app/sync.lua#L183-L268).
That local ID is **not** included on the PUT wire. A 2xx is position-route
acceptance, not durable measured-event ACK or upstream credit. A 404/422
drops an unmappable *position*; this policy must not be copied to measured
session retention.

The server estimates time from positive text movement and reading speed,
bounded by elapsed time, and rejects implausible navigation
(`reading_metrics.reading_seconds` / `postgres_kosync._reading_seconds`).
It is estimated time, not an active-reading measurement. Backward position
reports remain valid; an unchanged position replay must not manufacture
fresh client minutes. Local device and cloud statistics are displayed
separately, not added.

## Studio comparison diagnostics (introduced 1.7.0)

The client snapshots a cumulative per-book `read_sec` counter, document,
`observed_at`, percent and a stable sample UUID. The owner-scoped
[`ybx-reader-diagnostics.json` module](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx-studio/app/diagnostics.lua)
writes before sending, retains IDs on retry, expires samples outside its
observation window, and drops older samples over 32. Batches at most 18
samples through paired Bearer-authenticated
`POST /api/v1/crosspoint/reading/diagnostics`. This is a comparison-only queue,
not a lossless active-interval journal. No book title, fabricated duration,
original reading timezone, or credited minutes are sent.

[Studio's callback](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx-studio/index.lua#L1118-L1149)
requires HTTP 200 and parsed acknowledgement IDs (`accepted` and/or
`duplicates`), checks owner/auth/generation for stale callbacks, and only
then rewrites local storage. The current module matches those response IDs
against its **whole retained queue**, not an immutable snapshot of the
sent batch. It is not a template for an exact-batch measured-time ACK.
A successful rewrite is needed before assuming local removal persisted.

Schema 29 stores diagnostics and receipt-time server estimate checkpoints
separately. The
[server diagnostic endpoint](https://github.com/jhdvp/xteink-yandex-books/blob/34ae2f93114a9543f4b35e3efe1fb09fcd922c70/src/xteink_yandex_bridge/crosspoint.py#L2048-L2090)
explicitly marks the history `accounting_effect: none`. Before schema support
it returns 503; runtime PostgreSQL never creates schema. Deduplication and
payload-conflict rejection apply [within a batch or while the same
account/device/sample identity remains in storage](https://github.com/jhdvp/xteink-yandex-books/blob/34ae2f93114a9543f4b35e3efe1fb09fcd922c70/src/xteink_yandex_bridge/xtapp_reading_diagnostics.py#L286-L322).
The [bounded retained history](https://github.com/jhdvp/xteink-yandex-books/blob/34ae2f93114a9543f4b35e3efe1fb09fcd922c70/src/xteink_yandex_bridge/xtapp_reading_diagnostics.py#L389-L425)
prunes to 128 samples per document and 2,048 per device/account. A previously
pruned ID may be accepted again (e.g. retry after 129 distinct samples of the
same document); neither permanent duplicate detection nor conflict rejection
is claimed. This is diagnostic sample storage, not a durable measured receipt
or reading-time credit. Counter reset, missing mapping, uncertain intervals
and server estimates across devices are comparison limitations, not times to
turn into earned minutes. Explicit reading-history deletion removes both diagnostic tables
for the account. Physical-device counter sleep/restart behavior remains
unverified.

## CrossPoint-capable XTApp: old transport is not V35 receipt retention

On the distinct native bridge, the Lua app binds a downloaded file to its
book hint and local owner via `reader-owner.txt`, `reader-books.json` and
the `.track` sidecar. It reads firmware-owned `reader-events.jsonl`, bounded
by 16 lines / 10 KiB. Historical
[Legacy source guidance](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx/README.txt#L26-L45)
documents new records dropped when this FIFO is full; physical persistence
is not qualified by the guidance. Startup avoids overwriting an existing
queue just because the state-save flag was lost. Book-map entries needed by
queued reports are preserved when a downloaded file is deleted.

A qualifying `reader.session` is sent individually to paired
Bearer-authenticated `POST /api/v1/crosspoint/events` with
`event,event_id,ts,book_id,doc,start,duration,progress_bp`. Here `event_id`,
start and duration are the firmware's values, not a Lua-generated estimate.
For retryable 409/503 under the same owner, the two exact entrypoints
leave the raw queue unchanged; a retry uses the same ID and interval.
Before removing a prefix they compare the current file to the submitted
raw snapshot. Non-2xx is **not** a general promise of durable retention
across account/authentication changes.

**Limitations at this exact source:**

- Both manual drains remove the acknowledged prefix on **any HTTP 2xx**,
  without inspecting the body. A 204 or a 200 with only telemetry/position
  result deletes the record although neither proves the V35 receipt.
- Authenticated 401/403 responses on this event route are intercepted before the
  drain callback in [Legacy](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx/index.lua#L745-L799)
  and [Studio](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx-studio/index.lua#L921-L996).
  If producer cleanup succeeds, `save_token('')` clears the token and
  rotates `event_owner`; raw `reader-events.jsonl` is not directly
  rewritten by that callback. After another pairing the previous owner's
  rows are no longer eligible and can be removed by the ordinary drain,
  without a receipt. A cleanup failure can instead keep the current
  owner/token. Do not recover old rows by copying them to a new owner or
  weakening the existing sign-out/privacy boundary.
- Invalid/unmatched-owner rows can be skipped and subsequently removed with
  the prefix; a tail with no eligible row is cleared. E.g. a `reader.session`
  with `start=0` is not accepted as a measured interval, but neither does
  this old client safely quarantine it. It must not be reconstructed using
  the current wall clock or new owner.
- Optional pre-sleep native upload is configured through the host's
  [Legacy](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx/index.lua#L2069-L2080)
  / [Studio](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/source/ybx-studio/index.lua#L2616-L2627)
  `crosspoint_reader_upload` API. Neither config describes a per-receipt
  ACK parser or bounded durable history capability. Do not invent its
  retention/ACK behavior from the Lua caller.

The server's merged [CrossPoint #413](https://github.com/jhdvp/xteink-yandex-books/pull/413)
source (see [exact handler](https://github.com/jhdvp/xteink-yandex-books/blob/34ae2f93114a9543f4b35e3efe1fb09fcd922c70/src/xteink_yandex_bridge/crosspoint.py#L2092-L2176))
can opt in to a local receipt before analytics and position processing.
The positive proof on this single-event response is
`local_time: {"scope":"local_receipt","status":"received"|"duplicate"}`,
emitted after the owning transaction commits. The proof is implicitly
bound to the specific request; it is not a generic per-batch ACK array.
Without an installed approved capture pin, in retain mode, or when input
does not qualify, the response may omit `local_time` even with HTTP success.
Explicit source validation, current binding, identity conflict, historical
attribution and storage failure can refuse capture. The old `reading`
field is distinct. An ancillary non-success response can still follow a
committed local receipt; retry must preserve the identical observation.
Never infer Yandex credit. See the [server CrossPoint contract](https://github.com/jhdvp/xteink-yandex-books/blob/34ae2f93114a9543f4b35e3efe1fb09fcd922c70/docs/reading-time35-crosspoint.md).
[Native #418](https://github.com/jhdvp/xteink-yandex-books/pull/418)
is a different device-authenticated own-reader route and must not be used
to upgrade either stock counters or native CrossPoint events by guessing.

**Compatibility HOLD:** do not change the existing production ACK behavior
to require `local_time` unconditionally. Against an older or capture-OFF
server it would strand all legitimate old clients' events. But equally do
not activate a new measured-ingress lane using the existing legacy any-2xx
drop and bounded cleanup policy as proof of end-to-end retention.

## Minimal next contract (proposal, no capture or rollout)

1. Stock: first obtain supported, evidence-backed host capability for
   original active interval, original event ID, source clock/date and
   device/book identity. Original zone/edition uncertain => unknown.
   With only `ctx.reader` counters/position, measured capture stays unavailable.
   No reconstruction from `read_sec`, page counters or last activity.
2. CrossPoint wrapper: negotiate an explicit supported receipt protocol
   before enabling a V35-retained source lane; both manual and native
   pre-sleep paths must obey it, or the pre-sleep path must not be used
   for that lane. Reuse firmware identity and immutable source timestamps;
   no dual submission to a second measured route. Store before sending.
3. For each in-flight exact request, verify a local receipt's scope/status
   under the same owner/device/generation, original ID and saved payload;
   delete only that acknowledged record after a successful durable
   rewrite. A 2xx without receipt proof, rejection, 409/503, expiry or
   transport loss is not permission to clear or restamp. Give rejected or
   unprovable events an explicit bounded retained/quarantined reason; no
   silent eviction or remapping after relink. If local capture succeeded
   but position/analytics failed, keep those outcomes separate. The
   response is never upstream time settlement.
4. Qualify mock-only: stable ID/payload through reopen, lost ACK,
   200-without-receipt, partial/malformed ACK for any future batch,
   identical duplicate, collision, 409/503, auth rotation/relink,
   write/read-back failure, full queue, explicit erasure, three days
   offline and original clocks/zones (unknown stays unknown). A physical
   host test is necessary for actual sleep/restart/SD persistence before
   any release claim. Server capture-OFF, capture and retain behavior,
   privacy, backup/restore and coordinated generation activation remain
   separate owner-approved gates. This file authorizes none of them.

## Source-only host characterization

The existing [Legacy test](https://github.com/jhdvp/ybx-xtapp-plugin/blob/71fd716d9f7e782a1bf69a8b65cf07748d11c958/tests/YbxAppTest.lua#L131-L139)
specifically asserts a retained 503 and deletion on 204 without a receipt
body. That asserts legacy behavior, not V35 accounting. At the pinned
tree, independent synthetic host runs with installed Lua 5.4/liblua
(x86_64, no firmware/network) passed `YbxAppTest.lua`, `StudioSyncTest.lua`
and `StudioDiagnosticsTest.lua`. Five additional characterization checks
against **each exact drain function** used only fake storage/transport:
503/409 retain stable ID and duration; 204/ordinary 200 delete without
`local_time`; failed SD rewrite retains; changed raw snapshot retains; and
unknown-start prefix/tail is dropped by the old logic. A second exact-function
synthetic review of both entrypoints covered twelve cases: 401/403 with
successful or failed native producer cleanup, and
409/503 retryable failure. Successful auth cleanup rotated the owner, left
raw bytes initially untouched, and after re-pair discarded old-owner rows
without a request; cleanup refusal retained the current owner/token and
raw bytes; 409/503 preserved the same-owner ID/duration. These checks are a
source-review receipt, not a new firmware or deployed server test. Do not
classify the dropped/retained source records as provider credits.
