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
    var expectsBoard = false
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
            check(meta["meta"]!["source"] as? String == (expectsBoard ? "owned_board_v1" : "builtin_grid_v1"))
            check(meta["meta"]!["schema"] as? Int == (expectsBoard ? 2 : 1))
            check(meta["meta"]!["training_allowed"] as? Bool == false && meta["meta"]!["purpose"] as? String == "eval")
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

    private final class RuleDouble: EvalBoardPolicy {
        var provenance = EvalIndependence.rule
        func suggestion(for board: EvalBoard) -> EvalBoard.Direction? { EvalLocalRule().suggestion(for:board) }
    }
    @MainActor static func live(_ store: EvalStore) async throws {
        let spy = MockReceiver()
        spy.expectsBoard = true
        var items = [EvalVault.Item:Data](), reads = 0
        let vault = EvalVault(read:{ reads += 1; return items[$0] },save:{ items[$0] = $1 },removeToken:{})
        func page() -> EvalSession { EvalSession(store:store,vault:vault,upload:spy.transport) }
        let page1 = page()
        check(page1.requestLive() == nil && reads == 0)
        page1.enable(true)
        let denied = page1.requestLive()!
        page1.startLive(denied,consented:false)
        page1.startLive(denied,consented:true)
        check(page1.live == nil)
        page1.startLive(page1.requestLive()!,consented:true,source:"external")
        check(!page1.enabled && page1.live == nil)
        page1.enable(true)
        let policy = RuleDouble()
        let revoked = page1.requestLive()!
        page1.startLive(revoked,consented:true,policy:policy)
        policy.provenance = "unauthorized"
        page1.perform(.target(4),run:revoked,revision:1)
        check(!page1.enabled && page1.live == nil)
        for loss in [EvalEligibility(active:false,unlocked:true,idle:true,requestPending:false),
                     .init(active:true,unlocked:false,idle:true,requestPending:false),
                     .init(active:true,unlocked:true,idle:false,requestPending:false),
                     .init(active:true,unlocked:true,idle:true,requestPending:true)] {
            check(!loss.allowed)
            page1.enable(true)
            let pending = page1.requestLive()!
            page1.enable(false)
            page1.enable(true)
            page1.startLive(pending,consented:true)
            check(page1.live == nil)
            let id = page1.requestLive()!
            page1.startLive(id,consented:true)
            page1.perform(.target(5),run:id,revision:1)
            check(page1.live?.steps == 1)
            page1.enforce(loss)
            check(!page1.enabled && page1.live == nil)
            page1.perform(.follow,run:id,revision:2)
            page1.finishLive(run:id,revision:2)
            check(page1.runs.isEmpty)
            page1.enable(true)
            let fresh = page1.requestLive()!
            page1.startLive(fresh,consented:true)
            page1.expire(id)
            page1.perform(.target(7),run:id,revision:1)
            check(page1.live?.id == fresh && page1.live?.steps == 0)
            page1.stop()
            page1.startLive(fresh,consented:true)
            check(page1.live == nil)
        }
        var t: UInt64 = 100
        let expired = page1.requestLive()!
        page1.startLive(expired,consented:true,clock:{t})
        t += EvalLive.lifetime + 1
        page1.perform(.move(.up),run:expired,revision:1)
        check(page1.live == nil && items.isEmpty)
        check(try store.list().isEmpty)
        print("PASS board off, denied/reused consent, origin refusal, eligibility loss, lock, background, call/reconnect, pending intent, discard, timeout and late callbacks")

        page1.enable(true)
        let id = page1.requestLive()!
        page1.startLive(id,consented:true,clock:{ t += 1_000; return t })
        page1.start(consented:true)
        check(page1.draft == nil && page1.requestLive() == nil)
        page1.perform(.move(.left),run:id,revision:1)
        page1.perform(.move(.right),run:id,revision:1)
        page1.finishLive(run:id,revision:1)
        check(page1.live?.steps == 1 && page1.live?.board.marker == 0)
        page1.perform(.target(11),run:id,revision:2)
        check(page1.live?.suggestion == .right)
        page1.perform(.follow,run:id,revision:3)
        page1.perform(.move(.down),run:id,revision:4)
        let observed = page1.live!.frame
        check(page1.live?.board.marker == 5 && observed.pixels == EvalBoard(marker:5,goal:11).raster())
        page1.finishLive(run:id,revision:5)
        check(page1.live == nil && page1.runs == [id])
        page1.enable(false)
        let origin = page()
        origin.enable(true)
        origin.saveToken("mock-only")
        await origin.send(confirmed:true)
        check(spy.creates == 0)
        origin.review(id)
        guard let trace = origin.reviewed else { throw EvalFailure.invalid }
        let ciphertext = try store.load(id)
        check(trace.blobs.last == observed && trace.events.count == 29 && trace.schema == 2)
        check(trace.events[8].result == "unchanged" && trace.events[14].result == "changed")
        check(trace.events[16].action == "follow" && trace.events[16].basis == 13)
        check(trace.events[17].action == "move right" && trace.events[18].result == "accepted")
        check(trace.events[20].basis == 19 && trace.events[20].result == "changed")
        check(trace.events[27].uptime_ns - trace.events[0].uptime_ns == 27_000)
        let keys = try vault.keys(create:false)
        rejects { _ = try EvalKeys().open(ciphertext,run:id) }
        var broken = ciphertext; broken[60] ^= 1
        rejects { _ = try keys.open(broken,run:id) }
        let json = String(decoding:try JSONEncoder().encode(trace),as:UTF8.self)
        for (old,new) in [("owned_board_v1","provider"),("horizontal_first_v1","external"),("false","true"),
                          ("target 11","target 99"),("move down","move left"),("unchanged","changed"),
                          ("\"basis\":13","\"basis\":2"),("right","up"),("accepted","pending"),
                          (observed.sha256,"invalid")] {
            let invalid = try JSONDecoder().decode(EvalTrace.self,from:Data(json.replacingOccurrences(of:old,with:new).utf8))
            check(invalid != trace)
            rejects { _ = try keys.seal(invalid) }
        }
        await origin.send(confirmed:false)
        check(spy.creates == 0)
        spy.fault = .timedOutPUT
        await origin.send(confirmed:true)
        await origin.send(confirmed:true)
        check(origin.state == .uploaded && spy.creates == 1 && spy.seals == 1 && spy.puts == 2)
        check(spy.saved[0] == ciphertext && spy.digest == EvalLimits.hash(ciphertext))
        origin.delete(id,confirmed:true)
        check(try store.list().isEmpty && spy.saved[0] == ciphertext)
        var maxRun = try EvalLive(id:UUID(),source:EvalIndependence.board,policy:EvalLocalRule(),clock:{100})
        for n in 0..<EvalLive.limit { try maxRun.accept(.target(n % 12)) }
        rejects { try maxRun.accept(.target(2)) }
        let full = try maxRun.finish()
        check(try keys.open(keys.seal(full),run:full.run) == full)
        print("PASS board human and rule paths, stale revision, unchanged/changed frames, 29 events, origin replay, tamper/wrong recipient, review, mock retry and seal, local deletion, 128-step bound")
    }

    @MainActor static func exports(_ store: EvalStore) throws {
        var items = [EvalVault.Item:Data]()
        let vault = EvalVault(read:{ items[$0] },save:{ items[$0] = $1 },removeToken:{ check(false) })
        let spy = MockReceiver()
        let session = EvalSession(store:store,vault:vault,upload:spy.transport)
        let key = Curve25519.KeyAgreement.PrivateKey()
        let other = Curve25519.KeyAgreement.PrivateKey()
        let mac = EvalRecipient(key:key.publicKey)
        let wrong = EvalRecipient(key:other.publicKey)
        rejects { try session.prepareExport(run:UUID(),code:mac.code) }
        session.enable(true)
        session.start(consented:true)
        session.finish()
        let grid = session.runs[0]
        let original = try store.load(grid)
        rejects { try session.prepareExport(run:grid,code:mac.code) }
        session.review(grid)
        let legacy = session.reviewed!
        let before = items
        func prepare(_ id: UUID) throws -> UUID {
            try session.prepareExport(run:id,code:mac.code)
            return session.exportRequest!.id
        }
        for invalid in ["", "unverified", mac.code+"!", "dive1-"+Data(count:32).base64EncodedString()] {
            rejects { try session.prepareExport(run:grid,code:invalid) }
            check(session.exportRequest == nil)
        }
        let denied = try prepare(grid)
        rejects { _ = try session.export(denied,confirmedFingerprint:nil) }
        rejects { _ = try session.export(denied,confirmedFingerprint:mac.fingerprint) }
        let unknown = try prepare(grid)
        rejects { _ = try session.export(unknown,confirmedFingerprint:wrong.fingerprint) }
        let stale = try prepare(grid)
        session.enable(false)
        session.enable(true)
        session.review(grid)
        rejects { _ = try session.export(stale,confirmedFingerprint:mac.fingerprint) }
        let first = try prepare(grid)
        let copy = try session.export(first,confirmedFingerprint:mac.fingerprint)
        rejects { _ = try session.export(first,confirmedFingerprint:mac.fingerprint) }
        check(try EvalExport.open(copy,key:key) == legacy)
        check(try store.load(grid) == original && items == before && spy.creates == 0)
        session.stop()
        let id = session.requestLive()!
        session.startLive(id,consented:true)
        session.perform(.target(11),run:id,revision:1)
        session.perform(.follow,run:id,revision:2)
        session.perform(.move(.down),run:id,revision:3)
        session.finishLive(run:id,revision:4)
        session.review(id)
        let live = session.reviewed!
        rejects { try session.prepareExport(run:grid,code:mac.code) }
        let request = try prepare(id)
        let file = try session.export(request,confirmedFingerprint:mac.fingerprint)
        let again = try prepare(id)
        let second = try session.export(again,confirmedFingerprint:mac.fingerprint)
        check(file != second && EvalExport.fingerprint(file) != EvalExport.fingerprint(second))
        check(try EvalExport.open(file,key:key) == live)
        check(try EvalExport.open(second,key:key) == live)
        for text in [live.run.uuidString,live.source,"target 11","advice","training_allowed","move down"] {
            check(file.range(of:Data(text.utf8)) == nil)
        }
        for secret in [key.rawRepresentation,before[.keys]!,live.blobs[0].pixels] {
            check(file.range(of:secret) == nil)
        }
        rejects { _ = try EvalExport.open(file,key:other) }
        rejects { _ = try EvalExport.open(original,key:key) }
        rejects { _ = try EvalExport.open(file.dropLast(),key:key) }
        rejects { _ = try EvalExport.open(file + Data([1]),key:key) }
        rejects { _ = try EvalExport.open(Data(count:EvalExport.limit+1),key:key) }
        for offset in [0,25,66,file.count-1] {
            var corrupt = file
            corrupt[offset] ^= 1
            rejects { _ = try EvalExport.open(corrupt,key:key) }
        }
        let url = store.root.appendingPathComponent("synthetic.dive")
        try file.write(to:url)
        defer { try? FileManager.default.removeItem(at:url) }
        rejects { try EvalReplay.replay(url,key:key,verify:{ _ in false },display:{ _ in check(false); return nil }) }
        var pages = [String]()
        try EvalReplay.replay(url,key:key,verify:{ $0 == EvalExport.fingerprint(file) }) { page in
            pages.append(page)
            return pages.count == 2 ? "p" : "n"
        }
        check(pages.count == 6 && pages[0] == pages[2] && pages[0].contains("target D3"))
        check(pages[3].contains("follow") && pages[4].contains("move down"))
        check(pages[5].contains("2    .   o") && pages[5].contains("[.]") && pages[5].contains("changed"))
        let replaced = try prepare(id)
        let path = store.root.appendingPathComponent(id.uuidString+".sealed")
        try original.write(to:path,options:.atomic)
        rejects { _ = try session.export(replaced,confirmedFingerprint:mac.fingerprint) }
        check(items == before && spy.creates == 0)
        session.delete(id,confirmed:true)
        session.review(grid)
        check(session.reviewed == legacy)
        session.delete(grid,confirmed:true)
        print("PASS Mac export review, single consent, cancellation, wrong recipient/key, tamper, bounded encrypted-only v1/v2, offline replay, unchanged vault and zero receiver traffic")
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
        try exports(store)
        try await live(store)
        try await transport()
    }
}
