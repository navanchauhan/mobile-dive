import Foundation
import zlib

/// What Skydive has this app keep for it: its tasks, what it was asked and its
/// own sealed notes. When a call drops, the next one gets all of it back and
/// knows what it was doing. It is never written down and goes with the call.
///
/// The messages follow yetone/magpie, colonelpanic8/freefall (both MIT) and
/// INotSleep/ripcord. See NOTICE.
final class CallMemory {
    enum Reply { case message([String: Any]), pages([Data]) }
    private static let stream = "gzip-binary-v1"
    /// A page of notes before it is packed, one message of it, and all of them.
    private static let page = 256 << 10, piece = 32 << 10, most = 1 << 20

    private var number = 0, revision = 0, next = 1
    private var last: String?
    private var tasks = [Int: [String: Any]](), files = [String: [String: Any]]()
    private var items = [(id: String, body: [String: Any])]()
    private var parts = [String: [Int: Data]]()
    /// The notes this call was offered. Later ones it already has.
    private var pages = [Data]()

    static func concerns(_ message: Data) -> Bool {
        guard message.range(of: Data("\"memory.".utf8)) != nil,
              let body = try? JSONSerialization.jsonObject(with: message) as? [String: Any] else { return false }
        return (body["type"] as? String)?.hasPrefix("memory.") == true
    }

    var empty: Bool { revision == 0 }

    /// The parts of a new call that say what the one before left.
    func offer() -> [String: Any] {
        number += 1
        parts.removeAll()
        // The newest notes, as many as fit, newest first.
        var room = Self.most, kept = [[String: Any]]()
        for item in items.reversed() {
            room -= (try? JSONSerialization.data(withJSONObject: item.body).count) ?? 0
            guard room > 0 else { break }
            kept.append(item.body)
        }
        kept = kept.enumerated().sorted {
            let a = Self.time($0.element), b = Self.time($1.element)
            return a == b ? $0.offset < $1.offset : a > b
        }.map(\.element)
        pages = Self.packed(kept)
        return ["history": ["id": UUID().uuidString.lowercased(), "number": number, "remaining_items": kept.count,
                            "resume": false, "retention_days": 30],
                "state_snapshot": ["version": 1, "revision": revision, "last_update_id": last as Any? ?? NSNull(), "next_task_id": next,
                                   "tasks": tasks.sorted { $0.key < $1.key }.map(\.value),
                                   "files": files.sorted { $0.key < $1.key }.map(\.value)]]
    }

    /// What to send back, or nothing if the message isn't about this.
    func take(_ message: [String: Any]) -> Reply? {
        switch message["type"] as? String {
        case "memory.update", "memory.update.chunk":
            guard let update = message["update"] as? [String: Any] ?? whole(message["chunk"] as? [String: Any]),
                  let id = update["update_id"] as? String, !id.isEmpty else { return nil }
            if id != last { apply(update, id) }
            return .message(["type": "memory.updated", "event_id": UUID().uuidString, "update_id": id,
                             "revision": revision, "outcome": "committed"])
        case "memory.history.request":
            guard message["page_index"] as? Int ?? 0 == 0, message["stream"] as? String == Self.stream else { return nil }
            let origin = message["origin_revision"] as? Int ?? 0
            return .pages(pages.enumerated().flatMap { Self.frames($1, page: $0, revision: origin) })
        case "memory.attachment.request":
            var reply: [String: Any] = ["type": "memory.attachment.unavailable", "event_id": UUID().uuidString]
            for key in ["attachment_id", "transfer_id"] { reply[key] = message[key] }
            return .message(reply)
        default: return nil
        }
    }

    private func apply(_ update: [String: Any], _ id: String) {
        func list(_ key: String) -> [[String: Any]] { update[key] as? [[String: Any]] ?? [] }
        for task in list("upsert_tasks") {
            guard let id = task["id"] as? Int, id > 0 else { continue }
            tasks[id] = task
            next = max(next, id + 1)
        }
        for file in list("upsert_files") { if let id = file["id"] as? String { files[id] = file } }
        for item in list("upsert_items") {
            guard let id = item["id"] as? String else { continue }
            if let known = items.lastIndex(where: { $0.id == id }) { items[known].body = item } else { items.append((id, item)) }
        }
        for id in update["delete_task_ids"] as? [Int] ?? [] { tasks[id] = nil }
        for id in update["delete_file_ids"] as? [String] ?? [] { files[id] = nil }
        let gone = Set(update["delete_item_ids"] as? [String] ?? [])
        if !gone.isEmpty { items.removeAll { gone.contains($0.id) } }
        if items.count > 8000 { items.removeFirst(2000) }
        revision = (update["base_revision"] as? Int ?? revision) + 1
        last = id
        next = max(next, update["next_task_id"] as? Int ?? 0)
    }

    /// A long update comes in parts.
    private func whole(_ chunk: [String: Any]?) -> [String: Any]? {
        guard let chunk, let id = chunk["update_id"] as? String, let index = chunk["index"] as? Int,
              let count = chunk["count"] as? Int, (1...1024).contains(count), (0..<count).contains(index),
              let data = (chunk["data"] as? String).flatMap({ Data(base64Encoded: $0) }),
              parts[id] != nil || parts.count < 8 else { return nil }
        parts[id, default: [:]][index] = data
        guard let all = parts[id], all.count == count else { return nil }
        parts[id] = nil
        let body = try? JSONSerialization.jsonObject(with: Data((0..<count).compactMap { all[$0] }.joined())) as? [String: Any]
        return body?["update"] as? [String: Any] ?? body
    }

    private static func time(_ item: [String: Any]) -> Double { item["created"] as? Double ?? 0 }

    private static func packed(_ items: [[String: Any]]) -> [Data] {
        var pages = [Data](), body = Data()
        func finish() {
            guard !body.isEmpty else { return }
            if let page = gzip(body + Data("]".utf8)) { pages.append(page) }
            body = Data()
        }
        for item in items {
            guard let one = try? JSONSerialization.data(withJSONObject: item) else { continue }
            if body.count + one.count + 2 > page { finish() }
            body += Data((body.isEmpty ? "[" : ",").utf8) + one
        }
        finish()
        return pages
    }
    private static func frames(_ data: Data, page: Int, revision: Int) -> [Data] {
        let starts = Array(stride(from: 0, to: data.count, by: piece))
        return starts.enumerated().map { index, start in
            var frame = Data()
            for value in [revision, page] { withUnsafeBytes(of: UInt64(max(0, value)).bigEndian) { frame.append(contentsOf: $0) } }
            for value in [index, starts.count] { withUnsafeBytes(of: UInt32(value).bigEndian) { frame.append(contentsOf: $0) } }
            return frame + data[start..<min(start + piece, data.count)]
        }
    }
    static func gzip(_ data: Data) -> Data? {
        var z = z_stream()
        guard deflateInit2_(&z, Z_BEST_SPEED, Z_DEFLATED, 31, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                            Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { deflateEnd(&z) }
        var input = [UInt8](data), out = [UInt8](repeating: 0, count: Int(deflateBound(&z, uLong(data.count))))
        let status = input.withUnsafeMutableBufferPointer { source in
            out.withUnsafeMutableBufferPointer { target in
                z.next_in = source.baseAddress; z.avail_in = uInt(source.count)
                z.next_out = target.baseAddress; z.avail_out = uInt(target.count)
                return deflate(&z, Z_FINISH)
            }
        }
        return status == Z_STREAM_END ? Data(out.prefix(Int(z.total_out))) : nil
    }
}
