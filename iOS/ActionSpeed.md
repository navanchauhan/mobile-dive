# Action speed on iPhone and iPad

Choose **Settings → Action speed** before a call. Mobile Dive saves the choice on this device. Both Skydive and Your own mix use it when a connection starts. **Balanced** is the default. No speed setting is sent to a provider.

| Choice | Minimum gap after a driver receipt | Text chunk limit | Gap from typing to the next typing step |
| --- | ---: | ---: | ---: |
| Deliberate | 420 ms | 16 characters | 95 ms |
| Balanced | 180 ms | 32 characters | 45 ms |
| Fast | 0 ms added | 120 characters | 0 ms added |

These are Mobile Dive settings. Desktop timing values are unknown. A character here is a Swift grapheme cluster. The existing 120-byte text splitter and keyboard layout checks still apply. A short word that fits in one chunk goes to the native keyboard in one operation. The app does not slow individual keystrokes within a chunk, change how long a finger stays down, or speed up the model, network or spoken replies.

## What happens between actions

The common delivery path uses system uptime. The first input has no artificial delay. Later input waits only for the remaining gap. Typing after a tap waits at least 200 ms for focus, even on Fast. Erase counts as typing. Return can submit a form, so it ends a typing sequence. All chunks of an input share its original dispatch deadline. A cancelled, expired or interrupted edit may leave a prefix on screen. Inspect it before requesting more typing.

A tap, swipe, drag, long press, pinch, Return or navigation starts a new screen revision. Any remaining actions chosen on the old picture are discarded, including additional keypad taps. A new decision can take longer than the minimum gap. The app does not automatically replay skipped steps.

For up to half a second after a receipt, Mobile Dive compares small grayscale samples below the status bar. One unchanged frame, repeated reads of the same frame, or a change still in motion cannot establish a settled picture. Two matching changed observations at least 80 ms apart allow the newer observation to be used. Otherwise another capture after the timeout is required. A static app may need the owner to intervene. This check cannot prove the requested effect, identify the focused field, or predict a later change. It stores no pictures on disk.

Within plain typing or erasing, a caret or a few edited characters should not stall the keyboard. A large visual change during a chunked edit interrupts it. The app checks the connection, foreground identity, display pose, cancellation, approval state and deadline again before dispatch. The existing per-input checkpoint records native delivery separately from an uncertain result. Sharing consent, one-shot gesture approval, quiet cutoff, local route and rejoin rules still apply.

## Desktop controls and the fork

The [OpenAI desktop guide](https://help.openai.com/en/articles/20001745-using-skydive-on-mac-and-windows) describes separate controls. Availability and prices can change.

| Desktop control | Mobile Dive |
| --- | --- |
| Action speed | The three local choices above apply to both engines. |
| Model speed | The desktop guide lists Default and Pro 500 Fastest. Its paid example charges ten times as many credits for Fastest. Neither supported integration here exposes this Skydive selector. The existing Skydive reasoning effort, Mix provider and reasoning options, and speech playback are separate. Mobile Dive adds no model-speed field or entitlement. |
| Custom instructions | Skydive keeps the existing app instructions and authorized task continuity. There is no desktop instruction sync. Mix already supports Extra instructions under Your AI → Advanced. They go to the chosen provider. |
| Shortcut | Mac uses a configurable shortcut, initially Control + Space. Mobile Dive uses the in-app Start control, Siri or Shortcuts, Control Center and the Action button on supported iPhones. Keyboard layout selection controls text entry. |
| Permissions and stopping | Mac separates screen, interaction and microphone access. Mobile Dive requires its own pairing, local route, microphone and system sharing approval. Use Stop or the system sharing indicator. Desktop keyboard takeover and permission switches do not transfer. |
| Usage | Desktop Skydive shares applicable allowances with ChatGPT Work and Codex. Listening can count, and paid time can consume credits. Mobile Dive has no equivalent quota meter or configurable usage thresholds. Mix reports its own request, timing and provider cost data when available. A slower call can take more billable time. |

## Offline checks

Run `make test` for synthetic dispatch, receipt and clock checks. The session fixture builds the actual delivery method and both engine loops with a mock driver. The wall-clock sample measures local dispatch overhead and scheduling only. The deterministic clock exercises a delayed same-app transition, stale queued taps, unchanged frames, focus, text boundaries, cancellation and replacement. The simulator Settings test uses local doubles and disposable preferences.
