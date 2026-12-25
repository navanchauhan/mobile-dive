import Foundation
import Security

/// Two private, local-only Keychain items. No shared Controls group fallback.
struct EvalVault {
    enum Item: String { case keys, bearer }
    var read: (Item) throws -> Data?
    var save: (Item, Data) throws -> Void
    var removeToken: () throws -> Void

    func keys(create: Bool) throws -> EvalKeys {
        if let value = try read(.keys) { return try EvalKeys(stored:value) }
        guard create else { throw EvalFailure.unavailable }
        let value = EvalKeys()
        try save(.keys,value.storage)
        return value
    }

    #if DIVE_FLIGHT
    private static func query(_ item: Item) throws -> [String: Any] {
        guard let group = Bundle.main.object(forInfoDictionaryKey:"DivePrivateGroup") as? String,
              !group.isEmpty else { throw EvalFailure.unavailable }
        return [kSecClass as String:kSecClassGenericPassword,
                kSecAttrAccessGroup as String:group,
                kSecAttrService as String:"dev.navan.mobiledive.eval.v1",
                kSecAttrSynchronizable as String:false,
                kSecAttrAccount as String:item.rawValue]
    }

    static let device = EvalVault(read: { item in
        var q = try query(item)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let rc = SecItemCopyMatching(q as CFDictionary,&result)
        if rc == errSecItemNotFound { return nil }
        guard rc == errSecSuccess, let value = result as? Data else { throw EvalFailure.unavailable }
        return value
    }, save: { item, bytes in
        let q = try query(item)
        let fields: [String:Any] = [kSecValueData as String:bytes,
            kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let rc = SecItemAdd(q.merging(fields) { _,new in new } as CFDictionary,nil)
        if rc == errSecDuplicateItem, item == .bearer,
           SecItemUpdate(q as CFDictionary,fields as CFDictionary) == errSecSuccess { return }
        guard rc == errSecSuccess else { throw EvalFailure.unavailable }
    }, removeToken: {
        let rc = SecItemDelete(try query(.bearer) as CFDictionary)
        guard rc == errSecSuccess || rc == errSecItemNotFound else { throw EvalFailure.unavailable }
    })
    #endif
}

/// Read-only ciphertext and separate transfer markers. Only owner deletion
/// removes a run. No sweep or recovery upload, even after process termination.
struct EvalStore {
    let root: URL
    private let fm = FileManager.default
    private func path(_ id: UUID, _ suffix: String = "sealed") -> URL {
        root.appendingPathComponent(id.uuidString + "." + suffix)
    }
    func list() throws -> [UUID] {
        guard fm.fileExists(atPath:root.path) else { return [] }
        return try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)
            .filter { $0.pathExtension == "sealed" }
            .compactMap { UUID(uuidString:$0.deletingPathExtension().lastPathComponent) }
            .sorted { $0.uuidString < $1.uuidString }
    }
    private func size(_ file: URL, unlimited: Bool = false) throws -> Int {
        let values = try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let count = values.fileSize, count >= 1,
              unlimited || count <= EvalLimits.session else { throw EvalFailure.invalid }
        return count
    }
    func load(_ id: UUID) throws -> Data {
        let file = path(id)
        let unlimited = fm.fileExists(atPath: path(id, "unlimited").path)
        let count = try size(file, unlimited: unlimited)
        if unlimited {
            let bytes = try Data(contentsOf: file)
            guard bytes.count == count else { throw EvalFailure.invalid }
            return bytes
        }
        let reader = try FileHandle(forReadingFrom:file)
        defer { try? reader.close() }
        guard let bytes = try reader.read(upToCount:EvalLimits.session+1),bytes.count == count else {
            throw EvalFailure.invalid
        }
        return bytes
    }
    private func insert(_ data: Data, at target: URL) throws {
        var directory = root
        #if os(iOS)
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        guard try directory.resourceValues(forKeys:[.isExcludedFromBackupKey]).isExcludedFromBackup == true
            else { throw EvalFailure.unavailable }
        #else
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        #endif
        let staging = directory.appendingPathComponent(UUID().uuidString + ".partial")
        defer { try? fm.removeItem(at:staging) }
        #if os(iOS)
        try data.write(to:staging,options:[.withoutOverwriting,.completeFileProtection])
        #else
        try data.write(to:staging,options:.withoutOverwriting)
        #endif
        try fm.moveItem(at:staging,to:target)
    }
    func store(_ run: EvalTrace, keys: EvalKeys) throws {
        let sealed = try keys.seal(run)
        if run.schema == EvalSkydive.schema {
            try insert(sealed, at: path(run.run))
            if !fm.fileExists(atPath: path(run.run, "unlimited").path) {
                try insert(Data([1]), at: path(run.run, "unlimited"))
            }
            return
        }
        let runs = try list()
        guard runs.count < EvalLimits.runs,
              try runs.reduce(0, {
                  let u = fm.fileExists(atPath: path($1, "unlimited").path)
                  return try $0 + (u ? 0 : size(path($1)))
              }) <= EvalLimits.session - sealed.count
        else { throw EvalFailure.full }
        try insert(sealed,at:path(run.run))
    }
    enum State { case local, uncertain, uploaded }
    func state(_ id: UUID) -> State {
        if fm.fileExists(atPath:path(id,"sent").path) { return .uploaded }
        return fm.fileExists(atPath:path(id,"started").path) ? .uncertain : .local
    }
    func mark(_ id: UUID, complete: Bool) throws {
        let target = path(id, complete ? "sent" : "started")
        if fm.fileExists(atPath: target.path) { return }
        try insert(Data([1]), at: target)
    }
    func delete(_ id: UUID) throws {
        try fm.removeItem(at:path(id))
        for name in ["started","sent","unlimited"] where fm.fileExists(atPath:path(id,name).path) {
            try fm.removeItem(at:path(id,name))
        }
    }
}

extension SkydiveRecorder {
    func finish(reason: String, saveTo store: EvalStore, vault: EvalVault) async -> EvalTrace? {
        await finish(reason: reason) { trace in
            try store.store(trace, keys: vault.keys(create: true))
        }
    }
}
