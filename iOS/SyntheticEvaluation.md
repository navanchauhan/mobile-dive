# Evaluation on this device

Open Settings → Evaluation and enable it for this visit. Each recording needs a separate confirmation. The recorder has no connection to shared screens, calls, device input, third-party apps, task memory, microphone, keyboard text, service requests or model outputs. Use runs for evaluation only. Training and distillation are excluded.

## Live board, schema 2

Choose Start live board and confirm. The navigation title reads Recording board while the draft exists. Tap any of twelve squares to set or change the destination. Move the dot directly or follow one suggestion. The independent local rule moves horizontally first, then vertically. It never moves automatically. It is deterministic and uses no model or service. A move against an edge is accepted and leaves the board unchanged.

Save run stops recording and encrypts the draft locally. Stop and discard drops the in-memory draft. Turning evaluation off, leaving, losing foreground or protected data, starting or rejoining a call, or reaching ten minutes also discards it. A new visit requires fresh consent. The limit is 128 inputs per run. There is no recovery of unfinished work.

Review opens the saved run on the originating device. Previous and Next step through the recorded observations, elapsed times, owner choices, rule suggestions, dispatches, receipts and visible results. The board raster is the image the app renders from its own state. An observation records generation of those pixels, without claiming display presentation or model attention. No device action runs during replay.

Each run has a random ID, one epoch, zero-based event indices, monotonic uptime in nanoseconds and one-based frame revisions. Each frame stores 128 × 96 row-major grayscale pixels from the top left and a SHA-256 digest. The objective is to reach the owner-selected target. The only eligible source is owned_board_v1 with horizontal_first_v1. Consent and rule context precede the initial frame and advice. Each input names a target cell, a direction or acceptance of the current suggestion. Input, dispatch and receipt reference the preceding frame event. The next observation is the basis for the changed or unchanged outcome and new advice. End closes the run. Every transition, suggestion, timestamp order, basis, outcome and raster is checked again before review and upload. Stale controls cannot act on a later revision or consent grant.

The policy interface accepts only board state and returns an optional direction. Adding a model requires separate owner approval, verified capture and evaluation rights, a supported local adapter and an explicit provenance and validation update. There is no generic capture route.

## Scripted grid, schema 1

Choose Start grid exercise and confirm. Move right and save completes one scripted step on a 3 × 2 grid. Review shows the authenticated before and after frames. The proposal, dispatch and receipt reference the initial frame. The outcome references the observed second frame. Existing grid archives remain readable.

## Storage and transport

The app seals validated JSON with authenticated HPKE from Apple CryptoKit (X25519, HKDF-SHA256, ChaChaPoly). A 32-byte encapsulated key precedes one encrypted message. The app’s private, unlocked, device-only Keychain group holds the recipient and sender keys. The optional receiver token is a separate item. Removing it preserves both keys. There is no key export, recovery key or backup. Only the originating installation with its original keys can replay a run. A Mac evaluator cannot open server ciphertext. Cross-device replay would require the owner to approve a recipient or export design.

Local ciphertext is protected while locked and excluded from backup. Limits are 128 runs, 64 MiB of ciphertext in total and 64 MiB per session. A full store refuses new runs. No expiry or automatic eviction applies. Delete local copy removes only this device’s run. The server owner must separately delete remote records and manage database backups.

Both exercises require a saved token, verified review and explicit upload confirmation. Only the fixed HTTPS receiver at dive-eval.darkfactoryinc.com is permitted. It receives schema, synthetic source ID, evaluation purpose, training_allowed=false, ciphertext and hashes. The bearer is shared without a per-session capability. No other sources are eligible. A durable attempt marker blocks duplicate creation even after a crash. Only identical PUTs of at most 4 MiB at the assigned session and chunk index can retry. A matching full SHA-256 seal receipt is required. Uncertain results stay blocked. Stop cannot recall an upload the server has already received.

Run the offline checks with bash Tests/Flight/Eval.sh. The simulator uses an in-memory vault, the production encryption and replay code, and a transport that denies network access. Offline transfer checks use a mock receiver.
