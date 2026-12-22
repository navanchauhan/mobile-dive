# iPadOS checks

This fork targets iPadOS 27 and later. Use the built-in display with one full-screen app at a time, in portrait or either landscape orientation. A Magic Keyboard can stay attached. Split View, Slide Over, Stage Manager, windowed apps and external displays are outside this first version. Screen sharing includes the whole display and notifications. Stop before switching to sensitive content.

The 11-inch M4 iPad Air has a 2360 × 1640 display. At the 1536-pixel long-edge cap, its even-sized frames are 1536 × 1068 or 1068 × 1536. A 4:3 tablet instead fits 1536 × 1152 in landscape. The first rendered frame sets the call dimensions. When the display turns, the active image fits inside that canvas. Commands for the previous view and taps in the black bars are rejected.

## Local checks

Run `make test` before device testing. It exercises synthetic images, rotation, coordinate mapping, prompt dimensions, foreground changes and owner confirmation. After preparing the native library, run `make extended` for the additional offline checks.

Run the ordinary setup, test target and simulated call UI on a disposable simulator with the installed iOS 27 runtime. For example, on Xcode 27.0 use

```sh
FLIGHT_SIM_DEVICE=com.apple.CoreSimulator.SimDeviceType.iPad-Air-11-inch-M4 \
FLIGHT_SIM_RUNTIME=com.apple.CoreSimulator.SimRuntime.iOS-27-0 make ui
```

The UI suite uses local service doubles. It cannot verify system capture, hardware input delivery, the keyboard accessory or real pairing. For an authorized physical check, confirm the device and OS in Xcode first. In Mobile Dive, use **Settings → Test one tap** in each orientation with the blue target visible. Only a touch received by the target counts. Stop on any unexpected pairing, network, microphone or sharing prompt.
