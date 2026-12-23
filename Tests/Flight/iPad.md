# iPadOS checks

This fork targets iPadOS 27 and later. Use the built-in display with one full-screen app at a time, in portrait or either landscape orientation. A Magic Keyboard can stay attached. Split View, Slide Over, Stage Manager, windowed apps and external displays are outside this first version. Screen sharing includes the whole display and notifications. Stop before switching to sensitive content.

The 11-inch M4 iPad Air has a 2360 × 1640 display. At the 1536-pixel long-edge cap, its even-sized frames are 1536 × 1068 or 1068 × 1536. A 4:3 tablet instead fits 1536 × 1152 in landscape. The first rendered frame sets the call dimensions. When the display turns, the active image fits inside that canvas. Commands for the previous view and taps in the black bars are rejected.

## Asking Skydive to zoom on iPad

Starting in build 30, during an already authorized Skydive call, try “Zoom in on the blue circle” or “Zoom out here.” Skydive can request a two-finger gesture at a visible detail in the foreground app. The fingers spread to twice their starting distance or squeeze to half the distance over 0.4 seconds, then lift. The app controls the resulting magnification. Some apps ignore the gesture or return to fit as soon as the fingers lift. If zoom holds, ask separately for a drag to pan. A drag in a video feed can change videos.

Mobile Dive has no local viewer. This feature adds no keyboard shortcuts, VoiceOver gestures, system Zoom settings or screen overlays. It leaves the iPhone and OpenRouter controls unchanged. There is no automatic double-tap fallback or fixed reset gesture.

The Skydive command must arrive alone. The app rejects a missing or changed display pose, a center in the black bars and a spread too close to the panel edge. After a pinch it needs a fresh frame before the next action. The offline tests use synthetic pictures and commands. They cannot establish how the model interprets speech, whether a particular app accepts the gesture, or how the Magic Keyboard and accessibility features behave on hardware.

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
