import Foundation
import CryptoKit
import Darwin

/// A different ephemeral recipient for each isolated simulator. Only its
/// public code and fingerprint enter the XCTest bundle. No Keychain access.
@main private enum ExportBridge {
    static func main() throws {
        let key = Curve25519.KeyAgreement.PrivateKey()
        let recipient = EvalRecipient(key:key.publicKey)
        try (recipient.code + "\n" + recipient.fingerprint).write(toFile:"Checks/Recipient.txt",
                                                                   atomically:true,encoding:.utf8)
        let file = URL(fileURLWithPath:"delivered.dive")
        let parent = getppid()
        for _ in 0..<3600 {
            if FileManager.default.fileExists(atPath:file.path) { break }
            if getppid() != parent { exit(1) }
            sleep(1)
        }
        var pages = [String]()
        try EvalReplay.replay(file,key:key,verify:{ _ in true }) { text in
            pages.append(text)
            return "n"
        }
        guard pages.count == 4, pages[0].contains("Live board"), pages[0].contains("target D3"),
              pages[1].contains("follow"), pages[2].contains("move down"),
              pages[3].contains("2    .   o"), pages[3].contains("[.]"),
              pages[3].contains("changed"), pages[3].contains("end") else { throw EvalFailure.invalid }
        print("PASS Mac HPKE import and replay of four simulator frames, target D3, follow right, manual down, final B2")
    }
}
