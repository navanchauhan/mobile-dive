import Foundation
import CryptoKit

/// Only owner-edited notes may reach disk. No provider output, free-form tool
/// arguments, screenshots, transcripts, consent answers or target coordinates.
struct TaskNotes: Codable, Equatable {
    var original = "", current = "", constraints = "", corrections = "", facts = "", completed = "", remaining = ""
    var entries: [String] { [original, current, constraints, corrections, facts, completed, remaining] }
    var empty: Bool { entries.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    static func suitable(_ text: String) -> Bool {
        guard text.utf8.count <= 512, !LaunchName.reserved(text),
              text.unicodeScalars.allSatisfy({ !$0.properties.isDefaultIgnorableCodePoint && (!CharacterSet.controlCharacters.contains($0) || $0 == "\n") }) else { return false }
        // Defense in depth for accidental pastes. Never automatically save a conversation.
        let folded = text.precomposedStringWithCompatibilityMapping.lowercased()
        return folded.range(of: #"password|passcode|secret|api[ _-]?key|token|bearer|private key|cookie|otp\b|\bpin\b|verification code|sk-|://|[0-9]{5}|[a-z0-9+/_=-]{28}"#, options: .regularExpression) == nil
    }
    var valid: Bool { entries.allSatisfy(Self.suitable) }
}

struct TaskRecord: Codable, Equatable {
    enum Action: String, Codable, CaseIterable {
        case tap, pinch, drag, typing, navigation, hold
        init(_ gesture: Gesture) {
            switch gesture {
            case .tap: self = .tap
            case .pinch: self = .pinch
            case .drag: self = .drag
            case .hold, .pressHold: self = .hold
            case .text, .enter, .erase: self = .typing
            case .open, .home, .spotlight, .switcher: self = .navigation
            }
        }
    }
    enum Outcome: String, Codable { case delivered, notSent, unknown }
    struct Step: Codable, Equatable {
        let position: Int
        let action: Action
        let outcome: Outcome
        var review: Review?
    }
    enum Status: String, Codable { case running, paused, stopped, disconnected, interrupted }
    enum Review: String, Codable { case observed, noChange }
    var status: Status = .running
    private(set) var observed = 0, noChange = 0
    var unresolved: Int { unknown - observed - noChange }
    mutating func review(_ evidence: Review) {
        guard pending == nil, unresolved > 0, recent.last?.outcome == .unknown,
              recent.last?.review == nil else { return }
        recent[recent.count - 1].review = evidence
        switch evidence {
        case .observed: observed += 1
        case .noChange: noChange += 1
        }
    }
    let schema: Int
    let id: UUID
    let scope: String
    var updated: Date
    var notes = TaskNotes()
    private(set) var position = 0, compactions = 0, historyCuts = 0
    private(set) var recent = [Step]()
    private(set) var totals = [String:Int]()
    private(set) var pending: Action?
    private(set) var awaitingApproval = false, expiredApproval = false
    static let window = 24
    init(scope: String, now: Date = Date()) {
        schema = 1; id = UUID(); self.scope = scope; updated = now
    }
    var unknown: Int { totals[Outcome.unknown.rawValue, default: 0] + (pending == nil ? 0 : 1) }
    var delivered: Int { totals[Outcome.delivered.rawValue, default: 0] }
    mutating func begin(_ action: Action) -> Bool {
        guard status == .running, unresolved == 0, pending == nil, !awaitingApproval, position < 1_000_000 else { return false }
        pending = action
        return true
    }
    mutating func resolve(_ outcome: Outcome) {
        guard let action = pending else { return }
        pending = nil; position += 1
        totals[outcome.rawValue, default: 0] += 1
        totals[action.rawValue, default: 0] += 1
        recent.append(Step(position: position, action: action, outcome: outcome))
        if recent.count > Self.window {
            recent.removeFirst(Self.window / 2)
            compactions += 1
        }
    }
    mutating func cutHistory() { historyCuts = min(historyCuts + 1, 1_000_000) }
    mutating func approval(_ pending: Bool) { awaitingApproval = pending }
    mutating func interrupt(_ reason: Status) {
        status = reason
        resolve(.unknown)
        if awaitingApproval { expiredApproval = true }
        awaitingApproval = false
    }
    func valid(for owner: String, now: Date) -> Bool {
        let outcomes = ["delivered","notSent","unknown"]
        let kinds = Action.allCases.map(\.rawValue)
        guard (0...1_000_000).contains(observed), (0...1_000_000).contains(noChange),
              schema == 1, scope == owner, !owner.isEmpty, notes.valid,
              (0...86400).contains(now.timeIntervalSince(updated)), (0...1_000_000).contains(position),
              (0...1_000_000).contains(historyCuts), (0...100_000).contains(compactions),
              recent.count <= Self.window, recent.count + compactions * (Self.window / 2) == position,
              totals.allSatisfy({ (outcomes + kinds).contains($0.key) && (0...position).contains($0.value) }),
              outcomes.reduce(0, { $0 + totals[$1,default:0] }) == position,
              kinds.reduce(0, { $0 + totals[$1,default:0] }) == position else { return false }
        guard observed + noChange <= totals["unknown",default:0], unresolved <= 1,
              status == .running || (pending == nil && !awaitingApproval),
              pending == nil || !awaitingApproval,
              unresolved == 0 || pending != nil || (recent.last?.outcome == .unknown && recent.last?.review == nil),
              recent.allSatisfy({ $0.review == nil || $0.outcome == .unknown }),
              recent.filter({ $0.review == .observed }).count <= observed,
              recent.filter({ $0.review == .noChange }).count <= noChange,
              recent.filter({ $0.outcome == .unknown && $0.review == nil }).count == unresolved - (pending == nil ? 0 : 1)
        else { return false }
        return recent.enumerated().allSatisfy { $1.position == position - recent.count + $0 + 1 }
    }
}

/// One slot. The generation changes at an account boundary without reading or
/// deriving an identifier from the owner's sign-in credentials.
enum TaskIdentity {
    private static let key = "flight.taskGeneration"
    static func rotate() { UserDefaults.standard.set(UUID().uuidString, forKey: key) }
    // Include advanced routing overrides, without copying their contents into the journal.
    static func backend(_ setup: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let bytes = try? encoder.encode(setup) else { return UUID().uuidString }
        return Data(SHA256.hash(data: bytes)).base64EncodedString()
    }
    static func scope(_ provider: String) -> String {
        if UserDefaults.standard.string(forKey: key) == nil { rotate() }
        return (UserDefaults.standard.string(forKey: key) ?? "") + "/" + provider
    }
}

struct TaskStore {
    enum Problem: Error { case invalid, tooLarge, unavailable }
    static let limit = 16 * 1024
    let directory: URL
    init(directory: URL = URL.applicationSupportDirectory.appending(path:"TaskMemory",directoryHint:.isDirectory)) {
        self.directory = directory
    }
    var file: URL { directory.appending(path:"current.task") }
    func clear() throws {
        if FileManager.default.fileExists(atPath:file.path) { try FileManager.default.removeItem(at:file) }
    }
    func save(_ notes: TaskNotes, scope: String, id: UUID?, evidence: TaskRecord.Review?) throws -> UUID {
        let previous = try load(scope: scope)
        guard previous?.id == id else { throw Problem.invalid }
        var task = previous ?? TaskRecord(scope: scope)
        if let evidence {task.review(evidence)}
        task.notes=notes; task.updated=Date()
        if task.status == .running {task.status = .paused}
        try write(task)
        return task.id
    }
    func write(_ record: TaskRecord, now: Date = Date()) throws {
        guard record.valid(for:record.scope,now:now) else { throw Problem.invalid }
        var folder = directory
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        #if os(iOS)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        #endif
        let payload = try JSONEncoder().encode(record)
        let bytes = Data(SHA256.hash(data:payload)) + payload
        guard bytes.count <= Self.limit else { throw Problem.tooLarge }
        #if os(iOS)
        try bytes.write(to:file,options:[.atomic,.completeFileProtection])
        #else
        try bytes.write(to:file,options:.atomic)
        #endif
    }
    func load(scope: String, now: Date = Date()) throws -> TaskRecord? {
        guard FileManager.default.fileExists(atPath:file.path) else { return nil }
        let input = try FileHandle(forReadingFrom:file)
        defer { try? input.close() }
        let bytes = try input.read(upToCount:Self.limit+1) ?? Data()
        guard bytes.count <= Self.limit, bytes.count > 32 else { throw Problem.tooLarge }
        let data = bytes.dropFirst(32)
        guard bytes.prefix(32).elementsEqual(SHA256.hash(data:data)),
              var record = try? JSONDecoder().decode(TaskRecord.self,from:data),
              record.valid(for:scope,now:now) else { throw Problem.invalid }
        if record.status == .running { record.interrupt(.interrupted) }
        return record
    }
}

/// One journal per call chain. The driver cannot run before the pending write succeeds.
final class TaskBook {
    private(set) var record: TaskRecord
    private let store: TaskStore
    private let scope: () -> String
    private var firstTyped: String?
    private var recentTyped = [String]()
    private var lastHeard: String?
    private(set) var closed = false
    init(record: TaskRecord, store: TaskStore, scope: @escaping () -> String) {
        self.record = record; self.store = store; self.scope = scope
    }
    var matchesScope: Bool { !closed && scope() == record.scope }
    func commit() throws {
        guard matchesScope else { throw TaskStore.Problem.unavailable }
        record.updated = Date()
        try store.write(record)
    }
    func begin(_ action: Gesture) throws {
        guard record.begin(.init(action)) else { throw TaskStore.Problem.invalid }
        try commit()
    }
    func resolve(_ outcome: TaskRecord.Outcome) throws {
        record.resolve(outcome)
        try commit()
    }
    func interrupt(_ reason: TaskRecord.Status) throws { record.interrupt(reason); try commit() }
    func activate() throws {
        guard record.unresolved == 0 else { throw TaskStore.Problem.invalid }
        record.status = .running
        try commit()
    }
    func approval(_ pending: Bool) throws { record.approval(pending); try commit() }
    func close(_ reason: TaskRecord.Status) throws {
        defer { closed = true; firstTyped = nil; recentTyped = []; lastHeard = nil }
        try interrupt(reason)
    }
    func typed(_ text: String) {
        guard !closed, TaskNotes.suitable(text) else { return }
        if firstTyped == nil { firstTyped = text }
        else {
            recentTyped.append(text)
            if recentTyped.count > 6 { recentTyped.removeFirst(3); record.cutHistory() }
        }
    }
    func heard(_ text: String) { lastHeard = !closed && TaskNotes.suitable(text) ? text : nil }
    func cutHistory() { if !closed { record.cutHistory() } }
    /// JSON data only. Never replay tool calls or copy a model reply into owner context.
    func context() -> String? {
        guard matchesScope else { return nil }
        struct Digest: Encodable {
            let ownerNotes: TaskNotes
            let firstTyped: String?
            let recentTyped: [String]
            let unverifiedSpeech: String?
            let deliveredInputs: Int
            let unresolved: Int
            let position: Int, compactions: Int, historyCuts: Int
            let totals: [String: Int]
            let observed: Int, noChange: Int
            let expiredApproval: Bool
            let recent: [TaskRecord.Step]
        }
        let d = Digest(ownerNotes:record.notes,firstTyped:firstTyped,recentTyped:recentTyped,
                       unverifiedSpeech:lastHeard,deliveredInputs:record.delivered,unresolved:record.unresolved,
                       position:record.position,compactions:record.compactions,historyCuts:record.historyCuts,totals:record.totals,
                       observed:record.observed,noChange:record.noChange,expiredApproval:record.expiredApproval,recent:Array(record.recent.suffix(8)))
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(d), data.count <= TaskStore.limit else { return nil }
        return String(decoding:data,as:UTF8.self)
    }
}

/// No input from a restored call until a new owner instruction and a new
/// foreground observation and picture agree. A queued instruction is single use.
struct ResumeGate {
    static let selectionPrompt = "Switch directly to the app you want to continue in."
    private(set) var waiting = false
    private(set) var after = 0.0
    private var next: String?
    mutating func interrupt(at now: Double) {
        waiting = true; next = nil; after = now
    }
    mutating func request(_ words: String, at now: Double) -> Bool {
        let text = words.trimmingCharacters(in:.whitespacesAndNewlines)
        guard waiting, !text.isEmpty, text.utf8.count <= 2000, !LaunchName.reserved(text) else { return false }
        next = text; after = now
        return true
    }
    mutating func take(frame: Double, foreground: Double, changed: Double, valid: Bool) -> String? {
        guard waiting, valid, let words = next, frame > max(after,changed), foreground > max(after,changed) else { return nil }
        self = ResumeGate()
        return words
    }
}
