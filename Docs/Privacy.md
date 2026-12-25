# Privacy

This page covers the version of Mobile Dive published by Navan Chauhan from [this repository](https://github.com/navanchauhan/mobile-dive). It is an independent fork of [Mobile Dive by PallavAg](https://github.com/PallavAg/mobile-dive) and is unaffiliated with Apple or OpenAI.

There is no advertising, analytics or tracking in the app. It has no account of its own.

## On your device

Pairing details, sign-in credentials and keys stay in the Keychain. A local VPN connects the app to developer services on the same device and can disconnect another VPN. It does not carry your internet traffic. Local diagnostics hold connection state, timing and counts, without screenshots, audio or typed text.

## During setup

If Apple’s developer support files are missing, the app says so and downloads them from a community mirror on GitHub, or from jsDelivr if GitHub can’t be reached. It sends device identifiers to Apple to authorize the installation. If you turn on Speak replies, the voice is downloaded once from Hugging Face.

## During a call

After you approve sharing, your voice, typed replies and your entire screen go to the AI service you chose. That includes notifications and anything you switch to. Sharing continues until you stop it.

- **Skydive** sends them to OpenAI, under your own ChatGPT account.
- **OpenRouter** sends your voice to ElevenLabs, and screen pictures and requests to the maker of the model you picked.

Those companies’ own privacy policies and terms apply.

## Session recordings

Recording is off by default. You turn it on for one call at a time under Settings → Evaluation.

A recording holds pictures of your entire screen, text you typed or the AI typed, the AI’s replies and actions, its instructions, timing, your device type, and microphone audio unless you turn that off. Anything visible or audible is included, such as notifications, names, messages and other people’s voices. Nothing is blurred or removed automatically.

**What it is for.** Recordings are meant for training and evaluating another AI model, Gemma, to control a phone.

**Where it goes.** Recordings stay on your device under iOS file protection. Nothing is sent automatically. A recording leaves only if you review it and choose **Export JSON** (or **Upload JSON to server** in internal builds with a configured server token). Anyone you send the file or server access to can see and hear everything in it.

**Taking part is optional.** Record only things you are comfortable sharing, on a test device if you can. Don’t record people who haven’t agreed. The terms of the AI service you use also apply to its replies and may limit how they can be reused.

**Deleting.** You can delete a recording from your device at any time. That does not delete copies you exported. Ask the person you gave a file to for its deletion. A model that was already trained on it can’t be made to forget it.

## Beta testing

If you use TestFlight, Apple collects crash and usage information and passes it, with any feedback you send, to the developer. See [Apple’s privacy policy](https://www.apple.com/legal/privacy/).

## Removing your data

Sign out and remove pairing in Settings, delete recordings under Evaluation, and remove the VPN in Settings → General → VPN & Device Management.

## Questions

Use the developer contact shown in TestFlight.
