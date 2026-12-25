import AVFAudio
import SwiftUI
import UIKit

/// A single owner-initiated path from local setup to live sharing. Opening a
/// sheet, closing Safari or returning from Settings never starts a session.
struct LiveView: View {
    @ObservedObject var model: FlightLive
    @ObservedObject var setup: FlightModel
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var taskStart: (UUID, String, Bool)?
    @State private var sheet: Panel?
    @State private var page: AuthorizationPage?
    @State private var afterSheet: SettingsStep?
    @State private var showTest = false
    @AppStorage("flight.completedSetup") private var completedSetup = false
    @State private var pendingCheck = false
    @AppStorage(Edition.key) private var edition = Edition.system
    @State private var draft = ""
    @FocusState private var writing: Bool
    @State private var micDenied = AVAudioApplication.shared.recordPermission == .denied

    private enum Panel: String, Identifiable {
        case memory = "Task memory"
        case settings = "Settings"
        case help = "How it works"
        case router = "OpenRouter"
        var id: String { rawValue }
    }

    private var idle: Bool {
        model.phase == .idle && !model.signingIn && !setup.busy && !setup.pairing
    }
    private var shouldCheck: Bool {
        setup.paired && !model.signedIn && !model.readyForLogin
    }
    private var guided: Bool {
        guard !live else { return false }
        if model.supportStep != .idle { return true }
        guard model.phase == .idle || model.checking else { return false }
        return !completedSetup || !setup.paired || !model.signedIn || model.needsPairing || setup.repairSuggested
    }
    private var live: Bool { model.phase == .live }
    // At accessibility sizes the instructions alone can fill a phone screen.
    // Keep Start and Cancel within reach while the instructions scroll.
    private var pinActions: Bool { live || typeSize.isAccessibilitySize }
    private var interrupted: Bool { idle && model.fault != nil }
    private var level: Double {
        model.level.isFinite ? max(0, min(1, Double(model.level))) : 0
    }
    private var answer: String? {
        guard idle, setup.paired, model.signedIn, !interrupted, !micDenied,
            let text = model.lastAnswer, !text.isEmpty
        else { return nil }
        return text
    }
    /// What Skydive said last, while the call is open.
    private var said: String? {
        guard live, model.ask == nil, let text = model.lastAnswer, !text.isEmpty else { return nil }
        return text
    }
    private func send() {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, model.reply(words) else { return }
        draft = ""
        writing = false
    }
    /// Set up, between calls, with nothing to fix.
    private var settled: Bool {
        idle && !interrupted && setup.paired && model.signedIn && !micDenied
    }
    private var elapsed: String {
        String(format: "%d:%02d", model.activeSeconds / 60, model.activeSeconds % 60)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header.padding(.horizontal, 24).padding(.top, 12)
                if guided {
                    FlightGuide(
                        model: model, device: setup,
                        finish: {
                            pendingCheck = false
                            model.dismissError()
                            completedSetup = true
                        }, test: { showTest = true }, router: { sheet = .router })
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            message
                            if !pinActions { action }
                            disclosure
                        }
                        .frame(maxWidth: 544, alignment: .leading).frame(maxWidth: .infinity)
                        .padding(.horizontal, 26).padding(.vertical, 36)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .defaultScrollAnchor(.center, for: .alignment)
                    if pinActions {
                        VStack(spacing: 8) { action }
                            .frame(maxWidth: 544).padding(.horizontal, 24).padding(.bottom, 12)
                    }
                }
            }
            .font(Book.body).foregroundStyle(FlightPalette.ink)
            .background(FlightPalette.paper.ignoresSafeArea())
            .animation(reduced ? nil : .smooth(duration: 0.32), value: model.phase)
            .toolbar(.hidden, for: .navigationBar)
            // The touch probe requires its window's root controller to be free
            // of presented controllers. Push it only after the sheet is gone.
            .navigationDestination(isPresented: $showTest) {
                FlightView(model: setup)
                    .navigationTitle("Test one tap")
                    .navigationBarTitleDisplayMode(.inline)
                    .navigationBarBackButtonHidden(setup.busy || setup.pairing)
                    .toolbar(.visible, for: .navigationBar)
            }
        }
        .preferredColorScheme(edition.scheme)
        .tint(FlightPalette.action)
        .sheet(item: $sheet, onDismiss: finishSheet) { panel in
            Group {
                switch panel {
                case .memory:
                    TaskPage(model: model, close: { sheet = nil }) { id, step, newTask in
                        taskStart = (id, step, newTask)
                        sheet = nil
                    }
                case .settings:
                    SettingsPage(model: model,
                        paired: setup.paired, signedIn: model.signedIn, canSignIn: setup.paired && (model.readyForLogin || model.brain.routed),
                        brain: model.brain, use: model.use,
                        go: { step in
                            afterSheet = step
                            sheet = nil
                        }, signOut: model.signOut, close: { sheet = nil })
                case .help: HelpPage { sheet = nil }
                case .router:
                    RouterPage(connect: {
                        afterSheet = .router
                        sheet = nil
                    }, paste: { key in
                        let trouble = await model.connect(key: key)
                        if trouble == nil { sheet = nil }
                        return trouble
                    }, close: { sheet = nil })
                }
            }
            .preferredColorScheme(edition.scheme)
        }
        .onChange(of: model.phase) { if !live { draft = "" } }
        .onChange(of: model.needsInstruction) { if model.needsInstruction { draft = "" } }
        .onChange(of: setup.paired) { _, paired in
            model.pairingChanged()
            pendingCheck = paired
            completedSetup = false
        }
        .onAppear {
            // Setup often ends in a restart. Pick it up where it stopped.
            if setup.paired && !completedSetup { pendingCheck = true }
        }
        .onChange(of: setup.pairingRevision) { _, _ in
            // A successful replacement keeps paired == true. It must still
            // invalidate the previous session and verify the new trust.
            model.pairingChanged()
            completedSetup = false
            pendingCheck = true
        }
        .onChange(of: model.needsPairing) { _, needed in
            if needed { completedSetup = false }
        }
        .task(id: pendingCheck && scene == .active && idle && sheet == nil && !showTest) {
            guard pendingCheck, setup.paired, scene == .active, idle, sheet == nil, !showTest else { return }
            // Returning from Settings can produce more than one activation.
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard pendingCheck, setup.paired, scene == .active, idle, sheet == nil, !showTest,
                UIApplication.shared.isProtectedDataAvailable
            else { return }
            pendingCheck = false
            model.checkConnection()
        }
        .onChange(of: CallRequest.shared.asked != nil && scene == .active, initial: true) { _, waiting in
            if waiting, let action = CallRequest.shared.take() { Task { await pressed(action) } }
        }
        .onChange(of: model.supportStep) { _, step in
            if step == .offer { completedSetup = false }
        }
        .onChange(of: scene) { _, phase in
            if phase == .active { micDenied = AVAudioApplication.shared.recordPermission == .denied }
        }
        .onChange(of: model.account.browserURL) { _, url in
            page = url.map { AuthorizationPage(url: $0) }
        }
        .sheet(
            item: $page,
            onDismiss: {
                if model.account.browserURL != nil { model.cancelSignIn() }
            }
        ) { login in
            LoginSheet(url: login.url).ignoresSafeArea()
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 24) {
                    wordmark.fixedSize()
                    Spacer(minLength: 0)
                    navigation.fixedSize()
                }
                VStack(spacing: 0) {
                    wordmark
                    navigation
                }
            }
            Hairline()
        }
        .frame(maxWidth: 680)
    }
    private var wordmark: some View {
        Text("Mobile Dive")
            .font(FlightDevice.isPad ? Book.wordmark : .custom("AbrilFatface-Regular", size: 36, relativeTo: .title))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge).lineLimit(1).minimumScaleFactor(0.65)
            .foregroundStyle(FlightPalette.action).accessibilityAddTraits(.isHeader)
    }
    @ViewBuilder private var navigation: some View {
        if idle {
            HStack(spacing: 18) {
                if setup.paired && model.signedIn && !guided { tool(.memory, "Task memory") }
                tool(.settings, "Settings")
                if guided && setup.paired && model.signedIn && model.supportStep != .offer
                   && !model.needsPairing && !setup.repairSuggested {
                    Button("Close setup") {
                        pendingCheck = false
                        model.dismissError()
                        completedSetup = true
                    }.accessibilityIdentifier("flight.skip")
                } else { tool(.help, "Help") }
            }
            .buttonStyle(FlightTextButton())
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else if live {
            Text(elapsed).font(Book.control.monospacedDigit()).foregroundStyle(FlightPalette.detail)
                .accessibilityLabel("Elapsed time \(elapsed)")
        }
    }
    private func tool(_ panel: Panel, _ name: String) -> some View {
        Button(name) { sheet = panel }
            .accessibilityLabel(panel.rawValue)
            .accessibilityIdentifier(panel == .settings ? "flight.settings" : panel == .memory ? "flight.memory" : "flight.help")
    }
    /// Put away the last answer, error or check and return to "Ready when you are".
    private func reset() {
        guard idle else { return }
        withAnimation(reduced ? nil : .smooth(duration: 0.32)) { model.clear() }
    }

    private var headline: String {
        if setup.pairing || setup.busy { return setup.title }
        if model.signingIn { return "Finish signing in" }
        switch model.phase {
        case .idle:
            if interrupted, let fault = model.fault { return FlightDevice.wording(fault.title) }
            if !setup.paired { return setup.title.isEmpty ? "Your \(FlightDevice.name), by voice" : setup.title }
            if model.checked { return "Controls verified" }
            if shouldCheck { return "Check \(FlightDevice.name) controls" }
            if !model.signedIn { return "Connect your account" }
            if micDenied { return "Microphone is off" }
            return "Ready when you are"
        case .waking, .connecting: return model.checking ? "Checking controls" : "Warming up"
        case .sharing: return "Share your screen"
        case .live: return model.ask == nil ? "I’m listening" : "Allow this step?"
        case .testing: return "Checking controls"
        case .stopping: return model.status.isEmpty ? "Ending session" : "Warming up"
        }
    }
    private var detail: String {
        if setup.pairing || setup.busy { return setup.info }
        if model.signingIn { return "Return here after approving in Safari." }
        if interrupted { return FlightDevice.wording(model.fault?.message ?? "") }
        if !model.status.isEmpty && model.phase != .idle { return model.status }
        switch model.phase {
        case .idle:
            if !setup.paired {
                return setup.info.isEmpty
                    ? "Join trusted Wi-Fi. Pair this \(FlightDevice.name) to let Skydive tap, swipe and type." : setup.info
            }
            if shouldCheck { return "Check that iOS can open apps and handle taps before you sign in." }
            if !model.signedIn { return "This \(FlightDevice.name) is ready. Connect your account to use Skydive." }
            if micDenied { return "Allow microphone access for Mobile Dive in Settings." }
            if model.checked { return "Your \(FlightDevice.name) is ready. The local VPN is off." }
            return "Share your screen and microphone. When the Home Screen appears, say what you need."
        case .sharing: return "Turn on Microphone, choose Share Entire Screen, then close the panel."
        case .live: return "Speak while you use any app. Return here to type a reply, pause or stop."
        case .waking, .connecting: return "Keep Mobile Dive open."
        case .testing: return "Keep this screen visible."
        case .stopping: return "Closing the microphone and screen share."
        }
    }
    @ViewBuilder private var message: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let answer {
                Text(verbatim: answer).font(Book.lead).lineSpacing(4)
                    .textSelection(.enabled).privacySensitive()
                    .accessibilityAction(named: "Clear answer", reset)
                    .accessibilityIdentifier("flight.answer")
                Button("Clear answer", action: reset).buttonStyle(FlightTextButton())
            } else {
                Text(headline).font(Book.title).accessibilityAddTraits(.isHeader)
                if let ask = model.ask, live {
                    consent(ask)
                } else if let said {
                    Text(verbatim: said).font(Book.quote).lineSpacing(3).privacySensitive()
                        .accessibilityIdentifier("flight.said")
                } else {
                    Text(detail).font(Book.lead).foregroundStyle(FlightPalette.detail).lineSpacing(3)
                }
                if settled && !model.checked {
                    Hairline().padding(.top, 14)
                    SpeakSwitch()
                    if model.recordingArmed {
                        Hairline()
                        HStack {
                            Text("Recording on · Screen, actions\(model.recordingAudio ? " & mic" : "")")
                                .font(Book.note).foregroundStyle(FlightPalette.action)
                                .accessibilityIdentifier("flight.recording.armed")
                            Spacer(minLength: 8)
                            Button("Turn off") { model.disarmRecording() }
                                .buttonStyle(FlightTextButton())
                                .accessibilityIdentifier("flight.recording.disarm")
                        }
                    }
                    if !model.lastRecordingNotice.isEmpty {
                        Hairline()
                        Text(model.lastRecordingNotice).font(Book.note).foregroundStyle(FlightPalette.detail)
                            .accessibilityIdentifier("flight.recording.notice")
                    }
                    Hairline()
                }
                if interrupted, let fault = model.fault {
                    FaultSteps(fault: fault)
                    HStack(spacing: 28) {
                        FaultDetailsButton(fault: fault, report: model.report)
                        Button("Dismiss", action: model.dismissError)
                            .buttonStyle(FlightTextButton()).accessibilityIdentifier("flight.dismiss")
                    }
                } else if live {
                    if model.recordingActive {
                        HStack(spacing: 16) {
                            Text("Recording Skydive session").font(Book.label).foregroundStyle(FlightPalette.action)
                                .accessibilityIdentifier("flight.recording.active")
                            Button("Save now") { model.stopRecordingNow(discard: false) }
                                .buttonStyle(FlightTextButton())
                            Button("Discard", role: .destructive) { model.stopRecordingNow(discard: true) }
                                .buttonStyle(FlightTextButton())
                        }
                    }
                    ProgressView(value: level).progressViewStyle(.linear)
                        .accessibilityLabel("Microphone level").padding(.top, 14)
                } else if model.checked {
                    Button("Done", action: reset).buttonStyle(FlightTextButton())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func consent(_ ask: OwnerAsk) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            Text(verbatim: ask.text).font(Book.lead).lineSpacing(3).privacySensitive()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("flight.ask")
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
            layout {
                Button("Don’t Allow") { model.allow(false) }.buttonStyle(FlightButton(.quiet))
                    .accessibilityIdentifier("flight.deny")
                Button("Allow") { model.allow(true) }.buttonStyle(FlightButton())
                    .accessibilityIdentifier("flight.allow")
            }
        }
    }
    private var answering: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("Reply to \(model.brain.name)", text: $draft, prompt: Text("Reply to \(model.brain.name)").foregroundColor(FlightPalette.detail), axis: .vertical).lineLimit(1...4)
                    .font(Book.body).focused($writing).submitLabel(.send)
                    .onChange(of: draft) { _, text in if text.hasSuffix("\n") { send() } }
                    .padding(.vertical, 10).accessibilityIdentifier("flight.reply")
                Button("Send", action: send).buttonStyle(FlightTextButton())
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("flight.send")
            }
            Hairline()
        }
    }

    @ViewBuilder private var action: some View {
        if live && model.ask == nil {
            if said != nil && !model.status.isEmpty { Text(model.status).font(Book.note) }
            answering
            Button("Pause and save progress", action: model.pauseTask).buttonStyle(FlightTextButton()).accessibilityIdentifier("flight.pause")
        }
        if !idle {
            primary(
                live ? "Stop \(model.brain.name)" : "Cancel", id: "stop", secondary: true
            ) {
                if setup.pairing || setup.busy {
                    setup.stop()
                } else if model.signingIn {
                    model.cancelSignIn()
                } else {
                    model.stop()
                }
            }.disabled(model.phase == .stopping || model.supportStep == .installing)
        } else if interrupted, let fault = model.fault, fault.fix == .appSettings {
            primary("Open Settings", id: "settings.open", perform: AppSettings.open)
        } else if interrupted, let fault = model.fault, fault.fix == .pair {
            primary("Pair again", id: "repair", perform: setup.pair)
        } else if !setup.paired {
            primary("Pair this \(FlightDevice.name)", id: "pair", perform: setup.pair)
        } else if shouldCheck {
            primary("Check connection", id: "verify", perform: model.checkConnection)
        } else if !model.signedIn {
            primary("Connect \(model.brain.account)", id: "connect") { model.signIn() }
        } else if micDenied {
            primary("Open Settings", id: "microphone", perform: AppSettings.open)
        } else {
            Button(action: model.start) {
                Text(interrupted ? "Try again" : model.brain.routed ? "Start talking" : "Start Skydive")
            }
            .buttonStyle(FlightButton(large: true)).accessibilityIdentifier("flight.start")
        }
    }
    private func primary(
        _ name: String, id: String, secondary: Bool = false,
        perform: @escaping () -> Void
    ) -> some View {
        Button(name, action: perform)
        .buttonStyle(FlightButton(secondary && !live ? .quiet : .primary))
        .accessibilityIdentifier("flight." + id)
    }
    private var disclosure: some View {
        Group {
            if idle && !setup.paired {
                Text("Setup uses a local VPN, which may disconnect yours.")
            } else if idle && shouldCheck {
                Text("This check uses a local VPN, which may disconnect yours.")
            } else if idle && !model.signedIn {
                Text("Independent app. Sign-in may say Codex.")
            } else if idle && !micDenied {
                Text(model.brain.routed ? "\(RouterSetup.saved.hands.maker) gets your screen and ElevenLabs your voice during a call."
                    : "OpenAI sees your screen and hears you during a call.")
            }
        }.font(Book.note).foregroundStyle(FlightPalette.detail).lineSpacing(2)
    }

    /// Control Center, the Action button or Siri. Unfinished setup just stays on screen.
    private func pressed(_ action: CallRequest.Action) async {
        guard action == .start, !live, model.phase == .idle else { return }
        afterSheet = nil
        sheet = nil
        // A page may be closing, or the last call.
        for _ in 0..<50 where !(model.phase == .idle && UIApplication.shared.applicationState == .active) {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        guard !guided, idle, page == nil, !showTest else { return }
        model.start()
    }

    private func finishSheet() {
        let start = taskStart
        taskStart = nil
        let action = afterSheet
        afterSheet = nil
        guard scene == .active, UIApplication.shared.isProtectedDataAvailable,
            idle, !showTest, page == nil
        else { return }
        if let start, !guided, model.signedIn, setup.paired {
            model.resumeTask(start.0, step: start.1, newTask: start.2)
            return
        }
        switch action {
        case .signIn: if model.brain.routed { sheet = .router } else { model.signIn() }
        case .router: model.signIn(.mix)
        case .pair: setup.pair()
        case .guide:
            model.pairingChanged()
            completedSetup = false
        case .check: model.checkConnection()
        case .test: showTest = true
        case .forget: setup.forget()
        case nil: break
        }
    }
}
