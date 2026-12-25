import Foundation
import CryptoKit
import Darwin

/// Both the interactive Mac tool and the isolated simulator bridge use this
/// bounded reader, renderer and Gemma dataset unpacker. No iOS session or networking code.
enum EvalReplay {
    private struct AudioTimeline {
        struct Point {
            let byteOffset: Int
            let uptimeNs: UInt64
            let ttsSpeaking: Bool
        }
        let totalBytes: Int
        let sampleRate: Int
        let points: [Point]

        func byteOffset(for uptimeNs: UInt64) -> Int {
            guard !points.isEmpty, totalBytes > 0 else { return 0 }
            let bytesPerSec = Double(sampleRate * 2)
            if uptimeNs <= points[0].uptimeNs { return points[0].byteOffset & ~1 }
            for i in 0..<(points.count - 1) {
                let a = points[i], b = points[i + 1]
                if uptimeNs <= b.uptimeNs {
                    if b.uptimeNs == a.uptimeNs || b.byteOffset <= a.byteOffset {
                        return min(totalBytes, a.byteOffset) & ~1
                    }
                    // If the wall gap exceeds the recorded audio bytes, clamp to segment's recorded end.
                    let dtSec = Double(uptimeNs - a.uptimeNs) / 1_000_000_000.0
                    let segBytes = b.byteOffset - a.byteOffset
                    let interp = min(segBytes, Int((dtSec * bytesPerSec).rounded()))
                    return min(totalBytes, a.byteOffset + max(0, interp)) & ~1
                }
            }
            let last = points[points.count - 1]
            let dtSec = Double(uptimeNs - last.uptimeNs) / 1_000_000_000.0
            let extra = Int((dtSec * bytesPerSec).rounded())
            return min(totalBytes, last.byteOffset + max(0, extra)) & ~1
        }

        func hasTTSEcho(from startNs: UInt64, to endNs: UInt64) -> Bool {
            guard !points.isEmpty else { return false }
            var active = false
            for p in points {
                if p.uptimeNs <= startNs {
                    active = p.ttsSpeaking
                } else if p.uptimeNs <= endNs {
                    if active || p.ttsSpeaking { return true }
                    active = p.ttsSpeaking
                } else {
                    break
                }
            }
            return active
        }
    }

    static func read(_ url: URL, unlimited: Bool = false) throws -> Data {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw EvalFailure.unavailable }
        let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size >= 1,
              unlimited || Int(info.st_size) <= EvalExport.limit else { throw EvalFailure.invalid }
        let data: Data?
        if unlimited {
            data = try file.readToEnd()
        } else {
            data = try file.read(upToCount:EvalExport.limit+1)
        }
        guard let data, data.count == info.st_size else { throw EvalFailure.invalid }
        return data
    }

    static func replay(_ url: URL, key: Curve25519.KeyAgreement.PrivateKey,
                       verify: (String) -> Bool, display: (String) -> String?) throws {
        let file = try read(url)
        guard verify(EvalExport.fingerprint(file)) else { throw EvalFailure.denied }
        let trace = try EvalExport.open(file,key:key)
        var index = 0
        while true {
            let page = render(trace,index)
            switch display(page) {
            case "p": index = max(0,index-1)
            case "n","": if index+1 == trace.blobs.count { return }; index += 1
            case "q",nil: return
            default: continue
            }
        }
    }

    /// Unpacks a plain JSON trace file (downloaded from the server or exported via Export JSON)
    /// with no Keychain, size limit, or recipient key required.
    @discardableResult
    static func unpackJSON(_ url: URL, to outDir: URL) throws -> Int {
        let file = try read(url, unlimited: true)
        let trace = try EvalExport.openJSON(file)
        return try unpackTrace(trace, to: outDir)
    }

    /// Decrypts a verified `.dive` file and unpacks frames, optional full + per-step 16 kHz WAV audio,
    /// trace metadata (with system instructions), and `trajectory.jsonl` ready for Gemma multimodal fine-tuning.
    @discardableResult
    static func unpack(_ url: URL, to outDir: URL, key: Curve25519.KeyAgreement.PrivateKey,
                       verify: (String) -> Bool) throws -> Int {
        let file = try read(url)
        guard verify(EvalExport.fingerprint(file)) else { throw EvalFailure.denied }
        let trace = try EvalExport.open(file,key:key)
        return try unpackTrace(trace, to: outDir)
    }

    private static func unpackTrace(_ trace: EvalTrace, to outDir: URL) throws -> Int {
        let fm = FileManager.default
        let framesDir = outDir.appendingPathComponent("frames", isDirectory: true)
        try fm.createDirectory(at: framesDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        var frameRecords = [[String: Any]]()
        var framePaths = [Int: String]()
        for frame in trace.blobs {
            let ext = trace.schema == EvalSkydive.schema ? "jpg" : "bin"
            let rel = String(format: "frames/frame_%04d.%@", frame.revision, ext)
            try frame.pixels.write(to: outDir.appendingPathComponent(rel), options: .atomic)
            framePaths[frame.revision] = rel
            var rec: [String: Any] = [
                "revision": frame.revision,
                "path": rel,
                "sha256": frame.sha256,
                "width": frame.width ?? trace.width,
                "height": frame.height ?? trace.height
            ]
            if let area = frame.area { rec["area"] = area }
            frameRecords.append(rec)
        }

        func parseJSON(_ raw: String?) -> Any? {
            guard let raw, let d = raw.data(using: .utf8) else { return nil }
            return try? JSONSerialization.jsonObject(with: d)
        }

        var audioRel: String?
        var audioMeta: [String: Any]?
        var timeline: AudioTimeline?
        let audioDir = outDir.appendingPathComponent("audio", isDirectory: true)
        if let pcm = trace.audio_pcm16_16k, !pcm.isEmpty {
            let wav = EvalSkydive.wav(from: pcm)
            try wav.write(to: outDir.appendingPathComponent("audio.wav"), options: .atomic)
            try fm.createDirectory(at: audioDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            audioRel = "audio.wav"

            var points = [AudioTimeline.Point]()
            var firstFallbackNs: UInt64?
            for e in trace.events where e.kind == .audio_chunk {
                guard let obj = parseJSON(e.payload) as? [String: Any] else { continue }
                if firstFallbackNs == nil, let ns = (obj["first_uptime_ns"] as? NSNumber)?.uint64Value {
                    firstFallbackNs = ns
                }
                if let list = obj["anchors"] as? [[Any]] {
                    for row in list where row.count >= 2 {
                        guard let offset = (row[0] as? NSNumber)?.intValue,
                              let ns = (row[1] as? NSNumber)?.uint64Value else { continue }
                        let tts = row.count >= 3 ? ((row[2] as? NSNumber)?.intValue ?? 0) != 0 : false
                        points.append(.init(byteOffset: offset, uptimeNs: ns, ttsSpeaking: tts))
                    }
                }
            }
            if points.isEmpty, let firstFallbackNs {
                points.append(.init(byteOffset: 0, uptimeNs: firstFallbackNs, ttsSpeaking: false))
            }
            points.sort { ($0.uptimeNs, $0.byteOffset) < ($1.uptimeNs, $1.byteOffset) }
            timeline = AudioTimeline(totalBytes: pcm.count, sampleRate: EvalSkydive.audioSampleRate, points: points)

            audioMeta = [
                "path": "audio.wav",
                "sample_rate": EvalSkydive.audioSampleRate,
                "channels": 1,
                "bits_per_sample": 16,
                "duration_s": Double(pcm.count) / Double(EvalSkydive.audioSampleRate * 2),
                "anchor_count": points.count
            ]
        }

        let originNs = trace.events.first?.uptime_ns ?? 0
        let contextObj = trace.events.first { $0.kind == .context }.flatMap { parseJSON($0.payload) as? [String: Any] }

        // Group dispatched gestures and receipts by their proposed event seq.
        var dispatchedByBasis = [Int: [Any]]()
        var receiptByBasis = [Int: String]()
        for e in trace.events {
            guard let basis = e.basis else { continue }
            if e.kind == .dispatched {
                let item: Any = parseJSON(e.payload) ?? (e.action ?? "")
                dispatchedByBasis[basis, default: []].append(item)
            } else if e.kind == .receipt {
                receiptByBasis[basis] = e.result ?? "unknown"
            }
        }

        // Precompute frame observation timestamps for clean turn windows.
        var frameObsNs = [Int: UInt64]()
        for e in trace.events where e.kind == .frame || e.kind == .observed {
            frameObsNs[e.revision] = e.uptime_ns
        }
        let endUptimeNs = trace.events.last?.uptime_ns ?? originNs

        var jsonlLines = [String]()
        for (idx, frame) in trace.blobs.enumerated() {
            let rev = frame.revision
            let revEvents = trace.events.filter { $0.revision == rev }
            let uptime = frameObsNs[rev] ?? originNs
            let elapsedMs = Double(uptime >= originNs ? uptime - originNs : 0) / 1_000_000.0
            let userTexts = revEvents.filter { $0.kind == .user_text }.compactMap(\.payload)

            func replyBatchID(_ action: String?) -> Int? {
                guard let action, let hash = action.lastIndex(of: "#") else { return nil }
                return Int(action[action.index(after: hash)...])
            }
            let replies: [[String: Any]] = revEvents.filter { $0.kind == .model_reply }.map {
                var item: [String: Any] = ["seq": $0.seq, "kind": $0.result ?? "answer", "text": $0.payload ?? ""]
                if let bid = replyBatchID($0.action) { item["batch_id"] = bid }
                return item
            }
            let confirmations: [[String: Any]] = revEvents.filter { $0.kind == .confirm_ask }.map { ask in
                let reply = trace.events.first { $0.kind == .confirm_reply && $0.basis == ask.seq }
                return ["seq": ask.seq, "prompt": ask.payload ?? "", "decision": reply?.result ?? "unknown"]
            }
            let actions: [[String: Any]] = revEvents.filter { $0.kind == .proposed }.map { prop in
                var entry: [String: Any] = [
                    "seq": prop.seq,
                    "command_type": prop.action ?? "unknown",
                    "dispatched_gestures": dispatchedByBasis[prop.seq] ?? [],
                    "receipt": receiptByBasis[prop.seq] ?? "none"
                ]
                if let basis = prop.basis { entry["basis"] = basis }
                if let parsed = parseJSON(prop.payload) as? [String: Any] {
                    entry["raw_command"] = parsed
                    if let bid = parsed["batch_id"] as? Int { entry["batch_id"] = bid }
                    if let bidx = parsed["batch_index"] as? Int { entry["batch_index"] = bidx }
                    if let bsz = parsed["batch_size"] as? Int { entry["batch_size"] = bsz }
                } else if let raw = prop.payload {
                    entry["raw_command"] = raw
                }
                return entry
            }

            // Group actions and replies emitted in the same model batch into ordered turns.
            var turnOrder = [Int]()
            var turnActions = [Int: [[String: Any]]]()
            var turnReplies = [Int: [[String: Any]]]()
            for a in actions {
                let bid = (a["batch_id"] as? Int) ?? -(a["seq"] as? Int ?? 0)
                if turnActions[bid] == nil && turnReplies[bid] == nil { turnOrder.append(bid) }
                turnActions[bid, default: []].append(a)
            }
            for r in replies {
                let bid = (r["batch_id"] as? Int) ?? -(r["seq"] as? Int ?? 0)
                if turnActions[bid] == nil && turnReplies[bid] == nil { turnOrder.append(bid) }
                turnReplies[bid, default: []].append(r)
            }
            let turns: [[String: Any]] = turnOrder.map { bid in
                [
                    "batch_id": bid > 0 ? bid : 0,
                    "actions": turnActions[bid] ?? [],
                    "model_replies": turnReplies[bid] ?? []
                ]
            }

            var step: [String: Any] = [
                "run_id": trace.run.uuidString,
                "schema": trace.schema,
                "source": trace.source,
                "training_allowed": trace.training_allowed,
                "step_index": idx,
                "frame_revision": rev,
                "image": framePaths[rev] ?? "",
                "width": frame.width ?? trace.width,
                "height": frame.height ?? trace.height,
                "canvas_width": trace.width,
                "canvas_height": trace.height,
                "coord_space": "normalized_0_1",
                "uptime_ns": uptime,
                "elapsed_ms": elapsedMs,
                "user_texts": userTexts,
                "model_replies": replies,
                "confirmations": confirmations,
                "actions": actions,
                "turns": turns
            ]
            if let nextPath = framePaths[rev + 1] { step["next_image"] = nextPath }
            if let area = frame.area { step["area"] = area }
            if let audioRel, let pcm = trace.audio_pcm16_16k, let timeline {
                step["audio"] = audioRel
                let winStartNs = idx == 0 ? originNs : (frameObsNs[rev - 1] ?? originNs)
                let firstResponseNs = revEvents.first { $0.kind == .proposed || $0.kind == .model_reply }?.uptime_ns
                let winEndNs = firstResponseNs ?? frameObsNs[rev + 1] ?? endUptimeNs
                let startByte = timeline.byteOffset(for: winStartNs)
                let endByte = max(startByte, timeline.byteOffset(for: winEndNs))
                let bytesPerMs = Double(EvalSkydive.audioSampleRate * 2) / 1000.0
                step["audio_start_ms"] = Double(startByte) / bytesPerMs
                step["audio_end_ms"] = Double(endByte) / bytesPerMs
                step["audio_has_tts_echo"] = timeline.hasTTSEcho(from: winStartNs, to: winEndNs)
                if endByte > startByte, endByte <= pcm.count {
                    let clipRel = String(format: "audio/step_%04d.wav", rev)
                    let slice = pcm.subdata(in: startByte..<endByte)
                    try EvalSkydive.wav(from: slice).write(to: outDir.appendingPathComponent(clipRel), options: .atomic)
                    step["audio_clip"] = clipRel
                }
            }
            let lineData = try JSONSerialization.data(withJSONObject: step, options: [.sortedKeys, .withoutEscapingSlashes])
            if let line = String(data: lineData, encoding: .utf8) { jsonlLines.append(line) }
        }
        let jsonl = jsonlLines.joined(separator: "\n") + (jsonlLines.isEmpty ? "" : "\n")
        try Data(jsonl.utf8).write(to: outDir.appendingPathComponent("trajectory.jsonl"), options: .atomic)

        var manifest: [String: Any] = [
            "schema": trace.schema,
            "run": trace.run.uuidString,
            "epoch": trace.epoch,
            "source": trace.source,
            "purpose": trace.purpose,
            "training_allowed": trace.training_allowed,
            "clock": trace.clock,
            "width": trace.width,
            "height": trace.height,
            "geometry": trace.geometry,
            "objective": trace.objective,
            "frames": frameRecords,
            "events": trace.events.map { e -> [String: Any] in
                var item: [String: Any] = [
                    "seq": e.seq, "uptime_ns": e.uptime_ns,
                    "kind": e.kind.rawValue, "revision": e.revision
                ]
                if let basis = e.basis { item["basis"] = basis }
                if let action = e.action { item["action"] = action }
                if let result = e.result { item["result"] = result }
                if let payload = e.payload { item["payload"] = payload }
                return item
            }
        ]
        if let instructions = contextObj?["instructions"] as? String { manifest["system_instructions"] = instructions }
        if let earlier = contextObj?["earlier"] as? String { manifest["earlier_context"] = earlier }
        if let audioMeta { manifest["audio"] = audioMeta }
        let metaData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try metaData.write(to: outDir.appendingPathComponent("trace.json"), options: .atomic)
        return trace.blobs.count
    }

    // Read the validated pixels, including the actual target outline. Never
    // forward an event or reconstruct a device gesture from the trace.
    private static func render(_ trace: EvalTrace, _ index: Int) -> String {
        if trace.schema == EvalSkydive.schema {
            let frame = trace.blobs[index]
            var lines = [
                "Skydive live session · Training enabled · Frame \(index+1) of \(trace.blobs.count) (\(frame.width ?? trace.width)x\(frame.height ?? trace.height), \(frame.pixels.count) B JPEG)"
            ]
            if let audio = trace.audio_pcm16_16k, !audio.isEmpty {
                let sec = Double(audio.count) / Double(EvalSkydive.audioSampleRate * 2)
                lines.append(String(format: "Audio: %.1f s 16 kHz mono PCM", sec))
            }
            for e in trace.events where e.revision == index + 1 {
                let elapsed = e.uptime_ns - trace.events[0].uptime_ns
                let basis = e.basis.map { " from #\($0)" } ?? ""
                let detail = [e.action, e.result, e.payload].compactMap { $0 }.joined(separator: " | ")
                lines.append("#\(e.seq) +\(elapsed) ns  \(e.kind.rawValue)\(basis)  \(detail)")
            }
            return lines.joined(separator: "\n")
        }
        let pixels = trace.blobs[index].pixels
        let live = trace.schema == 2
        let cols = live ? EvalBoard.columns : 3
        let rows = live ? EvalBoard.rows : 2
        let name = live ? "Live board" : "Scripted grid"
        var lines = ["\(name) · Evaluation only · Frame \(index+1) of \(trace.blobs.count)",
                     "     A   B   C" + (live ? "   D" : "")]
        for y in 0..<rows {
            var row = "\(y+1)   "
            for x in 0..<cols {
                let i = (y * trace.width + x) * EvalBoard.cell
                let marker = live ? pixels[i+16*trace.width+16] == 24 : pixels[y*cols+x] == 255
                let goal = live && pixels[i+4*trace.width+4] == 48
                row += (goal ? "[" : " ") + (marker ? "o" : ".") + (goal ? "] " : "  ")
            }
            lines.append(row)
        }
        lines.append(live ? "o marker   [ ] destination" : "o marker")
        for e in trace.events where e.revision == index+1 {
            let elapsed = e.uptime_ns - trace.events[0].uptime_ns
            let basis = e.basis.map { " from #\($0)" } ?? ""
            var value = e.action ?? ""
            if let input = EvalBoard.Input(code:value), case .target(let n) = input {
                value = "target " + EvalBoard.label(n)
            }
            lines.append("#\(e.seq) +\(elapsed) ns  \(e.kind.rawValue)\(basis)  \(value) \(e.result ?? "")")
        }
        return lines.joined(separator:"\n")
    }
}
