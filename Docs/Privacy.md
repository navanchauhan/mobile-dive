# Privacy

This policy covers the clean external beta of Mobile Dive (`1.0 (48)`) published by Navan Chauhan from [navanchauhan/mobile-dive](https://github.com/navanchauhan/mobile-dive/tree/external-48). It is an independent fork of [Mobile Dive by PallavAg](https://github.com/PallavAg/mobile-dive) and is unaffiliated with Apple or OpenAI.

There is no advertising, analytics, tracking, session recording, evaluation upload, or model-training collection in this build. The app has no account or backend server of its own.

## On your device

Pairing details, sign-in tokens, and API keys stay locally in the iOS/iPadOS Keychain (`WhenUnlockedThisDeviceOnly`). A local loopback packet-tunnel VPN connects the app only to paired developer services on the same device; it does not route or carry your internet traffic, though enabling it may disconnect another active VPN. Local diagnostics store connection state, timing, and counts without screenshots, audio, or typed text. Optional Task Memory notes stay on your device.

## During setup and optional voice downloads

If Apple’s developer support files are missing, setup discloses this and offers an optional download (~20.5 MB) from a public community mirror on GitHub (or jsDelivr fallback), and sends device identifiers to Apple (`gs.apple.com`) to authorize installation. If you turn on **Speak replies**, the voice model (~28 MB) is downloaded once from Hugging Face and runs locally on your device thereafter.

## During an active call

Nothing is shared until you explicitly start screen and microphone sharing using the system prompt. While a call is active, your microphone audio, typed replies, and your entire shared display—including notifications and any app you switch to—are sent directly to the AI service you chose until you stop the session:

- **Skydive (OpenAI):** sends your shared screen, voice, and typed replies to OpenAI under your ChatGPT account.
- **OpenRouter (alternative route):** sends your voice to ElevenLabs for transcription, and sends your shared screen images and requests through OpenRouter to the downstream model provider you selected.

Nothing is automatically blurred or redacted. Those third-party services’ own terms and privacy policies apply.

## Beta testing

If you install through TestFlight, Apple collects crash logs and usage diagnostics and delivers any feedback you submit to the developer under [Apple’s privacy policy](https://www.apple.com/legal/privacy/).

## Removing your data

Sign out and remove pairing in Mobile Dive Settings, clear Task Memory if used, and remove the Mobile Dive VPN configuration under iOS/iPadOS Settings → General → VPN & Device Management.

## Contact

Use the developer contact shown in TestFlight.
