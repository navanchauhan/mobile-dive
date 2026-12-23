# iPadOS checks

This fork targets iPadOS 27 and later. Use the built-in display with one full-screen app at a time, in portrait or either landscape orientation. A Magic Keyboard can stay attached. Split View, Slide Over, Stage Manager, windowed apps and external displays are outside this first version. Screen sharing includes the whole display and notifications. Stop before switching to sensitive content.

The 11-inch M4 iPad Air has a 2360 × 1640 display. At the 1536-pixel long-edge cap, its even-sized frames are 1536 × 1068 or 1068 × 1536. A 4:3 tablet instead fits 1536 × 1152 in landscape. The first rendered frame sets the call dimensions. When the display turns, the active image fits inside that canvas. Commands for the previous view and taps in the black bars are rejected.

## Appearance in build 33

Under **Settings → Appearance**, **System** follows the device setting. **Paper** and **Night** override the appearance for Mobile Dive. Changing this preference does not change other apps or the shared display settings. The app includes local copies of Abril Fatface, EB Garamond and Carlito with their SIL Open Font Licenses in iOS/App/Fonts.

## Keyboard layouts in build 34

Before a call, open **Settings → Keyboard** in Mobile Dive and select the layout that matches the iPad’s hardware keyboard. The default is US. The selection applies to both Skydive and Mix. It does not change iPadOS settings. If the layout is missing, choose **On-screen keyboard** and make sure the keys are visible. A connected Magic Keyboard can hide them.

For a physical check, use a blank, non-sensitive test field. Ask for a short sample with accents and punctuation from your layout. Check the exact result, including after a rotation or reconnect. If typing stopped midway, inspect the field before requesting any additional input. The simulator tests use synthetic input and cannot validate a physical keyboard.

## Task memory and continuation

Once setup is complete, open **Task memory** beside **Settings**. Enter a short objective, current goal, constraints, corrections, facts, confirmed outcomes and remaining work as needed. **Save** keeps these owner-written notes locally. Enter a new instruction and choose **Start with notes** or **Resume with new instruction** to share them with the selected backend through the ordinary call flow. Normal Start and Start with notes open Home once. Resume never presses Home. After sharing, switch directly from Mobile Dive to the intended full-screen app. The new instruction is sent once after a fresh foreground check and a new usable frame in the current orientation. The owner must explicitly request any further work. Normal Start, including the shortcut, creates a new task when sharing starts. Cancelling the picker leaves the existing slot intact.

**Pause and save progress** ends sharing. In **Task memory**, review progress, add facts or corrections, or use **Clear task memory** to reset the single slot. Stop also ends the call and records that the owner stopped it. Neither a pause, a stop nor relaunch automatically starts a call. A dropped call can reconnect within the existing screen share. Return to Mobile Dive and type the next instruction before control can continue. When the session opened an app by name and its launch process matched a recent foreground observation, an in-app reply or confirmation can bring it forward again. Changing apps, missing or stale observations, and ending sharing invalidate automatic return. The app never saves process or app identifiers in task memory. If prompted, switch to the desired app yourself. A failed or mismatched activation discards the queued step and requires a fresh instruction. An explicit Home command still works. Unanswered approval requests expire. The quiet limit and route lease still apply.

Before the driver receives an input the app saves its kind as pending. A delivery receipt means the driver accepted input. Verify the actual result yourself before recording an outcome. A crash or disconnect without a receipt leaves that input uncertain and blocks resume. If the result is hidden, leave it uncertain. When you can verify what happened, choose **I saw the result** or **I verified no change**, then save. Only request a retry after independently checking that nothing happened. The app has no queue of saved commands to replay. A model can still propose a similar action in response to a new request.

* The protected, backup-excluded local slot holds a versioned record up to 16 KiB with an integrity checksum. Each note is limited to 512 UTF-8 bytes. Keep credentials and sensitive material out of all fields. Paste checks can only catch common patterns. No microphone recording, screenshot, transcript, tool payload, coordinates or approval answer is journaled.
* Input metadata compacts from 25 entries to 13 while retaining position, totals by kind and outcome, review counts and the notes. Saved records expire for resume after 24 hours without an update. Invalid or incompatible records require clearing or starting fresh. Sign-in changes, switching backends, pairing changes and different Mix configurations invalidate or isolate the slot. Clearing app memory does not delete data already sent to a provider.
* Skydive gets a short historical digest on explicit resume or redial using the existing app context. Its server state and any server-side compaction are opaque. There is no reliable owner speech transcript or server resume token here. Restate spoken goals and corrections. During a call chain, suitable first and recent typed requests can survive a redial in RAM.
* Mix sends the digest with its normal tool requests. Its in-memory history is limited to 90 messages and 64 KiB, keeping tool requests with their results. It can retain the latest final speech recognition as unverified background in RAM. Screen text, speech recognition, tool results and model replies cannot grant approval. No raw message history is restored into a new connection.

## Asking for gestures on iPad

On an authorized call, try “Zoom in on the blue circle”, “Zoom out here” or “Long press the blue square”. Both backends use the native device input path. Skydive uses Mobile Dive’s strict, app-local text controls. Mix offers dedicated pinch and long-press tools on iPad. Tap, scroll and drag remain available. A swipe or app-level pan is a one-finger drag. Only ask to pan if the target app retained the zoom. A drag in a feed can change videos.

Pinch and long press must arrive alone. Each request needs a separate owner Allow for that location. Use the notification action while the original target remains visible. If answering switches apps, the foreground, rotation or target changes, or there is no usable fresh picture, the gesture can be refused. This can limit gestures on moving video. The app rejects a pinch that would cross the panel edge. After release it waits for a new picture. Fingers spread to twice their starting distance or squeeze to half over 0.4 seconds. The existing iPad long press holds a stationary contact for 704 ms. On both device families the new press-and-hold commands default to 900 ms and are bounded to five seconds. They require the same fresh panel, target and one-time confirmation. The other app determines the effect and can ignore a gesture or reset zoom on release.

Mobile Dive has no local viewer. There is no atomic double tap, automatic double-tap fallback, continuous two-finger pan, arbitrary multi-touch sequence or fixed reset. This adds no keyboard shortcuts, VoiceOver gestures, system Zoom settings or screen overlays. Pinch and the original app-local gesture tokens remain iPad-only. Synthetic tests cannot establish speech interpretation or app behavior on the physical Air.

A fresh in-app call goes Home once. A Control Center, Action button or Siri call can start in an already open app. Answering inside Mobile Dive can return to that app only if the live session still has a verified foreground binding and the process still belongs to it. Switching apps, stale identity, Home or an unknown process can require manual selection. Never expect a relaunch to restore a previous process. Check with synthetic content only.

## Local checks

Run `make test` before device testing. It exercises synthetic images, rotation, coordinate mapping, prompt dimensions, foreground changes and owner confirmation. After preparing the native library, run `make extended` for the additional offline checks.

Run the ordinary setup, test target and simulated call UI on a disposable simulator with the installed iOS 27 runtime. For example, on Xcode 27.0 use

```sh
FLIGHT_SIM_DEVICE=com.apple.CoreSimulator.SimDeviceType.iPad-Air-11-inch-M4 \
FLIGHT_SIM_RUNTIME=com.apple.CoreSimulator.SimRuntime.iOS-27-0 make ui
```

The UI suite uses local service doubles. It cannot verify system capture, hardware input delivery, the keyboard accessory or real pairing. For an authorized physical check, confirm the device and OS in Xcode first. In Mobile Dive, use **Settings → Test one tap** in each orientation with the blue target visible. Only a touch received by the target counts. Stop on any unexpected pairing, network, microphone or sharing prompt.

## Physical Air acceptance

Check **Settings → General → About** on the iPad itself. Confirm iPadOS 27 or later. Check the model name and the internal build in TestFlight. Never infer hardware availability from a simulator marked as paired. On a Mac, exclude simulated entries in Xcode’s Devices list.

With the owner's approval, follow the in-app setup on trusted Wi-Fi. Check the existing VPN first if it must stay connected. A connection check can replace it when the return route is missing. Stop if an unexpected VPN change is requested. The expected setup result is **Controls verified**. Skip account sign-in and use the target above.

Repeat the target check in portrait, landscape with the Magic Keyboard attached, opposite landscape with it detached, and portrait again. Let layout settle each time. Keep hands and trackpad off the target after pressing the test button. Expect **Touch verified** each time. Stop on an unexpected tap. Record only the OS version, build, orientation, result and any MD code. The local target requires no call, provider account, screen sharing or microphone access.
