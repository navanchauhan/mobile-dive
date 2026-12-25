import SwiftUI

struct EvalPage: View {
    @ObservedObject var model: FlightLive
    @State private var grant: UUID?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var session = EvalSession()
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

    private func toggle(_ on: Bool) {
        token = ""
        grant = nil
        exporting = false
        starting = false
        armingSkydive = false
        sending = nil
        deleting = nil
        session.enable(on && eligible)
    }

    var body: some View {
        FlightPage(title:session.live == nil ? "Evaluation" : "Recording board",id:"eval.done",close:{ toggle(false); dismiss() }) {
            Toggle("Enable for this visit",isOn:Binding(get:{ session.enabled },set:toggle))
                .frame(minHeight:44).accessibilityIdentifier("eval.enable").disabled(!eligible)
            if !session.enabled {
                Text("Enable to arm live Skydive session recording for Gemma fine-tuning, run the interactive board or scripted grid, and review or export saved runs.")
            } else {
                if exporting, let trace = session.reviewed {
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
                #if !DIVE_PUBLIC
                if !exporting && !session.busy && session.draft == nil && session.live == nil {
                    credentials
                }
                #endif
            }
        }
        .buttonStyle(FlightTextButton())
        .onDisappear { toggle(false) }
        .onChange(of:phase) { _,next in if next != .active { toggle(false) } }
        .onReceive(model.$phase) { if $0 != .idle { toggle(false) } }
        .onChange(of:CallRequest.shared.asked) { _,request in if request != nil { toggle(false) } }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.willResignActiveNotification)) { _ in toggle(false) }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in toggle(false) }
        .alert("Record this board?",isPresented:Binding(get:{ grant != nil },set:{ if !$0 { grant = nil } }),
               presenting:grant) { id in
            Button("Record board") { session.startLive(id,consented:eligible) }
            Button("Cancel",role:.cancel) { session.startLive(id,consented:false) }
        } message: { _ in
            Text("Record this board’s frames, your choices, local rule suggestions and timing for evaluation only. Save on this device or discard. Leaving, locking or starting a call discards the draft.")
        }
        .alert("Record next Skydive session?",isPresented:$armingSkydive) {
            Button("Arm recording") { model.armRecording(consented:true,includeAudio:model.recordingAudio) }
            Button("Cancel",role:.cancel) {}
        } message: {
            Text("Saves pictures of your entire screen, including notifications, typed text, Skydive’s actions and replies, and microphone audio if it’s on. Recordings are meant for training another AI model, Gemma. They stay on this device until you export one. Don’t open passwords, banking or private messages, and don’t record anyone who hasn’t agreed. Turns off after one call.")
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
                      footer:"Off by default. Recording disarms automatically after one call. Saved runs are encrypted on this device and can be exported to Mac and unpacked for Gemma fine-tuning.") {
            if model.brain.routed {
                Text("Switch Your AI to Skydive by OpenAI to record Skydive sessions.").font(Book.note)
            } else if model.recordingArmed {
                Text("Armed for your next Skydive call. Close Settings and tap Start Skydive.")
                    .font(Book.label).accessibilityIdentifier("eval.skydive.armed")
                Toggle("Include microphone audio", isOn: Binding(
                    get: { model.recordingAudio },
                    set: { model.armRecording(consented: true, includeAudio: $0) }
                )).frame(minHeight: 44).accessibilityIdentifier("eval.skydive.audio")
                Button("Disarm recording", role: .destructive) { model.disarmRecording() }
                    .accessibilityIdentifier("eval.skydive.disarm")
            } else {
                Button("Record next Skydive session") { token = ""; armingSkydive = true }
                    .accessibilityIdentifier("eval.skydive.arm")
            }
        }
        Button("Start live board") { token = ""; grant = session.requestLive() }.accessibilityIdentifier("eval.live")
        Button("Start grid exercise") { token = ""; starting = true }.accessibilityIdentifier("eval.start")
        if !session.runs.isEmpty {
            FlightSection(title:"On this device",footer:"Kept until you delete them. No backup. Losing the device key prevents recovery.") {
                ForEach(session.runs,id:\.self) { id in
                    ViewThatFits(in:.horizontal) {
                        HStack { actions(id) }.fixedSize()
                        VStack(alignment:.leading) { actions(id) }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
            }
        }
    }
    @ViewBuilder private func actions(_ id: UUID) -> some View {
        Button("Review \(String(id.uuidString.prefix(8)))") { token = ""; session.review(id) }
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
            case .uncertain: Text("Upload status unknown. Check with the server owner before starting another run.")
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
                Button("Save in Keychain") { session.saveToken(token); token = "" }
                    .disabled(!EvalUpload.validToken(token)).accessibilityIdentifier("eval.save")
            }
        }
    }
    #endif
}
