import Foundation
import CryptoKit

private func check(_ flag: Bool, line: Int = #line) {
    if !flag { fatalError("Evaluation check failed at line \(line)") }
}
private func rejects(_ work: () throws -> Void, line: Int = #line) {
    do { try work(); fatalError("Expected refusal at \(line)") } catch {}
}

private final class MockReceiver {
    let id = UUID().uuidString.lowercased()
    enum Fault { case none, lostCreate, timedOutPUT, conflict, partial, wrongDigest, offline, tooSmall, wait }
    var fault: Fault = .none
    var creates = 0, puts = 0, seals = 0
    var saved = [Int:Data]()
    var sealed = false
    var digest = ""
    var transport: EvalUpload { EvalUpload { try await self.receive($0) } }
    func receive(_ r: URLRequest) async throws -> EvalUpload.Response {
        let url = r.url!, bytes = r.httpBody!
        check(EvalUpload.allowed(url))
        check(r.value(forHTTPHeaderField:"Authorization") == "Bearer mock-only")
        func response(_ status: Int, _ obj: [String:Any] = [:]) throws -> EvalUpload.Response {
            .init(status:status,data:try JSONSerialization.data(withJSONObject:obj))
        }
        if url.lastPathComponent == "sessions" {
            creates += 1
            check(r.httpMethod == "POST")
            let meta = try JSONSerialization.jsonObject(with:bytes) as! [String:[String:Any]]
            check(meta.count == 1 && meta["meta"]!.count == 4)
            check(meta["meta"]!["source"] as? String == "builtin_grid_v1" && meta["meta"]!["training_allowed"] as? Bool == false)
            if fault == .lostCreate { throw URLError(.timedOut) }
            if fault == .wait { try await Task.sleep(for:.seconds(3)) }
            return try response(201,["session_id":id,"limits":["max_chunk_bytes":EvalLimits.chunk,
                                                             "max_session_bytes": fault == .tooSmall ? 1 : EvalLimits.session]])
        }
        check(url.path.hasPrefix("/v1/eval/sessions/\(id)/"))
        if url.lastPathComponent == "seal" {
            seals += 1
            check(r.httpMethod == "POST")
            guard !saved.isEmpty, saved.keys.sorted() == Array(0..<saved.count) else { return try response(409) }
            if fault == .partial { return try response(409) }
            sealed = true
            digest = EvalLimits.hash((0..<saved.count).reduce(into:Data()) { $0.append(saved[$1]!) })
            return try response(200,["state":"sealed","session_id":id,"payload_sha256":fault == .wrongDigest ? "wrong" : digest])
        }
        puts += 1
        check(r.httpMethod == "PUT" && bytes.count <= EvalLimits.chunk)
        check(r.value(forHTTPHeaderField:"X-Chunk-SHA256") == EvalLimits.hash(bytes))
        let index = Int(url.lastPathComponent)!
        if sealed || fault == .conflict { return try response(409) }
        if fault == .offline { return try response(503) }
        if let old = saved[index], old != bytes { return try response(409) }
        saved[index] = bytes
        if fault == .timedOutPUT && puts == 1 { throw URLError(.networkConnectionLost) }
        return try response(200)
    }
}

@main private struct EvalChecks {
    static func crypto(_ trace: EvalTrace, _ keys: EvalKeys, _ store: EvalStore) throws {
        // RFC 8439 section 2.8.2. Public known-answer vector.
        let message = "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it."
        let nonce = try ChaChaPoly.Nonce(data:Data([7,0,0,0]+Array(0x40...0x47)))
        let box = try ChaChaPoly.seal(Data(message.utf8),using:SymmetricKey(data:Data(0x80...0x9f)),
            nonce:nonce,authenticating:Data([0x50,0x51,0x52,0x53]+Array(0xc0...0xc7)))
        check(box.tag.map { String(format:"%02x",$0) }.joined() == "1ae10b594f09e26a7e902ecbd0600691")
        check(EvalLimits.hash(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let bytes = try keys.seal(trace)
        check(try EvalKeys(stored:keys.storage).open(bytes,run:trace.run) == trace)
        rejects { _ = try keys.open(bytes,run:UUID()) }
        rejects { _ = try EvalKeys().open(bytes,run:trace.run) }
        for pos in [0,32,bytes.count-1] {
            var bad = bytes; bad[pos] ^= 1
            rejects { _ = try keys.open(bad,run:trace.run) }
        }
        rejects { _ = try keys.open(bytes.dropLast(),run:trace.run) }
        let json = String(decoding:try JSONEncoder().encode(trace),as:UTF8.self)
        for (from,to) in [("builtin_grid_v1","untrusted"),("approved","denied"),("false","true"),
                          ("\"basis\":2","\"basis\":6"),("\"seq\":4","\"seq\":3"),("moved","uncertain"),
                          ("\"revision\":1","\"revision\":2"),("move_right_once","unapproved")] {
            let invalid = try JSONDecoder().decode(EvalTrace.self,from:Data(json.replacingOccurrences(of:from,with:to).utf8))
            check(invalid != trace)
            rejects { try store.store(invalid,keys:keys) }
        }
        check(!FileManager.default.fileExists(atPath:store.root.path))
        print("PASS RFC 8439, SHA-256, authenticated HPKE, wrong key/ID, tamper, truncation, provenance and causal validation")
    }

    static func transport() async throws {
        let base = "https://dive-eval.darkfactoryinc.com/v1/eval/sessions"
        for url in [base+"?x",base+"#x",base+"/../x",base+"/other",base.replacingOccurrences(of:"https",with:"http"),
                    base.replacingOccurrences(of:".com",with:".com.invalid"),base.replacingOccurrences(of:"//",with:"//a@")] {
            check(!EvalUpload.allowed(URL(string:url)!))
        }
        let bytes = Data(repeating:0x42,count:EvalLimits.chunk+5)
        let server = MockReceiver()
        server.fault = .timedOutPUT
        let digest = try await server.transport.transfer(bytes,token:"mock-only")
        check(server.sealed && server.creates == 1 && server.puts == 3 && server.saved.count == 2 && digest == EvalLimits.hash(bytes))
        func put(_ index: Int, _ data: Data) async throws -> Int {
            var r = URLRequest(url:URL(string:base+"/\(server.id)/chunks/\(index)")!)
            r.httpBody = data; r.httpMethod = "PUT"
            r.setValue("Bearer mock-only",forHTTPHeaderField:"Authorization")
            r.setValue(EvalLimits.hash(data),forHTTPHeaderField:"X-Chunk-SHA256")
            return try await server.receive(r).status
        }
        check(try await put(2,Data([3])) == 409)
        let conflict = MockReceiver()
        conflict.fault = .partial
        do { _ = try await conflict.transport.transfer(bytes,token:"mock-only"); check(false) } catch {}
        check(!conflict.sealed)
        var change = URLRequest(url:URL(string:base+"/\(conflict.id)/chunks/1")!)
        change.httpMethod = "PUT"; change.httpBody = Data([1])
        change.setValue("Bearer mock-only",forHTTPHeaderField:"Authorization")
        change.setValue(EvalLimits.hash(Data([1])),forHTTPHeaderField:"X-Chunk-SHA256")
        check(try await conflict.receive(change).status == 409 && conflict.saved[1] == bytes.suffix(5))
        for fault in [MockReceiver.Fault.lostCreate,.conflict,.wrongDigest,.offline,.tooSmall] {
            let mock = MockReceiver(); mock.fault = fault
            do { _ = try await mock.transport.transfer(bytes.prefix(10),token:"mock-only"); check(false) } catch {}
            check(mock.creates == 1 && mock.puts == (fault == .offline ? 3 : [.lostCreate,.tooSmall].contains(fault) ? 0 : 1))
        }
        let spy = MockReceiver()
        do { _ = try await spy.transport.transfer(Data(count:EvalLimits.session+1),token:"mock-only"); check(false) } catch {}
        check(spy.creates == 0 && !EvalUpload.validToken("a\nb"))
        print("PASS host refusal, 4 MiB split, 64 MiB ceiling, lost create, bounded identical retry, conflict, partial seal, full digest, immutable seal")
    }

    @MainActor static func main() async throws {
        let store = EvalStore(root:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("sealed"))
        var fixture = EvalTrace.Fixture()
        let trace = try fixture.finish()
        rejects { _ = try fixture.finish() }
        let keys = EvalKeys()
        try crypto(trace,keys,store)
        var items = [EvalVault.Item:Data](), reads = 0
        let vault = EvalVault(read:{ reads += 1; return items[$0] },save:{ items[$0] = $1 },removeToken:{ items[.bearer] = nil })
        let spy = MockReceiver()
        func page() -> EvalSession { EvalSession(store:store,vault:vault,upload:spy.transport) }
        let app = page()
        app.start(consented:true); app.finish(); app.review(trace.run); app.saveToken("mock-only")
        await app.send(confirmed:true)
        check(reads == 0 && items.isEmpty && spy.creates == 0 && app.draft == nil)
        app.enable(true); app.start(consented:false); check(app.draft == nil)
        app.start(consented:true); check(app.draft != nil); app.stop(); app.finish()
        app.start(consented:true); app.enable(false); app.finish()
        check(!FileManager.default.fileExists(atPath:store.root.path))
        app.enable(true); app.start(consented:true); app.finish()
        let id = app.runs[0], original = try store.load(id)
        check(original.range(of:Data("builtin_grid".utf8)) == nil)
        app.review(id); await app.send(confirmed:true)
        check(app.reviewed?.events.count == 9 && spy.creates == 0)
        rejects { try store.store(app.reviewed!,keys:try vault.keys(create:false)) }
        app.saveToken("mock-only"); app.stop(); await app.send(confirmed:true)
        app.review(id); await app.send(confirmed:false); check(spy.creates == 0)
        await app.send(confirmed:true)
        check(spy.creates == 1 && spy.saved[0] == original && app.state == .uploaded)
        check(try store.load(id) == original)
        app.enable(false)
        let resumed = page()
        check(!resumed.enabled && resumed.reviewed == nil)
        resumed.enable(true); resumed.review(id); await resumed.send(confirmed:true)
        check(spy.creates == 1 && resumed.state == .uploaded)
        resumed.delete(id,confirmed:false); check(try store.load(id) == original)
        resumed.delete(id,confirmed:true); check(try store.list().isEmpty)
        resumed.start(consented:true); resumed.finish()
        let interrupted = resumed.runs[0]
        resumed.review(interrupted); spy.fault = .wait
        let pending = Task { await resumed.send(confirmed:true) }
        while !resumed.busy { await Task.yield() }
        resumed.enable(false); await pending.value
        let before = spy.creates
        let next = page(); next.enable(true); next.review(interrupted); await next.send(confirmed:true)
        check(next.state == .uncertain && spy.creates == before)
        next.removeToken(); check(items[.keys] != nil && items[.bearer] == nil)
        let path = store.root.appendingPathComponent(interrupted.uuidString+".sealed")
        try Data([0]).write(to:path); next.review(interrupted); check(next.reviewed == nil)
        let file = try FileHandle(forWritingTo:path)
        try file.truncate(atOffset:UInt64(EvalLimits.session))
        rejects { try store.store(trace,keys:keys) }
        try file.truncate(atOffset:UInt64(EvalLimits.session+1)); try file.close()
        rejects { _ = try store.load(interrupted) }
        next.delete(interrupted,confirmed:true); check(try store.list().isEmpty)
        print("PASS off and denied, RAM discard, grid run, verified offline review, missing token, confirmation, cancel/restart, no replay, full spool and manual delete")
        try await transport()
    }
}
