import AVFAudio
import SwiftUI
import UserNotifications

/// What to do once the page has closed. Setup needs the screen to itself.
enum SettingsStep { case signIn, router, pair, test, check, guide, forget }

enum ActionButton {
    static let steps = "In iPhone Settings, open Action Button, swipe to Controls and choose Mobile Dive. Press it from any app to start a call and again to end it. You can also say “Hey Siri, start Mobile Dive.”"
}

enum ControlButton {
    static let steps = "Open Control Center, tap +, then Add a Control and choose Mobile Dive. In a full-screen app, press the control to start a new call. Choose Share Entire Screen with the microphone on. Press the control again to stop."
}

/// How answers sound. Kept on this phone.
enum SpeechChoice {
    static let speaks = "flight.speaks", better = "flight.betterVoice", listens = "flight.listensWhileSpeaking"
    static var aloud: Bool { UserDefaults.standard.bool(forKey: speaks) }
    /// The microphone stays open while Mobile Dive speaks.
    static var open: Bool { UserDefaults.standard.object(forKey: listens) as? Bool ?? true }
}

struct SettingsPage: View {
    let model: FlightLive
    let paired: Bool
    let signedIn: Bool
    let canSignIn: Bool
    let brain: Brain
    let use: (Brain) -> Void
    let go: (SettingsStep) -> Void
    let signOut: () -> Void
    let close: () -> Void
    @Environment(\.scenePhase) private var scene
    @State private var microphone = AVAudioApplication.shared.recordPermission
    @State private var alerts: UNAuthorizationStatus?
    @AppStorage(Edition.key) private var edition = Edition.system
    @AppStorage(ActionSpeed.key) private var speed = ActionSpeed.balanced
    @State private var evaluating = false
    @State private var choosing = false
    @State private var mix = RouterSetup.saved
    @AppStorage(ControlVPN.key) private var switchVPN = ControlVPN.defaultValue
    /// iOS hasn't asked yet, or hasn't said.
    private var unknown: Bool { alerts == nil || alerts == .notDetermined }

    private var editions: some View {
        ForEach(Edition.allCases, id: \.self) { option in
            Button { edition = option } label: {
                Text(option.rawValue).underline(edition == option)
                    .font(edition == option ? Book.control : Book.label)
                    .foregroundStyle(edition == option ? FlightPalette.action : FlightPalette.detail)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(edition == option ? .isSelected : [])
            .accessibilityIdentifier("appearance." + option.rawValue)
        }
    }
    private var speeds: some View {
        ForEach(ActionSpeed.allCases, id: \.self) { option in
            Button { speed = option } label: {
                Text(option.rawValue).underline(speed == option)
                    .font(speed == option ? Book.control : Book.label)
                    .foregroundStyle(speed == option ? FlightPalette.action : FlightPalette.detail)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(speed == option ? .isSelected : [])
            .accessibilityHint("Sets the pace of taps and typing on this device.")
            .accessibilityIdentifier("speed." + option.rawValue)
        }
    }
    var body: some View {
        FlightPage(title: "Settings", close: close) {
            FlightSection {
                Status(title: "This \(FlightDevice.name)", state: paired ? "Paired" : "Pair", good: paired,
                    id: "settings.pair") { go(.pair) }
                Button { choosing = true } label: {
                    FlightRow(title: "Your AI", note: "\(brain.routed ? "Your own mix with \(mix.hands.name)" : "Skydive by OpenAI")") { RowAction() }
                }
                .buttonStyle(RowButton()).accessibilityIdentifier("settings.brain")
                Status(title: LocalizedStringKey(brain.account), state: signedIn ? "Connected" : "Connect", good: signedIn,
                    id: "account") { go(canSignIn ? .signIn : paired ? .guide : .pair) }
                Status(title: "Microphone", note: microphone == .undetermined ? "iOS asks when you start your first call" : nil, state: microphone == .granted ? "On" : microphone == .denied ? "Turn on" : nil,
                    good: microphone == .granted ? true : microphone == .denied ? false : nil, id: "settings.mic",
                    action: AppSettings.open)
                Status(title: "Notifications", note: "So \(brain.name) can ask you things while you use other apps",
                    state: alerts == .authorized ? "On" : unknown ? nil : "Turn on",
                    good: alerts == .authorized ? true : unknown ? nil : false, id: "notifications",
                    action: AppSettings.notifications)
            }
            FlightSection(title: "Appearance") {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 24) { editions }.fixedSize()
                    VStack(alignment: .leading) { editions }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            FlightSection(title: "Action speed", footer: "Sets the pace of taps and typing on this device. Model speed stays the same.") {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) { speeds }.fixedSize()
                    VStack(alignment: .leading, spacing: 0) { speeds }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            SettingsVoice()
            FlightSection { KeyboardChoice() }
            if !FlightDevice.isPad {
                FlightSection {
                    DisclosureGroup { Text(ActionButton.steps) } label: {
                        FlightRow(title: "Action button", note: "Start a call with one press")
                    }
                    .disclosureGroupStyle(FlightDisclosure()).accessibilityIdentifier("flight.action")
                }
            }
            FlightSection {
                DisclosureGroup { Text(ControlButton.steps) } label: {
                    FlightRow(title: "Control Center", note: "Start a call without leaving your app")
                }
                .disclosureGroupStyle(FlightDisclosure()).accessibilityIdentifier("flight.control")
                Switch(title: "Replace another VPN", note: "If it can’t carry a Control Center call, allow switching after you share.", on: $switchVPN)
            }
            if paired {
                FlightSection(title: "Connection and setup",
                    footer: "Checks use a local VPN that may disconnect another VPN. No screen sharing or call.") {
                    Step(title: "Check connection", note: "See if this \(FlightDevice.name) can be controlled", id: "check") { go(.check) }
                    Step(title: "Test one tap", note: "Watch Mobile Dive tap a target", id: "test") { go(.test) }
                    Step(title: "Pair again", note: "If iOS stopped accepting this pairing", id: "settings.repair") { go(.pair) }
                    Step(title: "Setup guide", note: "Go through setup from the start", id: "guide") { go(.guide) }
                    Outside(title: "Fix a problem", note: "Look up a code such as MD-31",
                        link: FlightFault.guide)
                }
            } else {
                FlightSection(title: "Connection and setup") {
                    Step(title: "Setup guide", note: "Go through setup from the start", id: "guide") { go(.guide) }
                    Outside(title: "Fix a problem", note: "Look up a code such as MD-31",
                        link: FlightFault.guide)
                }
            }
            FlightSection {
                Button { evaluating = true } label: {
                    FlightRow(title: "Evaluation", note: "Skydive sessions, live board and grid") { RowAction() }
                }.buttonStyle(RowButton()).accessibilityIdentifier("flight.eval")
            }
            SettingsPrivacy(paired: paired, signedIn: signedIn, brain: brain, forget: { go(.forget) }, signOut: signOut)
            FlightSection(title: "About") {
                Outside(title: "Source on GitHub", note: "navanchauhan/mobile-dive",
                        link: URL(string: "https://github.com/navanchauhan/mobile-dive")!)
                Text("Based on Mobile Dive by PallavAg. Apache License 2.0.")
                    .font(Book.note).foregroundStyle(FlightPalette.detail).padding(.vertical, 12)
            }
            Text("Mobile Dive \(Bundle.main.version)").font(Book.note).foregroundStyle(FlightPalette.detail)
                .frame(maxWidth: .infinity).textSelection(.enabled)
        }
        .sheet(isPresented: $evaluating) { EvalPage(model: model) }
        .sheet(isPresented: $choosing, onDismiss: { mix = .saved }) {
            YourAIPage(brain: brain, use: use) { choosing = false }
        }
        .task(id: scene) {
            guard scene == .active else { return }
            microphone = AVAudioApplication.shared.recordPermission
            alerts = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        }
    }
}

/// Something that is either in order or one tap from it.
private struct Status: View {
    let title: LocalizedStringKey
    var note: LocalizedStringKey?
    let state: LocalizedStringKey?
    /// Nil while there is nothing to say yet.
    let good: Bool?
    let id: String
    let action: () -> Void

    private var row: some View {
        FlightRow(title: title, note: good == true ? nil : note) {
            if let state {
                HStack(spacing: 6) {
                    Text(state)
                }
                .font(Book.label).foregroundStyle(good == true ? FlightPalette.action : FlightPalette.action)
            }
        }
    }
    var body: some View {
        if good == false {
            Button(action: action) { row }.buttonStyle(RowButton()).accessibilityIdentifier("flight." + id)
        } else {
            row.accessibilityElement(children: .combine)
        }
    }
}

private struct KeyboardChoice: View {
    @AppStorage(TypingLayout.preference) private var selected = TypingLayout.defaultID
    @State private var choosing = false
    @State private var query = ""

    var body: some View {
        Button { choosing = true } label: {
            FlightRow(title: "Keyboard", note: LocalizedStringKey(TypingLayout.selected(selected).name)) { RowAction() }
        }
        .buttonStyle(RowButton()).accessibilityIdentifier("flight.keyboard")
        .sheet(isPresented: $choosing, onDismiss: { query = "" }) {
            NavigationStack {
                List {
                    Section {
                        choice(.screen)
                    } footer: {
                        Text("Taps the keys you see. Slower, but works in any language.")
                            .font(Book.note).foregroundStyle(FlightPalette.detail)
                    }
                    .listRowBackground(Color.clear)
                    Section {
                        ForEach(TypingLayout.layouts.filter {
                            query.isEmpty || $0.name.localizedStandardContains(query) || $0.id.hasPrefix(query.lowercased())
                        }) { choice($0) }
                    } header: {
                        Text("Match your \(FlightDevice.name)’s keyboard").font(Book.heading)
                            .foregroundStyle(FlightPalette.action).textCase(nil)
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .background(FlightPalette.paper.ignoresSafeArea())
                .navigationTitle("Keyboard").navigationBarTitleDisplayMode(.inline)
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a layout")
                .toolbarBackground(FlightPalette.paper, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text("Keyboard").font(Book.heading).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { choosing = false }
                            .buttonStyle(FlightTextButton()).fixedSize().dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    }.sharedBackgroundVisibility(.hidden)
                }
            }
            .foregroundStyle(FlightPalette.ink).tint(FlightPalette.action)
            .presentationBackground(FlightPalette.paper)
        }
    }

    private func choice(_ layout: TypingLayout) -> some View {
        Button {
            selected = layout.id
            choosing = false
        } label: {
            Text(verbatim: layout.name).font(Book.body)
                .foregroundStyle(layout.id == selected ? FlightPalette.action : FlightPalette.ink)
                .underline(layout.id == selected)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityAddTraits(layout.id == selected ? .isSelected : [])
    }
}

private struct SettingsVoice: View {
    @AppStorage(SpeechChoice.speaks) private var speaks = false
    @AppStorage(SpeechChoice.listens) private var listens = true
    var body: some View {
        FlightSection(title: "Voice") {
            SpeakSwitch()
            if speaks {
                Switch(title: "Listen while speaking", note: "Talk over the answers any time", on: $listens)
            }
        }
    }
}

/// Turning it on gets the voice ready. Nobody has to decide about that.
struct SpeakSwitch: View {
    @AppStorage(SpeechChoice.speaks) private var speaks = false
    private let voice = BetterVoice.shared
    var body: some View {
        Switch(title: "Speak replies", note: speaks ? LocalizedStringKey(voice.note) : "Read answers aloud", on: $speaks)
            .monospacedDigit()
            .accessibilityIdentifier("flight.speak")
            .task(id: speaks) { if speaks { voice.get() } }
    }
}

struct Switch: View {
    let title: LocalizedStringKey
    let note: LocalizedStringKey
    @Binding var on: Bool
    var body: some View {
        FlightRow(title: title, note: note) {
            Toggle(title, isOn: $on).labelsHidden().tint(FlightPalette.action)
        }
    }
}

private struct Step: View {
    let title: LocalizedStringKey
    let note: LocalizedStringKey
    let id: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            FlightRow(title: title, note: note) { RowAction() }
        }
        .buttonStyle(RowButton()).accessibilityIdentifier("flight." + id)
    }
}

private struct Outside: View {
    let title: LocalizedStringKey
    var note: LocalizedStringKey?
    let link: URL
    var body: some View {
        Link(destination: link) {
            FlightRow(title: title, note: note) { RowAction(leaves: true) }
        }
        .buttonStyle(RowButton())
    }
}

private struct SettingsPrivacy: View {
    let paired: Bool
    let signedIn: Bool
    let brain: Brain
    let forget: () -> Void
    let signOut: () -> Void
    @State private var leaving = false
    @State private var removing = false
    var body: some View {
        FlightSection(title: "Account and privacy",
            footer: brain.routed
                ? "What your calls send and cost is under Your AI. Mobile Dive is an independent app."
                : "Calls use your ChatGPT allowance. Mobile Dive is an independent app. Its experimental sign-in may appear as Codex.") {
            Outside(title: "Privacy", note: "What is shared, and with whom",
                link: URL(string: "https://github.com/navanchauhan/mobile-dive/blob/ipad-support/Docs/Privacy.md")!)
            if signedIn {
                Button { leaving = true } label: {
                    FlightRow(title: "Sign out of \(brain.account)")
                }
                .buttonStyle(RowButton()).accessibilityIdentifier("flight.logout")
                .confirmationDialog("Sign out of Mobile Dive?", isPresented: $leaving, titleVisibility: .visible) {
                    Button("Sign out", role: .destructive, action: signOut)
                }
            }
            if paired {
                Button { removing = true } label: {
                    FlightRow(title: "Remove pairing")
                }
                .buttonStyle(RowButton()).accessibilityIdentifier("flight.forget")
                .confirmationDialog("Remove the pairing and local VPN?", isPresented: $removing, titleVisibility: .visible) {
                    Button("Remove pairing", role: .destructive, action: forget)
                } message: {
                    Text("Skydive can’t control this \(FlightDevice.name) until you pair again.")
                }
            }
        }
    }
}

private extension Bundle {
    var version: String {
        let read = { (key: String) in self.object(forInfoDictionaryKey: key) as? String ?? "" }
        return "\(read("CFBundleShortVersionString")) (\(read("CFBundleVersion")))"
    }
}
