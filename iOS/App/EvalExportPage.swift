import SwiftUI
import UniformTypeIdentifiers

/// Write-only. The system file picker receives only a sealed envelope.
struct EvalDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.data, .json]
    let bytes: Data
    init(_ bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws { throw EvalFailure.denied }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents:bytes)
    }
}

struct EvalExportPage: View {
    let session: EvalSession
    let trace: EvalTrace
    let eligible: () -> Bool
    let close: () -> Void
    @State private var code = ""
    @State private var message = ""
    @State private var document: EvalDocument?
    @State private var picking = false
    @State private var digest = ""
    @FocusState private var typing: Bool

    private var plainJSON: Bool { trace.schema == EvalSkydive.schema }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(plainJSON ? "Export JSON" : "Export to Mac").font(Book.heading).accessibilityAddTraits(.isHeader)
            Text("\(plainJSON ? "Skydive session" : trace.schema == 1 ? "Scripted grid" : "Live board") · \(trace.blobs.count) frames · \(trace.run.uuidString.prefix(8))")
                .font(Book.label)
            if plainJSON {
                Text("Saves this session’s frames, actions, replies and audio (if recorded) as a plain JSON file. Unpack it with dive-replay unpack on your Mac or server.")
                Button("Save JSON file") { savePlainJSON() }
                    .accessibilityIdentifier("export.save.json")
                Text("Deleting this run in Mobile Dive won’t delete exported files.").font(Book.note)
            } else if !digest.isEmpty {
                Text("Compare this file fingerprint with the one shown by the Mac replay tool before opening the run.")
                fingerprint(digest,"export.digest")
            } else if let request = session.exportRequest {
                Text("Compare all eight groups with the fingerprint shown on the Mac, or read to you by its owner. Confirm only if every group matches.")
                fingerprint(request.recipient.fingerprint,"export.fingerprint")
                Text("This Mac will be able to read the frames, choices, suggestions and timing for this run. No device keys are included.")
                Button("I verified this Mac. Encrypt run") { confirm(request) }
                    .accessibilityIdentifier("export.confirm")
            } else {
                Text("Paste the public code from the Mac that should open this run. To use your own Mac, run dive-replay recipient on it. If someone asked you for recordings, get the code and fingerprint from them directly. Never enter a private key.")
                TextField("Mac public code",text:$code)
                    .font(Book.label).focused($typing).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .keyboardType(.asciiCapable).frame(minHeight:44).accessibilityIdentifier("export.code")
                    .onChange(of:code) { _,value in if value.utf8.count > 64 { code = "" } }
                    .onSubmit(check)
                Button("Check recipient",action:check).accessibilityIdentifier("export.check")
                Text("Only this export uses the code. No recipient is saved.").font(Book.note)
            }
            if !plainJSON, let document {
                Button("Save encrypted copy") { save(document) }.accessibilityIdentifier("export.save")
                Text("Choose a location you control. A cloud folder may sync the encrypted file. Deleting this run here won’t delete saved copies.").font(Book.note)
            }
            if !message.isEmpty { Text(message).accessibilityIdentifier("export.message") }
            Button("Back to review") { reset(); close() }.accessibilityIdentifier("export.back")
        }
        .onDisappear { reset() }
        .fileExporter(isPresented:$picking,document:document,
                      contentTypes:[plainJSON ? .json : .data],
                      defaultFilename:"MobileDive-\(trace.run.uuidString.prefix(8)).\(plainJSON ? "json" : "dive")") { result in
            switch result {
            case .success: complete()
            case .failure: reset(); message = plainJSON ? "Could not save JSON file." : "Could not save. Check the destination and verify the Mac again."
            }
        } onCancellation: { reset() }
    }

    private func savePlainJSON() {
        guard eligible(), session.reviewed?.run == trace.run, !picking else { reset(); return }
        do {
            let bytes = try session.exportJSON(run:trace.run)
            let file = EvalDocument(bytes)
            document = file
            #if DIVE_FLIGHT
            picking = true
            #else
            try saveTestEnvelope(file.bytes)
            complete()
            #endif
        } catch {
            reset()
            message = "Could not export JSON."
        }
    }

    private func fingerprint(_ text: String, _ id: String) -> some View {
        Text(verbatim:text).font(.system(.body,design:.monospaced))
            .fixedSize(horizontal:false,vertical:true).accessibilityIdentifier(id)
    }
    private func check() {
        guard eligible() else { reset(); return }
        typing = false
        message = ""
        do { try session.prepareExport(run:trace.run,code:code.trimmingCharacters(in:.whitespacesAndNewlines)) }
        catch { message = "Check the complete public code from your Mac." }
        code = ""
    }
    private func confirm(_ request: EvalExportRequest) {
        guard eligible() else { reset(); return }
        do {
            let bytes = try session.export(request.id,confirmedFingerprint:request.recipient.fingerprint)
            digest = EvalExport.fingerprint(bytes)
            document = EvalDocument(bytes)
        } catch { reset(); message = "Could not verify the run or recipient. Review the original again." }
    }
    private func save(_ file: EvalDocument) {
        guard eligible(), session.reviewed?.run == trace.run, !picking,
              document?.bytes == file.bytes else { reset(); return }
        #if DIVE_FLIGHT
        picking = true
        #else
        do { try saveTestEnvelope(file.bytes); complete() }
        catch { reset(); message = "Could not save." }
        #endif
    }
    private func complete() {
        document = nil
        message = plainJSON ? "JSON file saved." : "Encrypted copy saved."
    }
    private func reset() {
        session.cancelExport()
        code = ""
        digest = ""
        document = nil
        message = ""
        picking = false
    }
}
