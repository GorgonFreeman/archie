# iPhone Photo Offloader: Spec v2

## Purpose

Copy every photo and video from an iPhone to a Mac, prove each copy is byte-identical, then delete from the iPhone only what was proven. No verification, no deletion.

## Scope

**In:**
- Full import of all photos and videos
- Checksum verification
- Delete-after-verify
- **A metadata sidecar JSON per asset** (see below)
- A "protect favourites" toggle
- A hand-picked list of protected albums

**Out (cut from v1):**
- iCloud Photos support
- A polished Mac UI
- Libimobiledevice, ImageCaptureCore, and any filesystem-level access
- Resume across apps or multiple devices
- Dedupe across imports
- Editing and re-encoding
- Cloud anything

## Components

1. **iPhone app (SwiftUI + PhotoKit).** This is where all the logic lives. It enumerates assets, exports originals, hashes them, sends them, and deletes verified ones.
2. **Mac receiver (Swift command-line tool).** It receives files, writes them safely, re-hashes them, and returns receipts. It makes no decisions about deletion.

## User settings (iPhone app)

- **Protect favourites:** on or off (default on).
- **Protected albums:** the user picks any number of regular albums by name. Stored by `PHAssetCollection.localIdentifier`.

An asset is **protected** if it is a favourite (and the toggle is on) or belongs to any protected album. Protected assets are still imported, and never deleted.

## Import flow

For each asset (`PHAsset`), the app transfers its resources via `PHAssetResourceManager`: original photo or video, RAW and JPEG partners, edited full-size render, and adjustment data. **Live Photo paired videos** (`pairedVideo` / `fullSizePairedVideo` / `adjustmentBasePairedVideo`) are **skipped** — only the still is archived (HEIC/JPEG as on device, no re-encode). Stand-alone videos are unchanged.

Hidden assets are included in the import.

Per resource:

1. **Phone:** Stream the original bytes without re-encoding. Compute SHA-256 over the exact bytes sent. Send the metadata (asset ID, resource type, original filename, creation date, size, hash) first, then the bytes.
2. **Mac:** Write to a temp file while hashing, then `F_FULLFSYNC` and close. Atomically rename to a **flat** `<filename>` under the archive root, adding a suffix on collisions and never overwriting. Reopen the final file and hash it again.
3. **Mac:** Reply with a receipt only if the final-file hash equals both the hash computed during receipt and the phone's declared hash. Otherwise reply with a failure, delete the temp file, and the phone retries (max 3 attempts).
4. **Phone:** Mark the resource as verified only on a matching receipt.
5. **Mac:** Append a record to `manifest.jsonl` (asset ID, resource, path, size, hash, timestamp).
6. **Settle (rename-as-we-go):** After every resource and the sidecar have receipts, the phone sends `ASSET_SETTLE`. The Mac date-renames that asset’s files (one PhotoKit `creationDate` for all resources), rewrites the sidecar paths, patches `manifest.jsonl`, then replies `ASSET_SETTLED`. On settle failure the phone retains the asset. Delete runs only after settle ack. Backlog tool: `scripts/chive_archive.js` under the same archive lock.

If the phone cannot read an original (for example, it is not on the device), the asset is marked failed and retained.

## Metadata sidecar

PhotoKit holds information that is not in the original files: corrected locations and dates, favourite status, album membership. Deleting the asset destroys it, so it is preserved per asset.

For each asset, the phone builds a JSON file and sends it through the same hashed, verified path as the media. The Mac stores it next to the primary file as `<primary filename>.asset.json`.

Fields (confirm against the real iOS version in the spike):

- `assetId` (`localIdentifier`), `importedAt`, device model, iOS version
- `creationDate` and `modificationDate` (as PhotoKit reports them, including user corrections)
- `location`: latitude, longitude, altitude, as PhotoKit reports them (including user corrections)
- `isFavorite`, `isHidden`
- `albums`: name and `localIdentifier` for every regular-album membership
- `mediaType`, `subtypes` (Live Photo, screenshot, panorama, slo-mo, etc.), `burstIdentifier`
- `pixelWidth`, `pixelHeight`, `duration`
- `resources`: for each, type, original filename, size, SHA-256, and relative path on the Mac

Favourite and album values are a snapshot as of import time. Deletion decisions still re-read them fresh.

Out of scope: people, scene labels, captions, keywords (no public PhotoKit access, to be confirmed in the spike). These can be added later by running Vision on the Mac copies.

## Deletion rule

An asset is **eligible** only if all of the following hold:

- Every one of its resources has a verified receipt from this run.
- Its metadata sidecar has a verified receipt too. Without a stored sidecar, the asset is retained.
- It is not protected, evaluated **fresh at delete time** (favourite flag and album membership re-read from PhotoKit).
- Photos authorization is **full access**. Under limited access, the app never deletes.

Eligible assets are deleted with `PHAssetChangeRequest.deleteAssets` when the user taps **Delete Verified**, **pauses**, or the import **finishes**. Import and Scan leftovers share that button; it stays inactive until something is verified and ready. On pause, Photos confirmation also runs immediately for assets already verified. **Protect last 30 days** (default on) keeps verified recent assets on the phone; they are recorded in `.recent_seen_log` and queued for Delete Verified once older than 30 days. iOS shows one confirmation prompt per flush; that prompt cannot be suppressed. Deleted items go to Recently Deleted for 30 days.

**Scan leftovers** (explicit button only — not on import or launch): the Mac streams per-sidecar SHA-256 verification; the phone queues matching library assets for **Delete Verified**. Incomplete archive assets are counted and skipped. **Import** transfers only and does not scan first.

Deletion is gated by a `VerifiedCopy` proof type that can only be built when every media resource and the sidecar have a Mac RECEIPT whose hash and size match what the phone sent. No proof → no delete. Protection and full-access checks run fresh immediately before each delete. A disconnect, crash, failed transfer, or declined Photos prompt leaves that asset on the phone.

The UI reports running counts of imported, verified, deleted, retained (and why: protected, failed, unreadable, sidecar failed, limited access, delete declined).

## Protocol

- **Discovery:** Bonjour on the local network. Mac advertises, phone connects. (USB transport is a possible later addition.)
- **Security:** TLS, with a one-time PIN shown on the Mac and entered on the phone to pair.
- **Messages:** length-prefixed frames. HELLO, ASSET_BEGIN (metadata), CHUNK (bytes), RESOURCE_END (phone's hash), RECEIPT or FAIL, SESSION_END. The sidecar JSON travels as one more resource of the asset, in the same frames.
- **Chunking:** about 1 to 4 MB per chunk, with backpressure so the phone never buffers a whole video in memory.

## Constraints and known limits

- The idle timer stays disabled while Archie is in the foreground, so the screen stays awake. Import auto-pauses when the app backgrounds.
- Developer-signed builds expire after 7 days (free account) and need re-installing from Xcode.
- The Mac archive is not a backup. Back it up separately before the first deletion.
- Photos privacy permission is required. The app should refuse to run import-and-delete without full access.

## Acceptance criteria

1. Every file on the Mac matches its phone-side SHA-256 after an independent re-read.
2. Killing the transfer at any point (app, Mac, network) deletes nothing and leaves no partial file in the final archive.
3. Re-running after an interruption does not duplicate or corrupt verified files.
4. Favourites (when protected) and protected-album assets are never deleted, including when album membership changes between import and delete.
5. An asset with any unverified or missing resource is never deleted.
6. Live Photos arrive as the still only (no paired video); RAW+JPEG and edited photos still include their non-paired components.
7. Limited-access authorization blocks deletion.
8. The app reports counts of imported, verified, failed, retained, and deleted assets.
9. Every imported asset has a sidecar that parses as valid JSON, lists all its resources with matching hashes, and carries its location, favourite and album data. An asset whose sidecar failed verification is never deleted.
10. A photo whose location or date was edited in Photos shows the edited values in its sidecar.

## Build order

1. **Spike (1 day):** PhotoKit enumeration of a test library on a real phone. Export resources, check protection logic, delete a test asset and confirm it lands in Recently Deleted. Dump every metadata field PhotoKit returns for a sample of assets (including edited-location ones) to settle the sidecar schema, and check whether anything about people or scenes is exposed.
2. **Mac receiver and protocol:** hashing, atomic writes, receipts, manifest. No deletion yet.
3. **Phone import loop and verification.** Test with interrupted transfers.
4. **Delete-as-you-go, summary counts, and settings.** Test against the acceptance criteria on a throwaway library first.
5. **Run on the real library** in stages, with a Mac backup in place.
