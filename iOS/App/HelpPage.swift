import SwiftUI

struct Suggestion: Identifiable {
    let words: String
    var id: String { words }
    static let all = [
        Suggestion(words: "Play a cooking video on YouTube"),
        Suggestion(words: "Text Sam that I’m ten minutes late"),
        Suggestion(words: "Find a coffee shop open near me"),
        Suggestion(words: "Multiply 47 by 29 in Calculator"),
    ]
}

struct HelpPage: View {
    let close: () -> Void
    var body: some View {
        FlightPage(title: "How it works", close: close) {
            FlightSection(title: "A call in three steps") {
                HelpStep(number: 1, title: "Start", words: "Tap Start Skydive, turn on the microphone and share your entire screen.")
                HelpStep(number: 2, title: "Talk", words: "Start here for a new call at Home. From another app, use Control Center to stay there. Say what you want Skydive to do. When resuming a saved task, switch directly to the app you want.")
                HelpStep(number: 3, title: "Answer or stop", words: "If Skydive asks you something, speak, reply to its notification or come back here. To end the call, tap the sharing indicator at the top of the screen or Stop Skydive. It also ends after 2 minutes without a request.")
            }
            FlightSection(title: "Try saying") {
                ForEach(Suggestion.all) { idea in
                    FlightRow(title: "“\(idea.words)”")
                }
            }
            FlightSection(title: "Good to know") {
                if FlightDevice.isPad {
                    HelpTopic(title: "Full screen on iPad",
                        words: "Use one full-screen app in portrait or landscape. Split View, Stage Manager, windowed apps and external displays aren’t supported. Sharing includes the entire display.")
                } else {
                    HelpTopic(title: "Action button", words: "\(ActionButton.steps)")
                }
                HelpTopic(title: "Control Center", words: "\(ControlButton.steps)")
                HelpTopic(title: "What OpenAI receives",
                    words: "Your entire screen and your voice during a call, including app switches and notifications. Skydive can also control this \(FlightDevice.name) until the call ends. Keep sensitive information offscreen.")
                HelpTopic(title: "Pairing",
                    words: "On trusted Wi-Fi, tap Pair this \(FlightDevice.name) and allow Local Network. In Settings → Privacy & Security → Developer Mode, select Mobile Dive. If Developer Mode isn’t listed, wait 10 seconds while Mobile Dive is pairing and reopen Settings. If you need to turn it on, restart, confirm after unlocking and pair again.")
                HelpTopic(title: "The one-time download",
                    words: "If iOS needs Apple’s control files, Mobile Dive downloads 20.5 MB and installs them. Keep the app open until it finishes. Speak replies also gets its voice once, 28 MB.")
                HelpTopic(title: "Signing in",
                    words: "Tap Connect ChatGPT once the controls are verified. Safari may show Codex, because this independent app uses an experimental sign-in. No Skydive in your plan? Tap Use OpenRouter instead.")
                HelpTopic(title: "Your own VPN",
                    words: "iOS runs one VPN at a time, so Mobile Dive Local replaces yours during a call. Reconnect yours afterward if needed. If your VPN app can return 10.7.0.1 to this \(FlightDevice.name), Mobile Dive uses it instead and leaves it connected. Clash, sing-box and Surge support this. Fix a problem has the setting.")
                HelpTopic(title: "Cellular data",
                    words: "iOS opens controls on Wi-Fi or in Airplane Mode, not on cellular alone. When asked, turn on Airplane Mode for a moment, then turn it off again. The call keeps working on cellular.")
            }
            FlightSection(footer: "Every problem shows a code such as MD-31. Tap Details for steps and a report you can share.") {
                Link(destination: FlightFault.guide) {
                    FlightRow(title: "Fix a problem", note: "Open the troubleshooting guide") {
                        RowAction(leaves: true)
                    }
                }
                .buttonStyle(RowButton())
            }
        }
    }
}

private struct HelpStep: View {
    let number: Int
    let title: LocalizedStringKey
    let words: LocalizedStringKey
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number).").font(Book.heading).foregroundStyle(FlightPalette.action)
                .frame(minWidth: 24, alignment: .leading).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Book.lead)
                Text(words).font(Book.note).foregroundStyle(FlightPalette.detail).lineSpacing(2)
            }
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }
}

private struct HelpTopic: View {
    let title: LocalizedStringKey
    let words: LocalizedStringKey
    var body: some View {
        DisclosureGroup { Text(words) } label: { FlightRow(title: title) }
            .disclosureGroupStyle(FlightDisclosure())
    }
}
