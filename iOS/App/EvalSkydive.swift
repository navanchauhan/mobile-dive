import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Schema 3 constants and validation for explicitly consented live Skydive sessions.
enum EvalSkydive {
    static let schema = 3
    static let source = "skydive_live_v1"
    static let purpose = "finetune"
    static let geometry = "jpeg_rgb_srgb"
    static let objective = "skydive_live_session"
    static let maxFrames = 600
    static let maxEvents = 4096
    static let maxAudioBytes = 12 * 1024 * 1024
    static let maxRawBytes = 28 * 1024 * 1024
    static let maxFrameBytes = 2 * 1024 * 1024
    static let maxPayloadBytes = 16_384
    static let maxFrameEdge = 1024
    static let jpegQuality: CGFloat = 0.72
    static let minPassiveIntervalNs: UInt64 = 350_000_000
    static let audioAnchorIntervalNs: UInt64 = 2_000_000_000
    static let audioGapThresholdNs: UInt64 = 150_000_000
    static let lifetimeNs: UInt64 = 3_600_000_000_000 // 60 minutes hard cap
    static let audioSampleRate = 16_000

    /// Minimal JPEG SOI/EOI check plus size bound.
    static func validJPEG(_ data: Data) -> Bool {
        guard (4...maxFrameBytes).contains(data.count) else { return false }
        return data[data.startIndex] == 0xFF && data[data.startIndex + 1] == 0xD8 &&
               data[data.endIndex - 2] == 0xFF && data[data.endIndex - 1] == 0xD9
    }

    /// Resize a CGImage to at most `maxEdge` on its long edge and encode as sRGB JPEG.
    static func encodeJPEG(_ image: CGImage, maxEdge: Int = maxFrameEdge, quality: CGFloat = jpegQuality) -> (Data, Int, Int)? {
        let srcW = image.width, srcH = image.height
        guard srcW > 0, srcH > 0 else { return nil }
        let longEdge = max(srcW, srcH)
        let target: CGImage
        let outW: Int, outH: Int
        if longEdge > maxEdge {
            let scale = Double(maxEdge) / Double(longEdge)
            outW = max(2, Int((Double(srcW) * scale).rounded()) & ~1)
            outH = max(2, Int((Double(srcH) * scale).rounded()) & ~1)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: outW, height: outH))
            guard let scaled = ctx.makeImage() else { return nil }
            target = scaled
        } else {
            outW = srcW; outH = srcH; target = image
        }
        let buffer = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(buffer, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(dest, target, options)
        guard CGImageDestinationFinalize(dest) else { return nil }
        let data = buffer as Data
        guard validJPEG(data) else { return nil }
        return (data, outW, outH)
    }

    /// Encode 16 kHz mono 16-bit signed PCM into a standard RIFF WAV file.
    static func wav(from pcm16: Data, sampleRate: Int = audioSampleRate) -> Data {
        var out = Data(capacity: 44 + pcm16.count)
        func put(_ ascii: String) { out.append(contentsOf: ascii.utf8) }
        func put32(_ v: UInt32) { var le = v.littleEndian; withUnsafeBytes(of: &le) { out.append(contentsOf: $0) } }
        func put16(_ v: UInt16) { var le = v.littleEndian; withUnsafeBytes(of: &le) { out.append(contentsOf: $0) } }
        let dataSize = UInt32(clamping: pcm16.count)
        let rate = UInt32(sampleRate)
        put("RIFF")
        put32(36 &+ dataSize)
        put("WAVE")
        put("fmt ")
        put32(16)          // PCM subchunk size
        put16(1)           // PCM format
        put16(1)           // mono
        put32(rate)        // 16000 Hz
        put32(rate * 2)    // byte rate = sampleRate * channels * 2
        put16(2)           // block align
        put16(16)          // bits per sample
        put("data")
        put32(dataSize)
        out.append(pcm16)
        return out
    }

    static func json(_ object: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
              data.count <= maxPayloadBytes,
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }
}

extension EvalTrace {
    func validateSkydive() throws {
        guard schema == EvalSkydive.schema, epoch >= 1, source == EvalSkydive.source,
              purpose == EvalSkydive.purpose, training_allowed,
              clock == "uptime_ns", geometry == EvalSkydive.geometry,
              objective == EvalSkydive.objective,
              width > 0, height > 0,
              (1...EvalSkydive.maxFrames).contains(blobs.count),
              (4...EvalSkydive.maxEvents).contains(events.count)
        else { throw EvalFailure.invalid }

        var rawBytes = 0
        if let audio = audio_pcm16_16k {
            guard audio.count <= EvalSkydive.maxAudioBytes, audio.count % 2 == 0 else { throw EvalFailure.invalid }
            rawBytes += audio.count
        }
        for (idx, frame) in blobs.enumerated() {
            guard frame.revision == idx + 1,
                  EvalSkydive.validJPEG(frame.pixels),
                  frame.sha256 == EvalLimits.hash(frame.pixels),
                  let fw = frame.width, let fh = frame.height, fw > 0, fh > 0
            else { throw EvalFailure.invalid }
            if let area = frame.area {
                guard area.count == 4, area.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }),
                      area[2] > 0, area[3] > 0 else { throw EvalFailure.invalid }
            }
            rawBytes += frame.pixels.count
            guard rawBytes <= EvalSkydive.maxRawBytes else { throw EvalFailure.full }
        }

        guard events.first?.kind == .consent, events.first?.result == "approved",
              events[1].kind == .context, events.last?.kind == .end
        else { throw EvalFailure.invalid }

        var frameEvents = 0
        for (i, e) in events.enumerated() {
            guard e.seq == i,
                  i == 0 || e.uptime_ns >= events[i - 1].uptime_ns,
                  e.uptime_ns - events[0].uptime_ns <= EvalSkydive.lifetimeNs,
                  (1...blobs.count).contains(e.revision)
            else { throw EvalFailure.invalid }
            if let basis = e.basis {
                guard basis >= 0, basis < i else { throw EvalFailure.invalid }
            }
            if let payload = e.payload {
                guard payload.utf8.count <= EvalSkydive.maxPayloadBytes else { throw EvalFailure.invalid }
            }
            if e.kind == .frame || e.kind == .observed {
                frameEvents += 1
                guard e.revision == frameEvents else { throw EvalFailure.invalid }
            }
        }
        guard frameEvents == blobs.count else { throw EvalFailure.invalid }
    }
}

/// Lock-protected 48 kHz -> 16 kHz mono Int16 PCM accumulator for real-time capture callbacks.
final class SkydiveAudioBuffer: @unchecked Sendable {
    struct Anchor: Equatable {
        let byteOffset: Int
        let uptimeNs: UInt64
        let ttsSpeaking: Bool
    }

    private let lock = NSLock()
    private var active = false
    private var pcm16k = Data()
    private var leftover: [Int16] = []
    private var firstUptimeNs: UInt64?
    private var lastAnchorUptimeNs: UInt64 = 0
    private var lastCallbackUptimeNs: UInt64 = 0
    private var lastCallbackBytes = 0
    private var ttsSpeaking = false
    private var anchors: [Anchor] = []
    private var droppedBytes = 0
    private var budgetBytes: Int
    private let clock: () -> UInt64

    init(budgetBytes: Int = EvalSkydive.maxAudioBytes,
         clock: @escaping () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) {
        self.budgetBytes = min(budgetBytes, EvalSkydive.maxAudioBytes)
        self.clock = clock
    }

    func start() {
        lock.withLock {
            active = true
            pcm16k.removeAll(keepingCapacity: false)
            leftover.removeAll(keepingCapacity: true)
            firstUptimeNs = nil
            lastAnchorUptimeNs = 0
            lastCallbackUptimeNs = 0
            lastCallbackBytes = 0
            ttsSpeaking = false
            anchors.removeAll(keepingCapacity: true)
            droppedBytes = 0
        }
    }

    func setTTSSpeaking(_ speaking: Bool) {
        let stamp = clock()
        lock.withLock {
            guard active, speaking != ttsSpeaking else { return }
            ttsSpeaking = speaking
            if firstUptimeNs != nil {
                anchors.append(Anchor(byteOffset: pcm16k.count, uptimeNs: stamp, ttsSpeaking: speaking))
                lastAnchorUptimeNs = stamp
            }
        }
    }

    /// Called on the audio capture thread. Decimates 48 kHz mono Int16 to 16 kHz mono Int16.
    func append48k(_ pcm48k: Data) {
        let count = pcm48k.count / 2
        guard count > 0 else { return }
        let stamp = clock()
        lock.withLock {
            guard active else { return }
            let startOffset = pcm16k.count
            if firstUptimeNs == nil {
                firstUptimeNs = stamp
                anchors.append(Anchor(byteOffset: 0, uptimeNs: stamp, ttsSpeaking: ttsSpeaking))
                lastAnchorUptimeNs = stamp
            } else {
                // Detect gaps/drift (>150 ms) or emit periodic 2-second timeline anchors.
                let expectedDurNs = UInt64(lastCallbackBytes) * 1_000_000_000 / UInt64(EvalSkydive.audioSampleRate * 2)
                let wallDeltaNs = stamp >= lastCallbackUptimeNs ? stamp - lastCallbackUptimeNs : 0
                let drift = wallDeltaNs > expectedDurNs ? wallDeltaNs - expectedDurNs : 0
                let periodic = stamp >= lastAnchorUptimeNs && (stamp - lastAnchorUptimeNs) >= EvalSkydive.audioAnchorIntervalNs
                if drift >= EvalSkydive.audioGapThresholdNs || periodic {
                    anchors.append(Anchor(byteOffset: startOffset, uptimeNs: stamp, ttsSpeaking: ttsSpeaking))
                    lastAnchorUptimeNs = stamp
                }
            }
            let remaining = budgetBytes - pcm16k.count
            guard remaining >= 2 else {
                droppedBytes += (count / 3) * 2
                lastCallbackUptimeNs = stamp
                lastCallbackBytes = 0
                return
            }
            pcm48k.withUnsafeBytes { raw in
                let samples = raw.bindMemory(to: Int16.self)
                var out = [Int16]()
                out.reserveCapacity((count + leftover.count) / 3)
                var acc: Int32 = 0
                var n = 0
                for s in leftover {
                    acc += Int32(s)
                    n += 1
                }
                leftover.removeAll(keepingCapacity: true)
                for i in 0..<count {
                    acc += Int32(samples[i])
                    n += 1
                    if n == 3 {
                        out.append(Int16(clamping: acc / 3))
                        acc = 0
                        n = 0
                    }
                }
                if n > 0 {
                    // Preserve exact trailing 1 or 2 samples for the next callback.
                    for k in (count - n)..<count { leftover.append(samples[k]) }
                }
                let byteLen = min(out.count * 2, remaining & ~1)
                if byteLen > 0 {
                    out.withUnsafeBytes { ptr in
                        pcm16k.append(ptr.bindMemory(to: UInt8.self).baseAddress!, count: byteLen)
                    }
                }
                if out.count * 2 > byteLen {
                    droppedBytes += out.count * 2 - byteLen
                }
                lastCallbackUptimeNs = stamp
                lastCallbackBytes = byteLen
            }
        }
    }

    /// Stops accepting new samples without discarding already-captured audio.
    func pause() -> Bool {
        lock.withLock {
            let was = active
            active = false
            return was
        }
    }

    func stop() -> (data: Data, firstUptimeNs: UInt64?, droppedBytes: Int, anchors: [Anchor]) {
        lock.withLock {
            active = false
            var finalAnchors = anchors
            if !pcm16k.isEmpty, let last = finalAnchors.last, last.byteOffset < pcm16k.count {
                let tailDurNs = UInt64(lastCallbackBytes) * 1_000_000_000 / UInt64(EvalSkydive.audioSampleRate * 2)
                let endNs = max(last.uptimeNs, lastCallbackUptimeNs + tailDurNs)
                finalAnchors.append(Anchor(byteOffset: pcm16k.count, uptimeNs: endNs, ttsSpeaking: ttsSpeaking))
            }
            let result = (pcm16k, firstUptimeNs, droppedBytes, finalAnchors)
            pcm16k = Data()
            leftover = []
            anchors = []
            return result
        }
    }
}

/// Lock-protected storage for off-main-thread JPEG encoding results.
private final class SkydiveFrameBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var frames: [Int: EvalTrace.Frame] = [:]
    private var rawBytes = 0
    private var dropped = 0

    var bytes: Int { lock.withLock { rawBytes } }

    func reset() {
        lock.withLock {
            frames.removeAll()
            rawBytes = 0
            dropped = 0
        }
    }

    @discardableResult
    func store(_ frame: EvalTrace.Frame, maxBytes: Int) -> Bool {
        lock.withLock {
            guard rawBytes + frame.pixels.count <= maxBytes else {
                dropped += 1
                return false
            }
            frames[frame.revision] = frame
            rawBytes += frame.pixels.count
            return true
        }
    }

    func markDropped() {
        lock.withLock { dropped += 1 }
    }

    func drain() -> [Int: EvalTrace.Frame] {
        lock.withLock {
            let snapshot = frames
            frames.removeAll()
            rawBytes = 0
            dropped = 0
            return snapshot
        }
    }
}

/// Persistent opt-in preferences for live Skydive session recording.
/// Off by default on fresh install; once explicitly enabled by the owner,
/// stays enabled across calls until turned off.
enum SkydiveRecordingPrefs {
    static let enabledKey = "flight.skydive.record"
    static let audioKey = "flight.skydive.recordAudio"
    static let autoUploadKey = "flight.skydive.autoUpload"

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }
    static var includeAudio: Bool {
        get { UserDefaults.standard.object(forKey: audioKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: audioKey) }
    }
    static var autoUpload: Bool {
        get { UserDefaults.standard.object(forKey: autoUploadKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: autoUploadKey) }
    }
}

/// Explicitly consented, off-by-default live Skydive session recorder.
/// Captures RGB JPEG screen frames, WebRTC commands/gestures/receipts, replies,
/// confirmations and optional 16 kHz microphone audio for Gemma fine-tuning.
@MainActor final class SkydiveRecorder {
    private(set) var armed = false
    private(set) var includeAudio = true
    private(set) var active = false
    private(set) var runID: UUID?
    private(set) var frameCount = 0
    private(set) var eventCount = 0

    private let clock: () -> UInt64
    private let audioBuffer: SkydiveAudioBuffer
    private let frameBuffer = SkydiveFrameBuffer()
    private let encodeQueue = DispatchQueue(label: "dive.skydive.encode", qos: .utility)

    private var sessionWidth = 0
    private var sessionHeight = 0
    private var events: [EvalTrace.Event] = []
    private var commandSeq: [String: Int] = [:]
    private var lastAskSeq: Int?
    private var lastFrameSeq: Int?
    private var lastFrameUptimeNs: UInt64 = 0
    private var lastCapturedAt: Double = -1
    private var lastUptimeNs: UInt64 = 0
    private var startUptimeNs: UInt64 = 0
    private var audioEnabledForRun = false
    private var budgetHit = false

    init(clock: @escaping () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) {
        self.clock = clock
        self.audioBuffer = SkydiveAudioBuffer(clock: clock)
    }

    func arm(consented: Bool, includeAudio: Bool = true) {
        guard !active else { return }
        self.armed = consented
        self.includeAudio = includeAudio
    }

    func disarm() {
        armed = false
    }

    /// Start recording a live Skydive call. Returns false unless explicitly armed.
    @discardableResult
    func begin(width: Int, height: Int, pad: Bool, folds: Bool, deviceName: String,
               instructions: String? = nil, earlier: String? = nil) -> Bool {
        guard armed, !active, width > 0, height > 0 else { return false }
        let id = UUID()
        runID = id
        active = true
        sessionWidth = width
        sessionHeight = height
        events = []
        commandSeq = [:]
        lastAskSeq = nil
        lastFrameSeq = nil
        frameCount = 0
        eventCount = 0
        lastFrameUptimeNs = 0
        lastCapturedAt = -1
        startUptimeNs = clock()
        lastUptimeNs = startUptimeNs
        audioEnabledForRun = includeAudio
        budgetHit = false
        frameBuffer.reset()
        if audioEnabledForRun { audioBuffer.start() }

        let consentPayload = EvalSkydive.json([
            "device": deviceName,
            "audio": audioEnabledForRun,
            "max_edge": EvalSkydive.maxFrameEdge
        ])
        append(.consent, revision: 1, result: "approved", payload: consentPayload)
        var ctx: [String: Any] = [
            "width": width,
            "height": height,
            "pad": pad,
            "folds": folds
        ]
        if let instructions, !instructions.isEmpty { ctx["instructions"] = instructions }
        if let earlier, !earlier.isEmpty { ctx["earlier"] = earlier }
        // Keep the instructions if a long earlier task doesn’t fit beside them.
        let context = EvalSkydive.json(ctx) ?? { ctx["earlier"] = nil; return EvalSkydive.json(ctx) }()
        append(.context, revision: 1, result: EvalSkydive.source, payload: context)
        return true
    }

    nonisolated func appendAudio(_ pcm48k: Data) {
        audioBuffer.append48k(pcm48k)
    }

    nonisolated func setTTSSpeaking(_ speaking: Bool) {
        audioBuffer.setTTSSpeaking(speaking)
    }

    private func nextTimestamp() -> UInt64 {
        let t = max(lastUptimeNs, clock())
        lastUptimeNs = t
        return t
    }

    @discardableResult
    private func append(_ kind: EvalTrace.Kind, revision: Int? = nil, basis: Int? = nil,
                        action: String? = nil, result: String? = nil, payload: String? = nil) -> Int? {
        guard active, events.count < EvalSkydive.maxEvents - 1 else { return nil }
        let t = nextTimestamp()
        guard t - startUptimeNs <= EvalSkydive.lifetimeNs else {
            budgetHit = true
            return nil
        }
        let seq = events.count
        let rev = max(1, revision ?? max(1, frameCount))
        let safePayload: String?
        if let payload, payload.utf8.count > EvalSkydive.maxPayloadBytes {
            // The limit is in bytes, and one character can take several.
            var cut = payload.utf8.index(payload.utf8.startIndex, offsetBy: EvalSkydive.maxPayloadBytes)
            while cut.samePosition(in: payload) == nil { cut = payload.utf8.index(before: cut) }
            safePayload = String(payload[..<cut])
        } else {
            safePayload = payload
        }
        events.append(.init(seq: seq, uptime_ns: t, kind: kind, revision: rev,
                            basis: basis, action: action, result: result, payload: safePayload))
        eventCount = events.count
        return seq
    }

    /// Record a live CGImage frame from PhoneSession. Encoding happens off the main thread.
    /// When `force` is true (e.g. pre_action flush or after_action), bypasses passive rate
    /// limiting while still deduplicating identical `capturedAt` timestamps.
    func recordFrame(_ image: CGImage, area: CGRect, capturedAt: Double, reason: String, force: Bool = false) {
        guard active, !budgetHit, frameCount < EvalSkydive.maxFrames else { return }
        let t = clock()
        if frameCount > 0 {
            if capturedAt == lastCapturedAt { return }
            if !force, t >= lastFrameUptimeNs, t - lastFrameUptimeNs < EvalSkydive.minPassiveIntervalNs { return }
        }
        let currentBytes = frameBuffer.bytes
        let frameBudget = EvalSkydive.maxRawBytes - (audioEnabledForRun ? EvalSkydive.maxAudioBytes : 0)
        guard currentBytes < frameBudget else {
            budgetHit = true
            return
        }

        let rev = frameCount + 1
        let areaValues = [Double(area.minX), Double(area.minY), Double(area.width), Double(area.height)]
        let payload = EvalSkydive.json([
            "reason": reason,
            "captured_s": capturedAt,
            "src_w": image.width,
            "src_h": image.height
        ])
        // A picture without its event would make the whole trace invalid.
        guard let seq = append(rev == 1 ? .frame : .observed, revision: rev, payload: payload) else {
            budgetHit = true
            return
        }
        lastFrameSeq = seq
        frameCount = rev
        lastFrameUptimeNs = t
        lastCapturedAt = capturedAt

        let frames = frameBuffer
        encodeQueue.async {
            guard let (jpeg, outW, outH) = EvalSkydive.encodeJPEG(image) else {
                frames.markDropped()
                return
            }
            let frame = EvalTrace.Frame(revision: rev, pixels: jpeg, width: outW, height: outH, area: areaValues)
            frames.store(frame, maxBytes: EvalSkydive.maxRawBytes)
        }
    }

    /// Deterministic test/offline entry point accepting already-encoded JPEG bytes.
    func recordEncodedFrame(jpeg: Data, width: Int, height: Int, area: [Double]? = nil, reason: String = "sent") {
        guard active, !budgetHit, frameCount < EvalSkydive.maxFrames, EvalSkydive.validJPEG(jpeg) else { return }
        let rev = frameCount + 1
        let frame = EvalTrace.Frame(revision: rev, pixels: jpeg, width: width, height: height, area: area)
        guard frameBuffer.store(frame, maxBytes: EvalSkydive.maxRawBytes) else { budgetHit = true; return }
        frameCount = rev
        lastFrameUptimeNs = clock()
        let payload = EvalSkydive.json(["reason": reason, "width": width, "height": height])
        if let seq = append(rev == 1 ? .frame : .observed, revision: rev, payload: payload) {
            lastFrameSeq = seq
        }
    }

    /// Generic structured event hook invoked by PhoneSession / FlightLive callbacks.
    func record(kind: String, action: String? = nil, result: String? = nil, payload: String? = nil) {
        guard active else { return }
        switch kind {
        case "view":
            append(.view, action: action, result: result, payload: payload)
        case "user_text":
            append(.user_text, basis: lastFrameSeq, action: action, result: result, payload: payload)
        case "model_reply":
            append(.model_reply, basis: lastFrameSeq, action: action, result: result, payload: payload)
        case "confirm_ask":
            lastAskSeq = append(.confirm_ask, basis: lastFrameSeq, action: action, result: result, payload: payload)
        case "confirm_reply":
            append(.confirm_reply, basis: lastAskSeq ?? lastFrameSeq, action: action, result: result, payload: payload)
            lastAskSeq = nil
        case "safety":
            append(.safety, basis: lastFrameSeq, action: action, result: result, payload: payload)
        case "proposed":
            // `result` carries command_id here so dispatched/receipt can link back to this seq.
            let seq = append(.proposed, basis: lastFrameSeq, action: action, result: nil, payload: payload)
            if let commandID = result, let seq { commandSeq[commandID] = seq }
        case "dispatched":
            let basis = result.flatMap { commandSeq[$0] } ?? lastFrameSeq
            append(.dispatched, basis: basis, action: action, result: nil, payload: payload)
        case "receipt":
            // `payload` carries command_id or JSON containing command_id.
            let basis = extractCommandID(payload).flatMap { commandSeq[$0] } ?? lastFrameSeq
            append(.receipt, basis: basis, action: action, result: result, payload: payload)
        case "error":
            append(.error, basis: lastFrameSeq, action: action, result: result, payload: payload)
        default:
            break
        }
    }

    private func extractCommandID(_ payload: String?) -> String? {
        guard let payload else { return nil }
        if !payload.hasPrefix("{") { return payload }
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj["command_id"] as? String
    }

    /// Synchronously halts audio capture before async finish runs.
    func stopAudio() {
        _ = audioBuffer.pause()
    }

    func discard() {
        armed = false
        active = false
        _ = audioBuffer.stop()
        runID = nil
        events = []
        commandSeq = [:]
        lastAskSeq = nil
        lastFrameSeq = nil
        frameCount = 0
        eventCount = 0
        frameBuffer.reset()
    }

    /// Synchronously stops ingestion, drains pending JPEG encoders, validates the
    /// trace, and invokes optional `save` handler. Always disarms.
    func finish(reason: String, save: ((EvalTrace) throws -> Void)? = nil) async -> EvalTrace? {
        armed = false
        guard active, let id = runID else { return nil }
        active = false

        let audioResult = audioBuffer.stop()
        let finalReason = budgetHit ? "\(reason)_budget_reached" : reason
        var capturedEvents = events
        // A call can outlast the limit. Close the trace at the limit so it stays valid.
        let endTime = max(events.last?.uptime_ns ?? startUptimeNs,
                          min(nextTimestamp(), startUptimeNs + EvalSkydive.lifetimeNs))
        let audioData: Data? = (audioEnabledForRun && !audioResult.data.isEmpty) ? audioResult.data : nil
        if let audioData, let firstNs = audioResult.firstUptimeNs {
            let chunkSize = 120
            let allAnchors = audioResult.anchors
            let slices = stride(from: 0, to: max(1, allAnchors.count), by: chunkSize)
            for (partIdx, start) in slices.enumerated() {
                guard capturedEvents.count < EvalSkydive.maxEvents - 1 else { break }
                let end = min(start + chunkSize, allAnchors.count)
                let encodedAnchors: [[Any]] = start < end
                    ? allAnchors[start..<end].map { [$0.byteOffset, $0.uptimeNs, $0.ttsSpeaking ? 1 : 0] }
                    : []
                let chunkPayload = EvalSkydive.json([
                    "part": partIdx,
                    "sample_rate": EvalSkydive.audioSampleRate,
                    "channels": 1,
                    "bytes": audioData.count,
                    "first_uptime_ns": firstNs,
                    "dropped_bytes": audioResult.droppedBytes,
                    "anchors": encodedAnchors
                ])
                capturedEvents.append(.init(seq: capturedEvents.count, uptime_ns: endTime,
                                            kind: .audio_chunk, revision: max(1, frameCount), payload: chunkPayload))
            }
        }
        capturedEvents.append(.init(seq: capturedEvents.count, uptime_ns: endTime,
                                    kind: .end, revision: max(1, frameCount), result: finalReason))

        let targetWidth = sessionWidth
        let targetHeight = sessionHeight
        let expectedFrames = frameCount

        // Reset in-memory draft immediately so no late callback can touch it.
        runID = nil
        events = []
        commandSeq = [:]
        lastAskSeq = nil
        lastFrameSeq = nil
        frameCount = 0
        eventCount = 0

        // Wait for all queued JPEG encodes to complete off-main-thread.
        let framesStore = frameBuffer
        let encoded: [Int: EvalTrace.Frame] = await withCheckedContinuation { cont in
            encodeQueue.async {
                cont.resume(returning: framesStore.drain())
            }
        }

        guard expectedFrames > 0 else { return nil }

        // Keep only frames that encoded cleanly and remap revisions contiguously if any encode failed.
        var frames = [EvalTrace.Frame]()
        frames.reserveCapacity(encoded.count)
        var revMap = [Int: Int]()
        for oldRev in 1...expectedFrames {
            if let f = encoded[oldRev] {
                let newRev = frames.count + 1
                revMap[oldRev] = newRev
                frames.append(.init(revision: newRev, pixels: f.pixels, width: f.width, height: f.height, area: f.area))
            }
        }
        guard !frames.isEmpty else { return nil }

        var finalEvents = [EvalTrace.Event]()
        var seqMap = [Int: Int]()
        var currentRev = 1
        for e in capturedEvents {
            if e.kind == .frame || e.kind == .observed {
                guard let mapped = revMap[e.revision] else { continue }
                currentRev = mapped
            } else if let mapped = revMap[e.revision] {
                currentRev = mapped
            }
            let newSeq = finalEvents.count
            seqMap[e.seq] = newSeq
            let mappedBasis = e.basis.flatMap { seqMap[$0] }
            let kind: EvalTrace.Kind = (e.kind == .observed && currentRev == 1) ? .frame : e.kind
            finalEvents.append(.init(seq: newSeq, uptime_ns: e.uptime_ns, kind: kind,
                                     revision: currentRev, basis: mappedBasis,
                                     action: e.action, result: e.result, payload: e.payload))
        }

        // Fit audio inside remaining raw byte budget if needed.
        let frameBytes = frames.reduce(0) { $0 + $1.pixels.count }
        let boundedAudio: Data?
        if let audioData {
            let maxAudio = max(0, (EvalSkydive.maxRawBytes - frameBytes) & ~1)
            boundedAudio = maxAudio > 0 ? Data(audioData.prefix(min(audioData.count, maxAudio))) : nil
        } else {
            boundedAudio = nil
        }

        let trace = EvalTrace(
            schema: EvalSkydive.schema,
            run: id,
            epoch: 1,
            source: EvalSkydive.source,
            purpose: EvalSkydive.purpose,
            training_allowed: true,
            clock: "uptime_ns",
            width: targetWidth,
            height: targetHeight,
            geometry: EvalSkydive.geometry,
            objective: EvalSkydive.objective,
            blobs: frames,
            events: finalEvents,
            audio_pcm16_16k: boundedAudio
        )
        do {
            try trace.validate()
            if let save { try save(trace) }
            return trace
        } catch {
            return nil
        }
    }
}
