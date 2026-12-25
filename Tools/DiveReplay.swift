import CryptoKit
import Foundation
import Security

/// Standalone command-line app. Never accept a private key via arguments,
/// environment or file. No key generation on read, overwrite or sync.
@main private enum DiveReplay {
    typealias PrivateKey = Curve25519.KeyAgreement.PrivateKey
    private static let query: [String:Any] = [
        kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:"dev.navan.mobiledive.mac-replay",
        kSecAttrAccount as String:"recipient-v1",
        kSecAttrSynchronizable as String:false
    ]

    static func key(create: Bool) throws -> PrivateKey {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary,&item)
        if status == errSecSuccess, let bytes = item as? Data {
            return try PrivateKey(rawRepresentation:bytes)
        }
        guard status == errSecItemNotFound, create else { throw EvalFailure.unavailable }
        print("Create a local recipient key in this Mac’s Keychain? Type create to continue.")
        guard readLine() == "create" else { throw EvalFailure.denied }
        let key = PrivateKey()
        var add = query
        add[kSecValueData as String] = key.rawRepresentation
        guard SecItemAdd(add as CFDictionary,nil) == errSecSuccess else { throw EvalFailure.unavailable }
        return key
    }

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let valid = args == ["create"] || args == ["recipient"] ||
            (args.count == 2 && args[0] == "replay") ||
            (args.count == 3 && args[0] == "unpack")
        guard valid else {
            print("Usage: dive-replay create | recipient | replay FILE | unpack FILE OUTDIR")
            return
        }
        if args.count == 3 && args[0] == "unpack" {
            let inputURL = URL(fileURLWithPath: args[1])
            if let head = try? EvalReplay.read(inputURL, unlimited: true), head.first == UInt8(ascii: "{") {
                do {
                    let count = try EvalReplay.unpackJSON(inputURL, to: URL(fileURLWithPath: args[2]))
                    print("Unpacked \(count) frames, trace.json and trajectory.jsonl to \(args[2])")
                    return
                } catch {
                    print("Unpack failed. Check that the file is a valid Mobile Dive JSON trace.")
                    exit(1)
                }
            }
        }
        guard isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 else {
            print("Use an interactive Terminal window.")
            exit(1)
        }
        do {
            let key = try key(create:args[0] == "create")
            if args.count == 1 {
                let recipient = EvalRecipient(key:key.publicKey)
                print("Mac public code\n\(recipient.code)\nRecipient fingerprint\n\(recipient.fingerprint)")
                return
            }
            if args[0] == "unpack" {
                let count = try EvalReplay.unpack(URL(fileURLWithPath:args[1]),
                                                  to:URL(fileURLWithPath:args[2]),key:key) { digest in
                    print("File fingerprint\n\(digest)\nCompare all eight groups with the exporting device. Type match to unpack.")
                    return readLine() == "match"
                }
                print("Unpacked \(count) frames, trace.json and trajectory.jsonl to \(args[2])")
                return
            }
            try EvalReplay.replay(URL(fileURLWithPath:args[1]),key:key) { digest in
                print("File fingerprint\n\(digest)\nCompare all eight groups with the exporting device. Type match to open.")
                return readLine() == "match"
            } display: { page in
                print("\n\(page)\nReturn for next frame, p for previous, q to quit.")
                return readLine()
            }
        } catch EvalFailure.unavailable {
            print("Check the file and local Keychain access. Run create only for a new recipient.")
            exit(1)
        } catch {
            print("Replay refused. Check confirmation, recipient, file integrity and format.")
            exit(1)
        }
    }
}
