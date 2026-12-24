import SwiftUI
import UIKit

struct EvalSkydiveReview: View {
    let trace: EvalTrace
    @State private var index = 0

    private func elapsed(_ event: EvalTrace.Event) -> String {
        let ns = event.uptime_ns - trace.events[0].uptime_ns
        return String(format: "%.2f s", Double(ns) / 1_000_000_000)
    }

    private var audioSummary: String {
        guard let audio = trace.audio_pcm16_16k, !audio.isEmpty else { return "No audio recorded" }
        let seconds = Double(audio.count) / Double(EvalSkydive.audioSampleRate * 2)
        return String(format: "Mic audio · %.1f s (16 kHz mono)", seconds)
    }

    private func eventLines(for revision: Int) -> [(id: Int, text: String)] {
        trace.events.filter { $0.revision == revision }.compactMap { e in
            let stamp = elapsed(e)
            switch e.kind {
            case .consent, .context, .frame, .observed, .audio_chunk:
                return nil
            case .user_text:
                return (e.seq, "[\(stamp)] You: \(e.payload ?? "")")
            case .model_reply:
                let verb = e.result == "question" ? "Skydive asked" : "Skydive said"
                return (e.seq, "[\(stamp)] \(verb): \(e.payload ?? "")")
            case .proposed:
                return (e.seq, "[\(stamp)] Command: \(e.action ?? "unknown")")
            case .dispatched:
                return (e.seq, "[\(stamp)] Action: \(e.action ?? "")")
            case .receipt:
                return (e.seq, "[\(stamp)] Receipt (\(e.action ?? "")): \(e.result ?? "")")
            case .confirm_ask:
                return (e.seq, "[\(stamp)] Confirm: \(e.payload ?? "")")
            case .confirm_reply:
                return (e.seq, "[\(stamp)] Owner: \(e.result ?? "")")
            case .safety:
                return (e.seq, "[\(stamp)] Safety: \(e.result ?? "")")
            case .view:
                return (e.seq, "[\(stamp)] Screen view changed")
            case .end:
                return (e.seq, "[\(stamp)] Session ended (\(e.result ?? "done"))")
            default:
                return (e.seq, "[\(stamp)] \(e.kind.rawValue) \(e.action ?? "") \(e.result ?? "")")
            }
        }
    }

    var body: some View {
        let frame = trace.blobs[min(index, trace.blobs.count - 1)]
        let frameEvent = trace.events.first { ($0.kind == .frame || $0.kind == .observed) && $0.revision == frame.revision }
        let lines = eventLines(for: frame.revision)

        VStack(alignment: .leading, spacing: 10) {
            Text("Skydive session replay").font(Book.heading).accessibilityAddTraits(.isHeader)
            Text("Frame \(frame.revision) of \(trace.blobs.count) · \(frameEvent.map(elapsed) ?? "0.00 s") · \(frame.width ?? trace.width)×\(frame.height ?? trace.height)")
                .font(Book.label).accessibilityIdentifier("skydive.frame")
            Text("\(trace.events.count) events · \(audioSummary)")
                .font(Book.note)
            if let image = UIImage(data: frame.pixels) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 320, maxHeight: 360)
                    .overlay(Rectangle().stroke(FlightPalette.ink.opacity(0.2), lineWidth: 1))
                    .privacySensitive()
            }
            HStack(spacing: 24) {
                Button("Previous") { index = max(0, index - 1) }
                    .disabled(index == 0).accessibilityIdentifier("skydive.previous")
                Button("Next") { index = min(trace.blobs.count - 1, index + 1) }
                    .disabled(index >= trace.blobs.count - 1).accessibilityIdentifier("skydive.next")
            }
            if lines.isEmpty {
                Text("No actions recorded on this frame.").font(Book.note)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(lines, id: \.id) { line in
                        Text(verbatim: line.text).font(Book.note).privacySensitive()
                    }
                }
            }
            Text("Check every frame before you export. Recordings are meant for training Gemma. On the Mac, dive-replay unpack extracts the frames, audio and actions.")
                .font(Book.note)
        }
    }
}
