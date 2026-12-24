import Foundation
import CryptoKit

enum EvalFailure: Error {
    case denied, invalid, full, unavailable, uncertain
}

enum EvalLimits {
    static let chunk = 4 * 1024 * 1024
    static let session = 16 * chunk
    static let runs = 128
    static func hash(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

/// Closed, versioned board vocabularies. No entry point takes a screenshot, arbitrary
/// text, model output, audio, a provider callback or a device command.
struct EvalTrace: Codable, Equatable {
    struct Frame: Codable, Equatable {
        let revision: Int
        let pixels: Data
        let sha256: String
        init(revision: Int, pixels: Data) {
            self.revision = revision
            self.pixels = pixels
            sha256 = EvalLimits.hash(pixels)
        }
        init(_ revision: Int, marker: Int) {
            self.revision = revision
            pixels = Data((0..<6).map { $0 == marker ? 255 : 0 })
            sha256 = EvalLimits.hash(pixels)
        }
    }
    enum Kind: String, Codable {
        case consent, context, frame, proposed, dispatched, receipt, observed, outcome, end, input, advice
    }
    struct Event: Codable, Equatable {
        let seq: Int
        let uptime_ns: UInt64
        let kind: Kind
        let revision: Int
        let basis: Int?
        let action: String?
        let result: String?
    }

    let schema: Int
    let run: UUID
    let epoch: Int
    let source: String
    let purpose: String
    let training_allowed: Bool
    let clock: String
    let width: Int
    let height: Int
    let geometry: String
    let objective: String
    let blobs: [Frame]
    let events: [Event]

    /// Semantic allowlist, including the two raster blobs and every causal edge.
    /// Replay validates stored data without invoking the fixture.
    func validate() throws {
        if schema == 2 { return try validateLive() }
        guard schema == 1, epoch == 1, source == "builtin_grid_v1", purpose == "eval", !training_allowed,
              clock == "uptime_ns", width == 3, height == 2, geometry == "row_major_top_left_gray8",
              objective == "move_right_once", blobs == [Frame(1,marker:0),Frame(2,marker:1)],
              events.map(\.kind) == [.consent,.context,.frame,.proposed,.dispatched,.receipt,.observed,.outcome,.end] else { throw EvalFailure.invalid }
        let values: [String?] = ["approved",nil,nil,nil,nil,"accepted",nil,"moved",nil]
        for (i, e) in events.enumerated() {
            guard e.seq == i, i == 0 || e.uptime_ns >= events[i-1].uptime_ns,
                  e.revision == (i < 6 ? 1 : 2),
                  e.basis == ((3...5).contains(i) ? 2 : i == 7 ? 6 : nil),
                  e.action == ((3...5).contains(i) ? "right" : nil),
                  e.result == values[i] else { throw EvalFailure.invalid }
        }
    }

    /// Only this in-process grid can produce a trace. A draft lives in RAM
    /// until the owner finishes. Leaving the page drops it.
    struct Fixture {
        private var marker = 0
        private var log = [Event]()
        private var frames = [Frame]()
        var current: Frame { frames[0] }

        init() {
            append(.consent, result:"approved")
            append(.context)
            frames.append(Frame(1,marker:marker))
            append(.frame)
        }
        private mutating func append(_ kind: Kind, basis: Int? = nil, action: String? = nil, result: String? = nil) {
            log.append(Event(seq:log.count,uptime_ns:DispatchTime.now().uptimeNanoseconds,
                kind:kind,revision:max(1,frames.count),basis:basis,action:action,result:result))
        }
        mutating func finish() throws -> EvalTrace {
            guard log.count == 3, let start = current.pixels.firstIndex(of:255), start % 3 < 2 else {
                throw EvalFailure.invalid
            }
            append(.proposed,basis:2,action:"right")
            append(.dispatched,basis:2,action:"right")
            marker += 1
            append(.receipt,basis:2,action:"right",result:"accepted")
            let observed = Frame(2,marker:marker)
            frames.append(observed)
            append(.observed)
            let moved = observed.pixels.firstIndex(of:255) == start+1
            append(.outcome,basis:6,result:moved ? "moved" : "unchanged")
            append(.end)
            let trace = EvalTrace(schema:1,run:UUID(),epoch:1,source:"builtin_grid_v1",purpose:"eval",
                training_allowed:false,clock:"uptime_ns",width:3,height:2,geometry:"row_major_top_left_gray8",
                objective:"move_right_once",blobs:frames,events:log)
            try trace.validate()
            return trace
        }
    }
}

/// RFC 9180 authenticated mode. The two separate device keys never travel
/// with the ciphertext. The archive is one HPKE message, chunked after sealing.
struct EvalKeys {
    private let recipient: Curve25519.KeyAgreement.PrivateKey
    private let author: Curve25519.KeyAgreement.PrivateKey
    private static let info = Data("MobileDive/eval/grid/v1".utf8)
    private static let suite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly

    init() {
        recipient = .init()
        author = .init()
    }
    init(stored: Data) throws {
        guard stored.count == 64 else { throw EvalFailure.unavailable }
        recipient = try .init(rawRepresentation: stored.prefix(32))
        author = try .init(rawRepresentation: stored.suffix(32))
    }
    var storage: Data { recipient.rawRepresentation + author.rawRepresentation }

    func seal(_ trace: EvalTrace) throws -> Data {
        try trace.validate()
        var sender = try HPKE.Sender(recipientKey:recipient.publicKey,ciphersuite:Self.suite,
                                     info:Self.info,authenticatedBy:author)
        let bytes = try JSONEncoder().encode(trace)
        let archive = try sender.encapsulatedKey + sender.seal(bytes)
        guard archive.count <= EvalLimits.session else { throw EvalFailure.full }
        return archive
    }
    func open(_ archive: Data, run: UUID) throws -> EvalTrace {
        guard (49...EvalLimits.session).contains(archive.count) else { throw EvalFailure.invalid }
        var reader = try HPKE.Recipient(privateKey:recipient,ciphersuite:Self.suite,info:Self.info,
            encapsulatedKey:Data(archive.prefix(32)),authenticatedBy:author.publicKey)
        let bytes = try reader.open(Data(archive.dropFirst(32)))
        let trace = try JSONDecoder().decode(EvalTrace.self,from:bytes)
        guard trace.run == run else { throw EvalFailure.invalid }
        try trace.validate()
        return trace
    }
}
