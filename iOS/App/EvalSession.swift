import Foundation
import Observation

/// Only the Settings sheet owns this state. There is no resume, background
/// queue, live session observer, or path from replay to the input driver.
@MainActor @Observable final class EvalSession {
    private let store: EvalStore
    private let vault: EvalVault
    private let upload: EvalUpload
    private var transfer: Task<String,Error>?
    private(set) var enabled = false
    private(set) var hasToken = false
    private(set) var draft: EvalTrace.Fixture?
    private(set) var live: EvalLive?
    private var pending: UUID?
    private(set) var exportRequest: EvalExportRequest?
    private var available: Bool { enabled && !busy && draft == nil && live == nil && pending == nil }
    private(set) var runs: [UUID] = []
    private(set) var reviewed: EvalTrace?
    private(set) var digest = ""
    private(set) var uploadDigest = ""
    private(set) var state = EvalStore.State.local
    private(set) var notice = ""
    var busy: Bool { transfer != nil }

    init(store: EvalStore, vault: EvalVault, upload: EvalUpload) {
        self.store = store
        self.vault = vault
        self.upload = upload
    }

    #if DIVE_FLIGHT
    convenience init() {
        self.init(store:EvalStore(root:URL.applicationSupportDirectory.appendingPathComponent("GridEvalV1")),
                  vault:.device,upload:.receiver)
    }
    #endif

    func enforce(_ eligibility: EvalEligibility) {
        if !eligibility.allowed { enable(false) }
    }
    func enable(_ on: Bool) {
        stop()
        enabled = on
        runs = []
        hasToken = false
        guard on else { return }
        do {
            runs = try store.list()
            hasToken = try EvalUpload.available && vault.read(.bearer) != nil
        } catch { notice = "Local storage or Keychain unavailable." }
    }
    func stop() {
        transfer?.cancel()
        cancelExport()
        pending = nil
        live = nil
        draft = nil
        reviewed = nil
        digest = ""
        uploadDigest = ""
        notice = ""
    }
    // Every consent response, control and timeout belongs to one run.
    // A cancelled alert cannot authorize a later visit.
    func requestLive() -> UUID? {
        guard available, reviewed == nil else { return nil }
        notice = ""
        pending = UUID()
        return pending
    }
    func startLive(_ id: UUID, consented: Bool, source: String = EvalIndependence.board,
                   policy: any EvalBoardPolicy = EvalLocalRule(),
                   clock: @escaping () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) {
        guard enabled, pending == id else { return }
        pending = nil
        guard consented else { return }
        do { live = try EvalLive(id:id,source:source,policy:policy,clock:clock) }
        catch { enable(false) }
    }
    func perform(_ input: EvalBoard.Input, run: UUID, revision: Int) {
        guard enabled, live?.id == run, live?.frame.revision == revision else { return }
        do { try live?.accept(input) }
        catch { enable(false) }
    }
    func finishLive(run: UUID, revision: Int) {
        guard enabled, var current = live, current.id == run,
              current.frame.revision == revision, current.steps > 0 else { return }
        live = nil
        do { save(try current.finish()) }
        catch { enable(false) }
    }
    func expire(_ id: UUID) {
        if live?.id == id { enable(false) }
    }

    func start(consented: Bool) {
        guard available, consented else { return }
        stop()
        draft = EvalTrace.Fixture()
    }
    func finish() {
        guard enabled, var fixture = draft else { return }
        draft = nil
        do { save(try fixture.finish()) }
        catch { notice = "Could not finish this exercise." }
    }
    private func save(_ trace: EvalTrace) {
        do {
            try store.store(trace,keys:vault.keys(create:true))
            runs.insert(trace.run,at:0)
            notice = "Saved on this device."
        } catch EvalFailure.full {
            notice = "Storage full. Delete a local run to make room."
        } catch { notice = "Could not save this run. Check storage and device access." }
    }

    func review(_ id: UUID) {
        guard available, runs.contains(id) else { return }
        stop()
        do {
            let data = try store.load(id)
            reviewed = try vault.keys(create:false).open(data,run:id)
            digest = EvalLimits.hash(data)
            state = store.state(id)
        } catch { notice = "Unable to verify this run. It cannot be exported." }
    }
    func delete(_ id: UUID, confirmed: Bool) {
        guard available, confirmed, runs.contains(id) else { return }
        stop()
        do {
            try store.delete(id)
            runs.removeAll { $0 == id }
            notice = "Local copy deleted."
        } catch { notice = "Could not delete the local copy." }
    }

    func saveToken(_ value: String) {
        guard available, EvalUpload.available else { return }
        do {
            guard EvalUpload.validToken(value) else { throw EvalFailure.invalid }
            try vault.save(.bearer,Data(value.utf8))
            hasToken = true
            notice = "Token saved in this device’s Keychain."
        } catch { notice = "Could not save token." }
    }
    func removeToken() {
        guard available else { return }
        do {
            try vault.removeToken()
            hasToken = false
            notice = "Token removed."
        } catch { notice = "Could not remove token." }
    }

    func cancelExport() { exportRequest = nil }

    func prepareExport(run: UUID, code: String) throws {
        cancelExport()
        guard available, let trace = reviewed, trace.run == run else { throw EvalFailure.denied }
        try trace.validate()
        exportRequest = .init(run:run,digest:digest,recipient:try EvalRecipient(code:code))
    }

    // Consume the exact grant even on refusal. Re-open local ciphertext so
    // neither a stale review nor a replaced file can authorize another trace.
    func export(_ id: UUID, confirmedFingerprint: String?) throws -> Data {
        guard let grant = exportRequest, grant.id == id else { throw EvalFailure.denied }
        cancelExport()
        guard available, let trace = reviewed, trace.run == grant.run, digest == grant.digest,
              confirmedFingerprint == grant.recipient.fingerprint else { throw EvalFailure.denied }
        let local = try store.load(grant.run)
        guard EvalLimits.hash(local) == grant.digest,
              try vault.keys(create:false).open(local,run:grant.run) == trace else { throw EvalFailure.invalid }
        return try EvalExport.seal(trace,for:grant.recipient)
    }

    /// Direct plain JSON export for live Skydive sessions (no recipient key needed).
    func exportJSON(run: UUID) throws -> Data {
        guard available, let trace = reviewed, trace.run == run,
              trace.schema == EvalSkydive.schema else { throw EvalFailure.denied }
        let local = try store.load(run)
        guard EvalLimits.hash(local) == digest,
              try vault.keys(create:false).open(local,run:run) == trace else { throw EvalFailure.invalid }
        return try EvalExport.canonicalJSON(trace)
    }

    func send(confirmed: Bool) async {
        guard enabled, confirmed, !busy, exportRequest == nil, hasToken, let trace = reviewed,
              state == .local || (trace.schema == EvalSkydive.schema && state == .uncertain),
              store.state(trace.run) != .uploaded, !Task.isCancelled else { return }
        do {
            try trace.validate()
            let data = try store.load(trace.run)
            guard EvalLimits.hash(data) == digest, try vault.keys(create:false).open(data,run:trace.run) == trace,
                  let raw = try vault.read(.bearer), let token = String(data:raw,encoding:.utf8),
                  EvalUpload.validToken(token) else { throw EvalFailure.invalid }
            // Skydive live sessions (schema 3) upload directly as plain JSON over HTTPS+Bearer
            // so the server can unpack frames, audio and trajectory.jsonl without device keys.
            let payload = trace.schema == EvalSkydive.schema ? try EvalExport.canonicalJSON(trace) : data
            let expectedDigest = EvalLimits.hash(payload)
            // Persist before create. A missing receipt must never trigger a second POST.
            try store.mark(trace.run,complete:false)
            state = .uncertain
            notice = ""
            let task = Task { [upload] in
                try await upload.transfer(payload,token:token,schema:trace.schema,
                                          source:trace.source,purpose:trace.purpose,
                                          trainingAllowed:trace.training_allowed)
            }
            transfer = task
            defer { transfer = nil }
            let result = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: { task.cancel() }
            guard !task.isCancelled, result == expectedDigest else { throw EvalFailure.uncertain }
            try store.mark(trace.run,complete:true)
            uploadDigest = expectedDigest
            state = .uploaded
        } catch EvalFailure.denied {
            if enabled && reviewed != nil { notice = "Server rejected token (401). Check RECEIVER_TOKEN." }
        } catch {
            if enabled && reviewed != nil { notice = "Upload failed. Check connection and try again." }
        }
    }

    func runState(_ id: UUID) -> EvalStore.State {
        store.state(id)
    }

    /// Uploads a single schema-3 Skydive session as plain JSON over HTTPS+Bearer.
    /// Safe to retry if a prior upload failed before sealing.
    static func autoUploadSkydive(_ trace: EvalTrace, store: EvalStore, vault: EvalVault,
                                  upload: EvalUpload) async -> (uploaded: Bool, notice: String) {
        guard EvalUpload.available, trace.schema == EvalSkydive.schema else {
            return (false, "Skydive session saved in Evaluation.")
        }
        if store.state(trace.run) == .uploaded {
            return (true, "Skydive session already uploaded.")
        }
        do {
            guard let raw = try vault.read(.bearer),
                  let token = String(data: raw, encoding: .utf8),
                  EvalUpload.validToken(token) else {
                return (false, "Saved locally. Add RECEIVER_TOKEN in Settings → Evaluation to auto-upload.")
            }
            let payload = try EvalExport.canonicalJSON(trace)
            let expectedDigest = EvalLimits.hash(payload)
            try store.mark(trace.run, complete: false)
            let result = try await upload.transfer(payload, token: token, schema: trace.schema,
                                                   source: trace.source, purpose: trace.purpose,
                                                   trainingAllowed: trace.training_allowed)
            guard result == expectedDigest else {
                return (false, "Saved locally. Upload seal unverified — retry in Evaluation.")
            }
            try store.mark(trace.run, complete: true)
            return (true, "Skydive session uploaded to server.")
        } catch EvalFailure.denied {
            return (false, "Saved locally. Server rejected token (401) — check RECEIVER_TOKEN.")
        } catch {
            return (false, "Saved locally. Upload failed — will retry automatically.")
        }
    }

    /// Uploads all local un-uploaded schema-3 Skydive sessions. Returns (uploadedCount, lastNotice).
    static func uploadPendingSkydive(store: EvalStore, vault: EvalVault,
                                     upload: EvalUpload) async -> (count: Int, notice: String?) {
        guard EvalUpload.available else { return (0, nil) }
        guard let raw = try? vault.read(.bearer),
              let token = String(data: raw, encoding: .utf8),
              EvalUpload.validToken(token) else { return (0, nil) }
        guard let ids = try? store.list(),
              let keys = try? vault.keys(create: false) else { return (0, nil) }
        var uploaded = 0
        var lastNotice: String?
        for id in ids where store.state(id) != .uploaded {
            guard let data = try? store.load(id),
                  let trace = try? keys.open(data, run: id),
                  trace.schema == EvalSkydive.schema else { continue }
            let outcome = await autoUploadSkydive(trace, store: store, vault: vault, upload: upload)
            if outcome.uploaded { uploaded += 1 }
            lastNotice = outcome.notice
        }
        return (uploaded, lastNotice)
    }
}

/// Checked at the sheet boundary and again on every live callback.
struct EvalEligibility {
    let active: Bool
    let unlocked: Bool
    let idle: Bool
    let requestPending: Bool
    var allowed: Bool { active && unlocked && idle && !requestPending }
}
