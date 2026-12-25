import Foundation
import CoreGraphics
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
    var expectsSkydive = false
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
            let expectedSource = expectsSkydive ? "skydive_live_v1" : (expectsBoard ? "owned_board_v1" : "builtin_grid_v1")
            let expectedSchema = expectsSkydive ? 3 : (expectsBoard ? 2 : 1)
            let expectedPurpose = expectsSkydive ? "finetune" : "eval"
            check(meta["meta"]!["source"] as? String == expectedSource)
            check(meta["meta"]!["schema"] as? Int == expectedSchema)
            check(meta["meta"]!["training_allowed"] as? Bool == expectsSkydive && meta["meta"]!["purpose"] as? String == expectedPurpose)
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
        try await skydiveLive(store)
        try await transport()
    }

    static func sampleImage(width: Int, height: Int, shade: CGFloat) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red: shade, green: 0.3, blue: 1.0 - shade, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    @MainActor static func skydiveLive(_ store: EvalStore) async throws {
        var t: UInt64 = 1_000_000_000
        let recorder = SkydiveRecorder { t += 500_000; return t }

        // Default off: begin refuses unless explicitly armed with consent.
        check(!recorder.armed && !recorder.active)
        check(!recorder.begin(width: 1068, height: 1536, pad: true, folds: false, deviceName: "iPad"))
        recorder.arm(consented: false, includeAudio: true)
        check(!recorder.armed)
        check(!recorder.begin(width: 1068, height: 1536, pad: true, folds: false, deviceName: "iPad"))

        // Arm with consent and start a live Skydive session with system instructions.
        recorder.arm(consented: true, includeAudio: true)
        check(recorder.armed && recorder.includeAudio)
        check(recorder.begin(width: 1068, height: 1536, pad: true, folds: false, deviceName: "iPad",
                             instructions: "You are Mobile Dive test prompt.", earlier: "{\"step\":1}"))
        check(recorder.active)

        // Feed 48 kHz mono Int16 PCM audio (48000 samples = 1.0s -> 16000 samples at 16 kHz = 32000 bytes).
        let halfSec48k = [Int16](repeating: 1200, count: 24_000).withUnsafeBytes { Data($0) }
        recorder.appendAudio(halfSec48k)

        // Record Frame 1 at t=1.0s.
        let img1 = sampleImage(width: 1068, height: 1536, shade: 0.2)
        recorder.recordFrame(img1, area: CGRect(x: 0, y: 0, width: 1, height: 1), capturedAt: 10.0, reason: "sent", force: true)
        // Passive frame arriving only 100ms later is throttled...
        t += 100_000_000
        let img1b = sampleImage(width: 1068, height: 1536, shade: 0.4)
        recorder.recordFrame(img1b, area: CGRect(x: 0, y: 0, width: 1, height: 1), capturedAt: 10.1, reason: "sent", force: false)
        check(recorder.frameCount == 1)
        // ...but an explicit pre_action flush with force=true captures that exact frame immediately!
        recorder.recordFrame(img1b, area: CGRect(x: 0, y: 0, width: 1, height: 1), capturedAt: 10.1, reason: "pre_action", force: true)
        check(recorder.frameCount == 2)
        // A repeated pre_action flush with the same capturedAt does NOT create a duplicate frame.
        recorder.recordFrame(img1b, area: CGRect(x: 0, y: 0, width: 1, height: 1), capturedAt: 10.1, reason: "pre_action", force: true)
        check(recorder.frameCount == 2)

        t += 400_000_000
        recorder.record(kind: "user_text", payload: "Open Calculator and multiply 47 by 29")
        recorder.record(kind: "proposed", action: "computer.text", result: "cmd-1",
                        payload: "{\"batch_id\":1,\"batch_index\":0,\"batch_size\":1,\"command\":{\"text\":\"[[skydive:open:Calculator]]\",\"type\":\"computer.text\"},\"command_id\":\"cmd-1\"}")
        recorder.record(kind: "dispatched", action: "open(Calculator)", result: "cmd-1",
                        payload: "{\"app\":\"Calculator\",\"type\":\"open\"}")
        recorder.record(kind: "receipt", action: "computer.text", result: "succeeded",
                        payload: "{\"command_id\":\"cmd-1\",\"elapsed_s\":0.25}")
        recorder.record(kind: "view", payload: "{\"after\":10.4,\"view_rev\":2}")

        // Simulate a 300ms audio gap + TTS speaking echo on the next turn.
        t += 300_000_000
        recorder.setTTSSpeaking(true)
        recorder.appendAudio(halfSec48k)
        let img2 = sampleImage(width: 1068, height: 1536, shade: 0.8)
        recorder.recordFrame(img2, area: CGRect(x: 0, y: 0, width: 1, height: 1), capturedAt: 10.8, reason: "after_action", force: true)
        t += 200_000_000
        recorder.record(kind: "proposed", action: "computer.click", result: "cmd-2",
                        payload: "{\"batch_id\":2,\"batch_index\":0,\"batch_size\":2,\"command\":{\"type\":\"computer.click\",\"x\":540,\"y\":780},\"command_id\":\"cmd-2\"}")
        recorder.record(kind: "dispatched", action: "tap(0.506,0.508)", result: "cmd-2",
                        payload: "{\"type\":\"tap\",\"x\":0.506,\"y\":0.508}")
        recorder.record(kind: "receipt", action: "computer.click", result: "succeeded",
                        payload: "{\"command_id\":\"cmd-2\",\"elapsed_s\":0.42}")
        recorder.record(kind: "confirm_ask", action: "computer.confirm", result: "cmd-3", payload: "Send message?")
        recorder.record(kind: "confirm_reply", action: "computer.confirm", result: "allow", payload: "cmd-3")
        recorder.record(kind: "model_reply", action: "computer.ink#2", result: "answer", payload: "47 times 29 is 1,363.")
        recorder.setTTSSpeaking(false)

        // Stop audio synchronously and verify late audio is ignored.
        recorder.stopAudio()
        recorder.appendAudio(halfSec48k)

        var items = [EvalVault.Item: Data]()
        let vault = EvalVault(read: { items[$0] }, save: { items[$0] = $1 }, removeToken: { items[.bearer] = nil })
        let saved = await recorder.finish(reason: "stopped", saveTo: store, vault: vault)
        guard let trace = saved else { fatalError("Expected saved Skydive trace") }

        // Automatically disarms after finish.
        check(!recorder.armed && !recorder.active)
        check(trace.schema == 3 && trace.source == "skydive_live_v1" && trace.purpose == "finetune" && trace.training_allowed)
        check(trace.blobs.count == 3)
        check(trace.blobs[0].width! <= EvalSkydive.maxFrameEdge && trace.blobs[0].height! <= EvalSkydive.maxFrameEdge)
        check(EvalSkydive.validJPEG(trace.blobs[0].pixels) && EvalSkydive.validJPEG(trace.blobs[2].pixels))
        check(trace.audio_pcm16_16k?.count == 32_000)

        // Verify encrypted store readback, wrong-key/tamper rejection, and mock upload.
        let spy = MockReceiver()
        spy.expectsSkydive = true
        let session = EvalSession(store: store, vault: vault, upload: spy.transport)
        session.enable(true)
        check(session.runs.contains(trace.run))
        session.review(trace.run)
        check(session.reviewed == trace)
        let sealedBytes = try store.load(trace.run)
        rejects { _ = try EvalKeys().open(sealedBytes, run: trace.run) }
        var corrupt = sealedBytes; corrupt[48] ^= 1
        rejects { _ = try vault.keys(create: false).open(corrupt, run: trace.run) }

        session.saveToken("mock-only")
        await session.send(confirmed: true)
        check(session.state == .uploaded && spy.creates == 1 && spy.seals == 1)
        // Schema 3 uploads plain canonical JSON directly over HTTPS+Bearer (no device-key encryption).
        let uploadedBytes = (0..<spy.saved.count).reduce(into: Data()) { $0.append(spy.saved[$1]!) }
        check(uploadedBytes.first == UInt8(ascii: "{"))
        check(try EvalExport.openJSON(uploadedBytes) == trace)
        check(spy.digest == EvalLimits.hash(uploadedBytes) && session.uploadDigest == spy.digest)

        // Direct plain JSON export (no recipient key or fingerprint) + non-interactive unpackJSON.
        let directJSON = try session.exportJSON(run: trace.run)
        check(directJSON == uploadedBytes)
        let jsonURL = store.root.appendingPathComponent("skydive.json")
        try directJSON.write(to: jsonURL)
        defer { try? FileManager.default.removeItem(at: jsonURL) }
        let jsonUnpackDir = store.root.appendingPathComponent("unpacked-json", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: jsonUnpackDir) }
        let jsonUnpackedCount = try EvalReplay.unpackJSON(jsonURL, to: jsonUnpackDir)
        check(jsonUnpackedCount == 3)
        check(try Data(contentsOf: jsonUnpackDir.appendingPathComponent("frames/frame_0001.jpg")) == trace.blobs[0].pixels)
        check(FileManager.default.fileExists(atPath: jsonUnpackDir.appendingPathComponent("trajectory.jsonl").path))

        // Export to Mac via HPKE .dive still works too, replay, and unpack into Gemma dataset directory.
        let macKey = Curve25519.KeyAgreement.PrivateKey()
        let macRecipient = EvalRecipient(key: macKey.publicKey)
        try session.prepareExport(run: trace.run, code: macRecipient.code)
        let reqID = session.exportRequest!.id
        let diveBytes = try session.export(reqID, confirmedFingerprint: macRecipient.fingerprint)
        let diveURL = store.root.appendingPathComponent("skydive.dive")
        try diveBytes.write(to: diveURL)
        defer { try? FileManager.default.removeItem(at: diveURL) }

        var replayPages = [String]()
        try EvalReplay.replay(diveURL, key: macKey, verify: { $0 == EvalExport.fingerprint(diveBytes) }) { page in
            replayPages.append(page)
            return "n"
        }
        check(replayPages.count == 3 && replayPages[0].contains("Skydive live session") && replayPages[2].contains("computer.click"))

        let unpackDir = store.root.appendingPathComponent("unpacked-gemma", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: unpackDir) }
        let unpackedCount = try EvalReplay.unpack(diveURL, to: unpackDir, key: macKey,
                                                  verify: { $0 == EvalExport.fingerprint(diveBytes) })
        check(unpackedCount == 3)
        let f1 = try Data(contentsOf: unpackDir.appendingPathComponent("frames/frame_0001.jpg"))
        let f2 = try Data(contentsOf: unpackDir.appendingPathComponent("frames/frame_0002.jpg"))
        let f3 = try Data(contentsOf: unpackDir.appendingPathComponent("frames/frame_0003.jpg"))
        check(f1 == trace.blobs[0].pixels && f2 == trace.blobs[1].pixels && f3 == trace.blobs[2].pixels)
        let wav = try Data(contentsOf: unpackDir.appendingPathComponent("audio.wav"))
        check(wav.count == 44 + 32_000 && String(decoding: wav.prefix(4), as: UTF8.self) == "RIFF")
        let jsonlText = try String(contentsOf: unpackDir.appendingPathComponent("trajectory.jsonl"), encoding: .utf8)
        let jsonlLines = jsonlText.split(separator: "\n")
        check(jsonlLines.count == 3)
        let step1 = try JSONSerialization.jsonObject(with: Data(jsonlLines[1].utf8)) as! [String: Any]
        let step2 = try JSONSerialization.jsonObject(with: Data(jsonlLines[2].utf8)) as! [String: Any]
        // Frame 2 (pre_action flushed!) carries the Open Calculator action and clean (non-TTS) audio clip.
        check(step1["image"] as? String == "frames/frame_0002.jpg" && step1["next_image"] as? String == "frames/frame_0003.jpg")
        check(step1["coord_space"] as? String == "normalized_0_1" && step1["canvas_width"] as? Int == 1068)
        check((step1["user_texts"] as? [String]) == ["Open Calculator and multiply 47 by 29"])
        check((step1["actions"] as? [[String: Any]])?.first?["batch_id"] as? Int == 1)
        check(step1["audio_has_tts_echo"] as? Bool == false)
        if let clip = step1["audio_clip"] as? String {
            let clipData = try Data(contentsOf: unpackDir.appendingPathComponent(clip))
            check(clipData.count > 44 && String(decoding: clipData.prefix(4), as: UTF8.self) == "RIFF")
        } else { check(false) }
        // Frame 3 carries batch_id=2 grouped into a single turn with both the click and the model reply, plus TTS echo flag!
        check(step2["audio"] as? String == "audio.wav" && step2["audio_has_tts_echo"] as? Bool == true)
        let turns2 = step2["turns"] as? [[String: Any]] ?? []
        check(turns2.count == 1 && turns2[0]["batch_id"] as? Int == 2)
        check((turns2[0]["actions"] as? [[String: Any]])?.count == 1)
        check((turns2[0]["model_replies"] as? [[String: Any]])?.first?["text"] as? String == "47 times 29 is 1,363.")
        let traceManifest = try JSONSerialization.jsonObject(with: Data(contentsOf: unpackDir.appendingPathComponent("trace.json"))) as! [String: Any]
        check(traceManifest["system_instructions"] as? String == "You are Mobile Dive test prompt.")
        check(traceManifest["earlier_context"] as? String == "{\"step\":1}")

        // Reject tampered schema 3 traces.
        let badJSON = String(decoding: try JSONEncoder().encode(trace), as: UTF8.self)
        for (old, new) in [("skydive_live_v1", "unknown"), ("\"training_allowed\":true", "\"training_allowed\":false"),
                           (trace.blobs[0].sha256, "0000")] {
            let tampered = try JSONDecoder().decode(EvalTrace.self, from: Data(badJSON.replacingOccurrences(of: old, with: new).utf8))
            rejects { try tampered.validate() }
        }

        session.delete(trace.run, confirmed: true)
        check(try store.list().isEmpty)

        // Long sessions and high event counts have no size/time/event cap; UTF-8 payloads still truncate cleanly.
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        var now: UInt64 = 1
        func sessionRun(_ fill: (SkydiveRecorder) -> Void) async -> EvalTrace? {
            let r = SkydiveRecorder { now += 1; return now }
            r.arm(consented: true, includeAudio: false)
            check(r.begin(width: 1068, height: 1536, pad: true, folds: false, deviceName: "iPad"))
            r.recordFrame(img1, area: full, capturedAt: 1, reason: "sent", force: true)
            fill(r)
            return await r.finish(reason: "stopped")
        }
        let long = await sessionRun { r in
            now += 7_200_000_000_000 // 2 hours
            r.recordFrame(img2, area: full, capturedAt: 2, reason: "sent", force: true)
            r.record(kind: "user_text", payload: "still recording")
        }
        check(long?.blobs.count == 2 && long?.events.last?.result == "stopped")
        let busy = await sessionRun { r in
            for _ in 0..<5_000 { r.record(kind: "view") }
            r.recordFrame(img2, area: full, capturedAt: 2, reason: "sent", force: true)
        }
        check(busy?.blobs.count == 2 && (busy?.events.count ?? 0) > 5_000)
        let wide = await sessionRun { $0.record(kind: "user_text", payload: "a" + String(repeating: "\u{754C}", count: 9_000)) }
        let kept = wide?.events.first { $0.kind == .user_text }?.payload ?? ""
        check(kept.hasPrefix("a\u{754C}") && (16_000...EvalSkydive.maxPayloadBytes).contains(kept.utf8.count) && !kept.contains("\u{FFFD}"))

        // Verify automatic post-call upload + retry on failure + pending batch upload.
        if let autoTrace = wide {
            var autoItems = [EvalVault.Item: Data]()
            let autoVault = EvalVault(read: { autoItems[$0] }, save: { autoItems[$0] = $1 }, removeToken: { autoItems[.bearer] = nil })
            try store.store(autoTrace, keys: autoVault.keys(create: true))
            let autoSpy = MockReceiver()
            autoSpy.expectsSkydive = true
            // Missing token returns clear notice and keeps local copy un-uploaded.
            let noTok = await EvalSession.autoUploadSkydive(autoTrace, store: store, vault: autoVault, upload: autoSpy.transport)
            check(!noTok.uploaded && noTok.notice.contains("RECEIVER_TOKEN") && autoSpy.creates == 0)
            // Failed attempt leaves run retryable by uploadPendingSkydive.
            try autoVault.save(.bearer, Data("mock-only".utf8))
            autoSpy.fault = .offline
            let failed = await EvalSession.autoUploadSkydive(autoTrace, store: store, vault: autoVault, upload: autoSpy.transport)
            check(!failed.uploaded && store.state(autoTrace.run) == .uncertain)
            autoSpy.fault = .none
            let pending = await EvalSession.uploadPendingSkydive(store: store, vault: autoVault, upload: autoSpy.transport)
            check(pending.count == 1 && store.state(autoTrace.run) == .uploaded && autoSpy.seals == 1)
            // Already-uploaded run is skipped on subsequent sweeps.
            let again = await EvalSession.uploadPendingSkydive(store: store, vault: autoVault, upload: autoSpy.transport)
            check(again.count == 0 && autoSpy.seals == 1)
            try store.delete(autoTrace.run)
        }
        print("PASS live Skydive recording (schema 3), JPEG resize/encode, 48k->16k audio + WAV, HPKE vault/upload, auto-upload/retry, Mac .dive export, replay and Gemma trajectory.jsonl unpack")
    }
}
