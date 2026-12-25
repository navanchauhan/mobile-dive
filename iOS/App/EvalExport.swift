import Foundation
import CryptoKit

/// The only pairing material accepted by the app is the Mac's public key.
struct EvalRecipient {
    let key: Curve25519.KeyAgreement.PublicKey
    var code: String { "dive1-" + key.rawRepresentation.base64EncodedString() }
    var fingerprint: String { EvalExport.fingerprint(key.rawRepresentation) }

    init(key: Curve25519.KeyAgreement.PublicKey) { self.key = key }
    init(code: String) throws {
        guard code.utf8.count == 50, code.hasPrefix("dive1-"),
              let raw = Data(base64Encoded:String(code.dropFirst(6))), raw.count == 32,
              raw.contains(where:{ $0 != 0 }) else { throw EvalFailure.invalid }
        key = try .init(rawRepresentation:raw)
        guard self.code == code else { throw EvalFailure.invalid }
    }
}

/// Independent of the device vault and receiver format. HPKE base mode binds
/// the header and derives a fresh key for each file. Authenticate the file's
/// origin separately by comparing its digest with the exporting device.
enum EvalExport {
    private static let magic = Data("MobileDive/EvalExport/1\n".utf8)
    private static let suite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly
    static let limit = EvalLimits.session

    static func fingerprint(_ bytes: Data) -> String {
        let hash = Array(EvalLimits.hash(bytes))
        return stride(from:0,to:hash.count,by:8).map { String(hash[$0..<$0+8]) }.joined(separator:" ")
    }

    static func canonicalJSON(_ trace: EvalTrace) throws -> Data {
        try trace.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        let bytes = try encoder.encode(trace)
        if trace.schema != EvalSkydive.schema {
            guard bytes.count <= limit else { throw EvalFailure.full }
        }
        return bytes
    }

    static func openJSON(_ data: Data) throws -> EvalTrace {
        guard data.count >= 2 else { throw EvalFailure.invalid }
        let trace = try JSONDecoder().decode(EvalTrace.self,from:data)
        try trace.validate()
        return trace
    }

    static func seal(_ trace: EvalTrace, for recipient: EvalRecipient) throws -> Data {
        let message = try canonicalJSON(trace)
        var sender = try HPKE.Sender(recipientKey:recipient.key,ciphersuite:suite,info:magic)
        let header = magic + sender.encapsulatedKey
        let file = header + (try sender.seal(message,authenticating:header))
        guard file.count <= limit else { throw EvalFailure.full }
        return file
    }

    static func open(_ file: Data, key: Curve25519.KeyAgreement.PrivateKey) throws -> EvalTrace {
        let size = magic.count + 32
        guard file.count > size + 16, file.count <= limit, file.starts(with:magic) else { throw EvalFailure.invalid }
        let header = file.prefix(size)
        var reader = try HPKE.Recipient(privateKey:key,ciphersuite:suite,info:magic,
                                        encapsulatedKey:Data(header.suffix(32)))
        let plain = try reader.open(file.dropFirst(size),authenticating:header)
        let trace = try JSONDecoder().decode(EvalTrace.self,from:plain)
        // Reject additional fields, alternate encodings and unknown event graphs.
        guard try canonicalJSON(trace) == plain else { throw EvalFailure.invalid }
        return trace
    }
}

struct EvalExportRequest {
    let id = UUID()
    let run: UUID
    let digest: String
    let recipient: EvalRecipient
}
