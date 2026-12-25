# Evaluation and session recording on this device

Open Settings → Evaluation and enable it for this visit. Live Skydive session recording is off by default and requires explicit per-call arming. The standalone live board and scripted grid remain available separately for offline evaluation.

## Live Skydive sessions, schema 3

Choose **Record next Skydive session** in Settings → Evaluation and confirm. Recording is armed for one foreground Skydive call only and disarms automatically when the call ends. Toggle **Include microphone audio** to capture spoken instructions (downsampled to 16 kHz mono PCM16) alongside screen frames and actions. Do not open passwords, banking, or private messages while recording.

During a recorded Skydive call, Mobile Dive captures:
- RGB JPEG screen frames (scaled to at most 1024 px on the long edge, quality 0.72) with dimensions, fitted area, monotonic timestamps, and SHA-256 digests. Every incoming command batch flushes the exact latest frame sent to Skydive (`pre_action`) before recording commands, preventing passive-throttle grounding mismatches.
- Every Skydive command (`computer.click`, `computer.move`, `computer.scroll`, `computer.drag`, `computer.hold`, `computer.release`, `computer.text`, `computer.press`, `computer.hotkey`, `computer.confirm`, `computer.hangup`) with `batch_id`/`batch_index` turn grouping, raw pixel arguments, normalized `[0, 1]` dispatched gestures, and execution receipts.
- System prompt (`PilotInstructions`) and task-continuation context, Skydive replies/questions (`computer.ink`), typed owner replies, confirmation decisions, safety blocks, and screen view changes.
- Optional 16 kHz mono PCM16 microphone audio with timeline anchors (gap detection + `SpokenReply` TTS-echo flags, capped at 12 MiB audio / 28 MiB raw total so background encoding stays well within iOS memory budgets and the 64 MiB session cap).

When the call ends (or if you tap **Save now** / **Discard** from Mobile Dive during the call), recording stops synchronously, disarms, saves locally under iOS complete file protection, and appears under **On this device**. Review saved frames and actions in Settings → Evaluation, then tap **Upload JSON to server** (uploads plain JSON over HTTPS + Bearer token to `dive-eval.darkfactoryinc.com`), **Export JSON** (saves a plain `.json` file directly via Files/AirDrop without needing a Mac key), or **Delete local copy**.

To unpack a downloaded or exported `.json` session on your Mac or training server:
```sh
bash Tools/build-replay.sh
build/MacReplay/dive-replay unpack /path/to/session.json /path/to/output-dir
```
Plain `.json` files unpack non-interactively with no Keychain or fingerprint prompt (encrypted `.dive` files from schema 1/2 still require fingerprint verification). `unpack` writes `frames/frame_0001.jpg`…, `audio.wav` + per-step `audio/step_XXXX.wav` slices (when recorded), `trace.json` (including `system_instructions`), and `trajectory.jsonl` (one step per observed frame pairing image paths, normalized `[0, 1]` coordinates, `audio_clip`/`audio_start_ms`/`audio_end_ms`/`audio_has_tts_echo`, user text, model replies, confirmations, `turns` grouped by `batch_id`, raw commands, normalized gestures, and receipts).

## Live board, schema 2

Choose Start live board and confirm. The navigation title reads Recording board while the draft exists. Tap any of twelve squares to set or change the destination. Move the dot directly or follow one suggestion. The independent local rule moves horizontally first, then vertically. It never moves automatically. It is deterministic and uses no model or service. A move against an edge is accepted and leaves the board unchanged.

Save run stops recording and encrypts the draft locally. Stop and discard drops the in-memory draft. Turning evaluation off, leaving, losing foreground or protected data, starting or rejoining a call, or reaching ten minutes also discards it. A new visit requires fresh consent. The limit is 128 inputs per run. There is no recovery of unfinished work.

Review opens the saved run on the originating device. Previous and Next step through the recorded observations, elapsed times, owner choices, rule suggestions, dispatches, receipts and visible results. The board raster is the image the app renders from its own state. An observation records generation of those pixels, without claiming display presentation or model attention. No device action runs during replay.

Each run has a random ID, one epoch, zero-based event indices, monotonic uptime in nanoseconds and one-based frame revisions. Each frame stores 128 × 96 row-major grayscale pixels from the top left and a SHA-256 digest. The objective is to reach the owner-selected target. The only eligible source is owned_board_v1 with horizontal_first_v1. Consent and rule context precede the initial frame and advice. Each input names a target cell, a direction or acceptance of the current suggestion. Input, dispatch and receipt reference the preceding frame event. The next observation is the basis for the changed or unchanged outcome and new advice. End closes the run. Every transition, suggestion, timestamp order, basis, outcome and raster is checked again before review and upload. Stale controls cannot act on a later revision or consent grant.

The policy interface accepts only board state and returns an optional direction. Adding a model requires separate owner approval, verified capture and evaluation rights, a supported local adapter and an explicit provenance and validation update. There is no generic capture route.

## Scripted grid, schema 1

Choose Start grid exercise and confirm. Move right and save completes one scripted step on a 3 × 2 grid. Review shows the authenticated before and after frames. The proposal, dispatch and receipt reference the initial frame. The outcome references the observed second frame. Existing grid archives remain readable.

## Storage and transport

The app seals validated JSON with authenticated HPKE from Apple CryptoKit (X25519, HKDF-SHA256, ChaChaPoly). A 32-byte encapsulated key precedes one encrypted message. The app’s private, unlocked, device-only Keychain group holds the recipient and sender keys. The optional receiver token is a separate item. Removing it preserves both keys. There is no key export, recovery key or backup. Only the originating installation with its original keys can open the local or receiver copy. Mac replay uses a separate, explicitly exported file.

Local ciphertext is protected while locked and excluded from backup. Limits are 128 runs, 64 MiB of ciphertext in total and 64 MiB per session. A full store refuses new runs. No expiry or automatic eviction applies. Delete local copy removes only this device’s run. The server owner must separately delete remote records and manage database backups.

Builds made with `DIVE_AUDIENCE=DIVE_PUBLIC` for outside testers contain no receiver, token field or upload button. Export to Mac is the only way out. In other builds, uploading to the receiver requires a saved token, verified review and explicit upload confirmation. Only the fixed HTTPS receiver at dive-eval.darkfactoryinc.com is permitted. It receives the schema, source ID, purpose, training_allowed (true only for schema 3), ciphertext and hashes. The bearer is shared without a per-session capability. No other sources are eligible. A durable attempt marker blocks duplicate creation even after a crash. Only identical PUTs of at most 4 MiB at the assigned session and chunk index can retry. A matching full SHA-256 seal receipt is required. Uncertain results stay blocked. Stop cannot recall an upload the server has already received.

Run the offline checks with bash Tests/Flight/Eval.sh. The simulator uses an in-memory vault, the production encryption and replay code, and a transport that denies network access. Offline transfer checks use a mock receiver.

## Replay one run on a Mac

Use a trusted Mac, a private interactive Terminal window and an offline location you control. Keep both devices in view. No sign-in, network, receiver token or cloud account is needed. A saved copy remains readable by the recipient even after local deletion.

1. From the repo root, build the command with `bash Tools/build-replay.sh`. Building and showing usage do not access Keychain. For first use only, run `build/MacReplay/dive-replay create` and type `create` when prompted. This creates a non-synchronizing Mac Keychain item for this user. An existing key is reused. Never paste or share a private key. Protect the Mac login, Keychain and backups. Loss of the key makes old exports unreadable.
2. Run `build/MacReplay/dive-replay recipient` to display the public code and SHA-256 fingerprint. On the iPhone or iPad, open Settings → Evaluation, enable it, then review the saved scripted grid or live board. Inspect the frames and actions before choosing Export to Mac.
3. Enter the Mac public code beginning with `dive1-` and choose Check recipient. Compare **all eight groups** with the fingerprint directly on the intended Mac. If any group differs, return to review. If every group matches, confirm the Mac and encrypt this run. Nothing is paired permanently. Each new export needs another confirmation.
4. Choose Save encrypted copy. The system file picker receives only encrypted bytes. Keep the file fingerprint visible and move the file to the Mac using a method you control. For offline transfer, use removable storage. A cloud location may sync the encrypted file. If the fingerprint is lost, export again and use the new file.
5. Run `build/MacReplay/dive-replay replay /path/to/file.dive` with the saved file’s actual name. Compare the file fingerprint directly with the exporting device. Type `match` only if every group agrees. Return steps forward, p goes back and q quits. The display shows the marker, target and timestamped events with frame references. No input is executed. Avoid terminal logging and screen sharing. Clear scrollback after replay.
6. Delete exported copies separately, including backups or synced copies. Removing the phone’s receiver token has no effect on the Mac key. The device has no revoke or remote delete function for exported files.

### Format and trust

The v1 file contains a fixed ASCII header `MobileDive/EvalExport/1` followed by LF, a fresh 32-byte HPKE encapsulation and one authenticated ciphertext. CryptoKit HPKE base mode uses X25519, HKDF-SHA256 and ChaChaPoly. The versioned header supplies the HPKE context. The header and encapsulation are authenticated as associated data. The recipient key, trace identifiers, provenance, evaluation-only flag, frames and event details are absent from the clear header. The file size and existence are visible.

The app verifies the saved ciphertext digest, opens the original with its device keys, revalidates the closed event graph and re-encodes only known fields. The Mac checks the 64 MiB limit, authenticated encryption, schema, provenance, frame hashes and event order, and canonical JSON. The tool never opens the device vault or a receiver payload. Schema 3 exports contain private screens, typed text, model output and optional audio. Handle unpacked folders accordingly. They are not encrypted.

Anyone with the public code can encrypt a new file. The direct file fingerprint comparison authenticates the selected copy to the owner. It does not establish hardware attestation or identity for a third party. A compromised endpoint or dishonest operator is outside this trust boundary. Losing either trusted display during verification means starting over. The app never exports a private key. Keychain storage does not imply hardware-backed keys.

### Offline verification

Run `bash Tests/Flight/Eval.sh` for fixed and interactive trace tests. `FLIGHT_EVAL_MAC=1 bash Tests/Flight/run.sh` adds an ephemeral Mac recipient to the disposable simulator suite. Its public code alone and the expected fingerprint reach XCTest. The simulator replaces the system file destination with its own sandbox. The Mac process imports the actual encrypted bytes using the same reader, validator and replay renderer as the command. The temporary private key exists only in that process. The bridge never uses the owner’s Keychain.
