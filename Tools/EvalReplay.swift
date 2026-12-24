import Foundation
import CryptoKit
import Darwin

/// Both the interactive Mac tool and the isolated simulator bridge use this
/// bounded reader and renderer. No iOS session, input or networking code.
enum EvalReplay {
    static func read(_ url: URL) throws -> Data {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw EvalFailure.unavailable }
        let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG,
              (1...EvalExport.limit).contains(Int(info.st_size)),
              let data = try file.read(upToCount:EvalExport.limit+1),
              data.count == info.st_size else { throw EvalFailure.invalid }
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

    // Read the validated pixels, including the actual target outline. Never
    // forward an event or reconstruct a device gesture from the trace.
    private static func render(_ trace: EvalTrace, _ index: Int) -> String {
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
