# Synthetic evaluation, schema 1

Open Settings → Synthetic evaluation. Enable it for this visit, start the grid exercise and confirm. Stop discards the in-memory draft. Move right and save completes one scripted step on a 3 × 2 grid. Open Review to see the authenticated before and after frames. Leaving the sheet or losing foreground activity disables evaluation and cancels pending work. An upload already received by the server cannot be recalled by cancellation.

The fixture has no input adapter for a call, model, display, microphone, keyboard, task memory or device automation. The only recorded content is the built-in grid, its fixed objective and its scripted transition. Evaluation only. Do not use runs for training or distillation. Replay reads two rasters and checks their hashes, event sequence and causal references. It never dispatches input.

Each run has a random ID, one epoch, monotonic uptime in nanoseconds, zero-based sequence numbers, and two revisions of a top-left row-major grayscale raster. The proposal, dispatch and receipt reference the initial frame event. The outcome references the observed second frame. Acceptance alone cannot establish success. Unknown provenance or a different event graph fails validation.

## Storage and transport

The device seals the validated JSON with authenticated HPKE from Apple CryptoKit (X25519, HKDF-SHA256, ChaChaPoly). A 32-byte encapsulated key precedes one encrypted message. Only the app’s private, unlocked, device-only Keychain group holds the recipient and sender keys. The optional bearer is a separate item. Removing it preserves both keys. There is no recovery key or backup. A server copy cannot restore a lost device key.

Local ciphertext is protected while locked and excluded from backup. Limits are 128 runs, 64 MiB of ciphertext in total and 64 MiB per session. A full store refuses new runs. No expiry or automatic eviction applies. Delete local copy removes only this device’s run. The server owner must separately delete remote records and manage database backups.

Upload requires a saved token, a verified review and explicit confirmation. Only the fixed HTTPS receiver at dive-eval.darkfactoryinc.com is permitted. The server receives minimal evaluation metadata, ciphertext and its hashes. The receiver uses shared bearer authentication without a per-session capability. Keep this feature synthetic only. A durable attempt marker blocks duplicate creation even after a crash. Only identical PUTs at the assigned session and chunk index can retry. A matching full SHA-256 seal receipt is required. Uncertain results stay blocked.

Run the offline checks with `bash Tests/Flight/Eval.sh`. The simulator check uses an in-memory vault and denies network. Release review must account for the new OS-provided CryptoKit usage and compare bundled encryption dependencies with the last approved version before distribution.
