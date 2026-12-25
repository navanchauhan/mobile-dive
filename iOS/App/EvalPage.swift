import SwiftUI

struct EvalPage: View {
    @ObservedObject var model: FlightLive
    @State private var grant: UUID?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var session = EvalSession()
    @State private var showExercises = false
    @State private var token = ""
    @State private var exporting = false
    @State private var starting = false
    @State private var armingSkydive = false
    @State private var sending: UUID?
    @State private var deleting: UUID?

    private var eligibility: EvalEligibility {
        EvalEligibility(active:phase == .active && UIApplication.shared.applicationState == .active,
                        unlocked:UIApplication.shared.isProtectedDataAvailable,
                        idle:model.phase == .idle,requestPending:CallRequest.shared.asked != nil)
    }

    private var eligible: Bool { eligibility.allowed }

    private func toggleExercises(_ on: Bool) {
        token = ""
        grant = nil
        starting = false
        showExercises = on && eligible
        if !showExercises {
            if session.live != nil || session.draft != nil { session.stop() }
        } else if !session.enabled {
            session.enable(eligible)
        }
    }

    private func closeSession() {
        token = ""
        grant = nil
        exporting = false
        starting = false
        armingSkydive = false
        sending = nil
        deleting = nil
        showExercises = false
        session.enable(false)
    }

    var body: some View {
        FlightPage(title:session.live == nil ? "Evaluation" : "Recording board",id:"eval.done",close:{ closeSession(); dismiss() }) {
            if !eligible {
                Text("Finish any active call and unlock this device to manage recordings.")
            } else if exporting, let trace = session.reviewed {
                EvalExportPage(session:session,trace:trace,eligible:{ eligible },close:{ exporting = false })
            } else if let run = session.live {
                board(run)
            } else if let draft = session.draft {
                Text("Recording the grid only").font(Book.heading).accessibilityAddTraits(.isHeader)
                raster(draft.current)
                Button("Move right and save") { session.finish() }.accessibilityIdentifier("eval.finish")
                Button("Stop and discard") { session.stop() }.accessibilityIdentifier("eval.stop")
            } else if let trace = session.reviewed {
                if trace.schema == 3 {
                    EvalSkydiveReview(trace:trace)
                } else if trace.schema == 2 {
                    EvalBoardReview(trace:trace)
                } else { review(trace) }
                transferControls
            } else {
                library
            }
            if !session.notice.isEmpty { Text(session.notice).font(Book.note).accessibilityIdentifier("eval.notice") }
            if !model.lastRecordingNotice.isEmpty && session.reviewed == nil && session.live == nil && session.draft == nil {
                Text(model.lastRecordingNotice).font(Book.note).accessibilityIdentifier("eval.recording.notice")
            }
            #if !DIVE_PUBLIC
            if eligible && !exporting && !session.busy && session.draft == nil && session.live == nil {
                credentials
            }
            #endif
        }
        .buttonStyle(FlightTextButton())
        .onAppear { session.enable(eligible) }
        .onDisappear { closeSession() }
        .onChange(of:phase) { _,next in if next != .active { closeSession() } else { session.enable(eligible) } }
        .onReceive(model.$phase) { if $0 != .idle { closeSession() } }
        .onChange(of:CallRequest.shared.asked) { _,request in if request != nil { closeSession() } }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.willResignActiveNotification)) { _ in closeSession() }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in closeSession() }
        .alert("Record this board?",isPresented:Binding(get:{ grant != nil },set:{ if !$0 { grant = nil } }),
               presenting:grant) { id in
            Button("Record board") { session.startLive(id,consented:eligible) }
            Button("Cancel",role:.cancel) { session.startLive(id,consented:false) }
        } message: { _ in
            Text("Record this board’s frames, your choices, local rule suggestions and timing for evaluation only. Save on this device or discard. Leaving, locking or starting a call discards the draft.")
        }
        .alert("Enable automatic Skydive recording?",isPresented:$armingSkydive) {
            Button("Arm recording") {
                model.armRecording(consented:true,includeAudio:model.recordingAudio,autoUpload:model.recordingAutoUpload)
            }
            Button("Cancel",role:.cancel) {}
        } message: {
            Text("Automatically records screen pictures (including notifications), typed text, Skydive’s actions and replies, and microphone audio if it’s on, for Gemma fine-tuning. Stays on for future Skydive calls until you turn it off, and auto-uploads JSON if a receiver token is saved. Don’t open passwords, banking or private messages while recording.")
        }
        .alert("Record one grid exercise?",isPresented:$starting) {
            Button("Start recording") { session.start(consented:true) }
            Button("Cancel",role:.cancel) {}
        } message: {
            Text("Save two synthetic frames, the scripted move and its result for evaluation only. Nothing leaves this device unless you review and share it.")
        }
        #if !DIVE_PUBLIC
        .alert(session.reviewed?.schema == 3 ? "Upload this session?" : "Upload this encrypted run?",
               isPresented:Binding(get:{ sending != nil },set:{ if !$0 { sending = nil } }),
               presenting:sending) { id in
            Button("Upload now") { Task { if session.reviewed?.run == id && eligible { await session.send(confirmed:true) } } }
            Button("Cancel",role:.cancel) {}
        } message: { _ in
            Text(session.reviewed?.schema == 3
                 ? "Uploads this session’s frames, actions, replies and audio (if recorded) as JSON over HTTPS to \(EvalUpload.host)."
                 : "The receiver at \(EvalUpload.host) keeps the encrypted copy until its owner deletes it. Only the device key can open it.")
        }
        #endif
        .alert("Delete local copy?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),
               presenting:deleting) { id in
            Button("Delete",role:.destructive) { session.delete(id,confirmed:true) }
            Button("Cancel",role:.cancel) {}
        } message: { _ in Text("This cannot be undone. Copies you exported or uploaded stay where they are.") }
    }

    private func board(_ run: EvalLive) -> some View {
        EvalBoardPage(run:run,input:{ input in
            session.enforce(eligibility)
            session.perform(input,run:run.id,revision:run.frame.revision)
        },save:{
            session.enforce(eligibility)
            session.finishLive(run:run.id,revision:run.frame.revision)
        },discard:{
            if session.live?.id == run.id { session.stop() }
        })
        .task(id:run.id) {
            do { try await Task.sleep(nanoseconds:EvalLive.lifetime) } catch { return }
            session.expire(run.id)
        }
    }

    @ViewBuilder private var library: some View {
        FlightSection(title:"Live Skydive sessions",
                      footer:"Off by default. Once enabled, stays on across Skydive calls until you turn it off. Saves locally and auto-uploads JSON to your server when a receiver token is saved.") {
            if model.brain.routed {
                Text("Switch Your AI to Skydive by OpenAI to record Skydive sessions.").font(Book.note)
            } else if model.recordingArmed {
                Text("Recording is on for Skydive calls.")
                    .font(Book.label).accessibilityIdentifier("eval.skydive.armed")
                Toggle("Include microphone audio", isOn: Binding(
                    get: { model.recordingAudio },
                    set: { model.armRecording(consented: true, includeAudio: $0, autoUpload: model.recordingAutoUpload) }
                )).frame(minHeight: 44).accessibilityIdentifier("eval.skydive.audio")
                #if !DIVE_PUBLIC
                Toggle("Auto-upload after call", isOn: Binding(
                    get: { model.recordingAutoUpload },
                    set: { model.armRecording(consented: true, includeAudio: model.recordingAudio, autoUpload: $0) }
                )).frame(minHeight: 44).accessibilityIdentifier("eval.skydive.autoupload")
                if model.recordingAutoUpload && !session.hasToken {
                    Text("Save your RECEIVER_TOKEN below to auto-upload after each call.").font(Book.note)
                }
                #endif
                Button("Turn off recording", role: .destructive) { model.disarmRecording() }
                    .accessibilityIdentifier("eval.skydive.disarm")
            } else {
                Button("Record Skydive sessions") { token = ""; armingSkydive = true }
                    .accessibilityIdentifier("eval.skydive.arm")
            }
        }
        if !session.runs.isEmpty {
            FlightSection(title:"On this device",footer:"Kept until you delete them. No backup.") {
                #if !DIVE_PUBLIC
                if session.hasToken && session.runs.contains(where: { session.runState($0) != .uploaded }) {
                    Button("Upload pending sessions") {
                        model.uploadPendingSkydiveSessions()
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            session.enable(eligible)
                        }
                    }.accessibilityIdentifier("eval.upload.pending")
                }
                #endif
                ForEach(session.runs,id:\.self) { id in
                    ViewThatFits(in:.horizontal) {
                        HStack { actions(id) }.fixedSize()
                        VStack(alignment:.leading) { actions(id) }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
            }
        }
        FlightSection(title:"Offline exercises") {
            Toggle("Enable for this visit",isOn:Binding(get:{ showExercises },set:toggleExercises))
                .frame(minHeight:44).accessibilityIdentifier("eval.enable").disabled(!eligible)
            if showExercises {
                Button("Start live board") { token = ""; grant = session.requestLive() }.accessibilityIdentifier("eval.live")
                Button("Start grid exercise") { token = ""; starting = true }.accessibilityIdentifier("eval.start")
            }
        }
    }
    @ViewBuilder private func actions(_ id: UUID) -> some View {
        let status = session.runState(id) == .uploaded ? " · Uploaded" : ""
        Button("Review \(String(id.uuidString.prefix(8)))\(status)") { token = ""; session.review(id) }
            .accessibilityIdentifier("eval.review")
        Button("Delete local copy",role:.destructive) { deleting = id }
            .accessibilityLabel("Delete local copy \(String(id.uuidString.prefix(8)))")
            .accessibilityIdentifier("eval.delete")
    }
    private func raster(_ frame: EvalTrace.Frame) -> some View {
        VStack(spacing:2) {
            ForEach(0..<2,id:\.self) { row in
                HStack(spacing:2) {
                    ForEach(0..<3,id:\.self) { col in
                        Rectangle().fill(frame.pixels[3*row+col] == 255 ? FlightPalette.ink : FlightPalette.ink.opacity(0.12))
                            .frame(width:32,height:32)
                    }
                }
            }
        }.accessibilityElement(children:.ignore)
            .accessibilityLabel("Frame \(frame.revision), marker in row one, column \((frame.pixels.firstIndex(of:255) ?? 0)+1)")
    }
    @ViewBuilder private func review(_ trace: EvalTrace) -> some View {
        Text("Grid replay").font(Book.heading).accessibilityAddTraits(.isHeader)
        HStack(spacing:24) {
            ForEach(trace.blobs,id:\.revision) { frame in
                VStack(alignment:.leading) {
                    Text(frame.revision == 1 ? "Before" : "After").font(Book.label)
                    raster(frame)
                }
            }
        }
        Text("The script requested one move right. The grid accepted it. The second frame confirms the marker moved one column.")
        Text("Grid v1 · \(trace.events.count) verified events · Evaluation only").font(Book.note)
    }
    @ViewBuilder private var transferControls: some View {
        let isSkydive = session.reviewed?.schema == 3
        if session.busy {
            Button("Stop upload") { session.stop() }
        } else {
            #if !DIVE_PUBLIC
            switch session.state {
            case .local:
                Button(isSkydive ? "Upload JSON to server" : "Upload encrypted copy") { sending = session.reviewed?.run }
                    .disabled(!session.hasToken).accessibilityIdentifier("eval.upload")
            case .uploaded: Text("Server seal verified. SHA-256 \((session.uploadDigest.isEmpty ? session.digest : session.uploadDigest).prefix(12))…").font(Book.note)
            case .uncertain:
                if isSkydive {
                    Button("Retry upload to server") { sending = session.reviewed?.run }
                        .disabled(!session.hasToken).accessibilityIdentifier("eval.upload")
                } else {
                    Text("Upload status unknown. Check with the server owner before starting another run.")
                }
            }
            #endif
            Button(isSkydive ? "Export JSON" : "Export to Mac") { token = ""; exporting = true }
                .accessibilityIdentifier("eval.export")
            Button("Back to runs") { token = ""; session.stop() }.accessibilityIdentifier("eval.back")
        }
    }
    #if !DIVE_PUBLIC
    private var credentials: some View {
        FlightSection(title:"Receiver",footer:"Only \(EvalUpload.host). A token is needed for upload only. Removing it keeps the device key and local runs.") {
            if session.hasToken {
                Button("Remove token") { session.removeToken() }.accessibilityIdentifier("eval.remove")
            } else {
                SecureField("Receiver token",text:$token).font(Book.label)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .privacySensitive().frame(minHeight:44).accessibilityIdentifier("eval.token")
                Button("Save in Keychain") {
                    session.saveToken(token)
                    token = ""
                    if model.recordingAutoUpload { model.uploadPendingSkydiveSessions() }
                }
                .disabled(!EvalUpload.validToken(token)).accessibilityIdentifier("eval.save")
            }
        }
    }
    #endif
}
