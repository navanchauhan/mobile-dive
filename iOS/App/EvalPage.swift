import SwiftUI

struct EvalPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var session = EvalSession()
    @State private var token = ""
    @State private var starting = false
    @State private var sending = false
    @State private var deleting: UUID?

    private func toggle(_ on: Bool) {
        token = ""
        starting = false
        sending = false
        deleting = nil
        session.enable(on)
    }

    var body: some View {
        FlightPage(title:"Synthetic evaluation",id:"eval.done",close:{ toggle(false); dismiss() }) {
            Toggle("Enable for this visit",isOn:Binding(get:{ session.enabled },set:toggle))
                .frame(minHeight:44).accessibilityIdentifier("eval.enable")
            if !session.enabled {
                Text("Try a three-column grid inside Mobile Dive. Only the grid and its scripted move are recorded. No calls, other apps, microphone, or model training.")
            } else {
                if let draft = session.draft {
                    Text("Recording the grid only").font(Book.heading).accessibilityAddTraits(.isHeader)
                    raster(draft.current)
                    Button("Move right and save") { session.finish() }.accessibilityIdentifier("eval.finish")
                    Button("Stop and discard") { session.stop() }.accessibilityIdentifier("eval.stop")
                } else if let trace = session.reviewed {
                    review(trace)
                } else {
                    library
                }
                if !session.notice.isEmpty { Text(session.notice).font(Book.note).accessibilityIdentifier("eval.notice") }
                if !session.busy && session.draft == nil { credentials }
            }
        }
        .buttonStyle(FlightTextButton())
        .onDisappear { toggle(false) }
        .onChange(of:phase) { _,next in if next != .active { toggle(false) } }
        .alert("Record one grid exercise?",isPresented:$starting) {
            Button("Start recording") { session.start(consented:true) }
            Button("Cancel",role:.cancel) {}
        } message: {
            Text("Save two synthetic frames, the scripted move and its result for evaluation only. Nothing leaves this device unless you review and upload it.")
        }
        .alert("Upload this encrypted run?",isPresented:$sending) {
            Button("Upload now") { Task { await session.send(confirmed:true) } }
            Button("Cancel",role:.cancel) {}
        } message: {
            Text("The receiver at dive-eval.darkfactoryinc.com keeps the encrypted copy until its owner deletes it. Only the device key can open it.")
        }
        .alert("Delete local copy?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),
               presenting:deleting) { id in
            Button("Delete",role:.destructive) { session.delete(id,confirmed:true) }
            Button("Cancel",role:.cancel) {}
        } message: { _ in Text("This cannot be undone. Any server copy requires separate deletion by the server owner.") }
    }

    @ViewBuilder private var library: some View {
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
        if session.busy {
            Button("Stop upload") { session.stop() }
        } else {
            switch session.state {
            case .local:
                Button("Upload encrypted copy") { sending = true }
                    .disabled(!session.hasToken).accessibilityIdentifier("eval.upload")
            case .uploaded: Text("Server seal verified. SHA-256 \(session.digest.prefix(12))…").font(Book.note)
            case .uncertain: Text("Upload status unknown. Check with the server owner before starting another run.")
            }
            Button("Back to runs") { token = ""; session.stop() }.accessibilityIdentifier("eval.back")
        }
    }
    private var credentials: some View {
        FlightSection(title:"Receiver",footer:"Only dive-eval.darkfactoryinc.com. A token is needed for upload only. Removing it keeps the device key and local runs.") {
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
}
