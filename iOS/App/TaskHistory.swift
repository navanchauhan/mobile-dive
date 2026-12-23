import Foundation

/// Mix only. Keep complete user turns and never split a tool request from
/// its results. Pictures are added to the outbound message separately.
enum TaskHistory {
    typealias Message = [String:Any]
    static let limit = 64 * 1024
    static func bounded(_ messages:[Message]) -> [Message] {
        var turns = [[Message]](), turn = [Message](), expected = [String]()
        var valid = false
        func finish() {
            if valid && expected.isEmpty && !turn.isEmpty { turns.append(turn) }
            turn.removeAll(); expected.removeAll()
        }
        for message in messages {
            let role = message["role"] as? String
            if role == "user" {
                finish()
                valid = message["content"] is String
            } else if role == "assistant", expected.isEmpty {
                if let items = message["tool_calls"] as? [Message] {
                    expected = items.compactMap { $0["id"] as? String }
                    if expected.count != items.count || Set(expected).count != items.count ||
                        expected.contains("") || items.isEmpty { valid = false }
                } else if message["tool_calls"] != nil { valid = false }
            } else if role == "tool", let id=message["tool_call_id"] as? String, expected.first==id {
                expected.removeFirst()
            } else { valid = false }
            if valid { turn.append(message) }
        }
        // Losing the latest exchange cannot turn an earlier request into
        // the active one. Malformed streams stop this turn.
        guard valid, expected.isEmpty else { return [] }
        finish()
        var result = [Message](), bytes = 2
        for group in turns.reversed() {
            guard JSONSerialization.isValidJSONObject(group),
                  let data = try? JSONSerialization.data(withJSONObject:group) else { break }
            if group.count + result.count > 90 || bytes + data.count > limit {
                // A single long request may span many rounds. Keep its
                // objective and the newest *whole* assistant/tool exchanges.
                guard result.isEmpty, let request = group.first else { break }
                var tail = [Message]()
                for index in group.indices.reversed() where group[index]["role"] as? String == "assistant" {
                    guard group.count - index < 90 else { break }
                    let candidate = [request] + group[index...]
                    guard let encoded = try? JSONSerialization.data(withJSONObject:candidate),
                          encoded.count <= limit else { break }
                    tail = candidate
                }
                return tail
            }
            bytes += data.count
            result.insert(contentsOf:group,at:0)
        }
        return result
    }
}
