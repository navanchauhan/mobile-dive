import Foundation

#if !DIVE_PUBLIC
/// No redirects, cookies, saved credentials, caches or background tasks.
private final class EvalHTTPS: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    func send(_ request: URLRequest) async throws -> EvalUpload.Response {
        guard let url = request.url, EvalUpload.allowed(url) else { throw EvalFailure.denied }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        let session = URLSession(configuration:config,delegate:self,delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let (stream,response) = try await session.bytes(for:request)
        guard let response = response as? HTTPURLResponse, response.url == url else { throw EvalFailure.invalid }
        var body = Data()
        for try await byte in stream {
            try Task.checkCancellation()
            guard body.count < 16_384 else { throw EvalFailure.invalid }
            body.append(byte)
        }
        return .init(status:response.statusCode,data:body)
    }
}
#endif

struct EvalUpload {
    struct Response {
        let status: Int
        let data: Data
        func object() throws -> [String:Any] {
            guard let item = try JSONSerialization.jsonObject(with:data) as? [String:Any] else {
                throw EvalFailure.invalid
            }
            return item
        }
    }
    #if DIVE_PUBLIC
    // Builds for outside testers contain no receiver. Nothing can be uploaded.
    static let available = false
    private static let root = ""
    #else
    static let available = true
    static let host = "dive-eval.darkfactoryinc.com"
    private static let root = "https://" + host + "/v1/eval/sessions"
    #endif
    static func allowed(_ url: URL) -> Bool {
        guard available, url.query == nil, url.fragment == nil else { return false }
        let exact = url.absoluteString
        if exact == root { return true }
        guard exact.hasPrefix(root + "/") else { return false }
        let path = exact.dropFirst(root.count+1).split(separator:"/",omittingEmptySubsequences:false)
        guard let first = path.first, UUID(uuidString:String(first)) != nil else { return false }
        if path.count == 2 { return path[1] == "seal" }
        return path.count == 3 && path[1] == "chunks" && Int(path[2]).map { $0 >= 0 && String($0) == path[2] } == true
    }
    static func validToken(_ value: String) -> Bool {
        (1...2048).contains(value.utf8.count) && value.utf8.allSatisfy { (33...126).contains($0) }
    }
    #if DIVE_PUBLIC
    static let receiver = EvalUpload { _ in throw EvalFailure.denied }
    #else
    static let receiver = EvalUpload { try await EvalHTTPS().send($0) }
    #endif
    let send: (URLRequest) async throws -> Response

    /// The caller records an attempt before the first network call. Creation
    /// and seal never retry. Only a byte-identical PUT can be retried.
    func transfer(_ bytes: Data, token: String, schema: Int = 1, source: String? = nil,
                  purpose: String? = nil, trainingAllowed: Bool? = nil) async throws -> String {
        let unlimited = schema == EvalSkydive.schema
        guard Self.available, (1...3).contains(schema), Self.validToken(token),
              bytes.count >= 1, unlimited || bytes.count <= EvalLimits.session else { throw EvalFailure.denied }
        func request(_ suffix: String, _ data: Data, put: Bool = false) throws -> URLRequest {
            guard let url = URL(string:Self.root+suffix), Self.allowed(url) else { throw EvalFailure.invalid }
            var r = URLRequest(url:url)
            r.httpMethod = put ? "PUT" : "POST"
            r.httpBody = data
            r.setValue("Bearer " + token,forHTTPHeaderField:"Authorization")
            r.setValue(put ? "application/octet-stream" : "application/json",forHTTPHeaderField:"Content-Type")
            if put { r.setValue(EvalLimits.hash(data),forHTTPHeaderField:"X-Chunk-SHA256") }
            return r
        }
        let resolvedSource = source ?? (schema == 1 ? "builtin_grid_v1" : schema == 2 ? EvalIndependence.board : EvalSkydive.source)
        let resolvedPurpose = purpose ?? (schema == 3 ? EvalSkydive.purpose : "eval")
        let resolvedTraining = trainingAllowed ?? (schema == 3)
        let meta = try JSONSerialization.data(withJSONObject:["meta":[
            "schema":schema, "purpose":resolvedPurpose, "training_allowed":resolvedTraining,
            "source":resolvedSource
        ]])
        try Task.checkCancellation()
        let created = try await send(request("",meta))
        if created.status == 401 || created.status == 403 { throw EvalFailure.denied }
        guard created.status == 201 else { throw EvalFailure.uncertain }
        let data = try created.object()
        guard let id = data["session_id"] as? String, UUID(uuidString:id) != nil else { throw EvalFailure.invalid }
        if let limits = data["limits"], !(limits is [String:Any]) { throw EvalFailure.invalid }
        let limits = data["limits"] as? [String:Any] ?? data
        for name in ["max_chunk_bytes","max_session_bytes"] {
            if let value = limits[name], !(value is Int) { throw EvalFailure.invalid }
        }
        let chunk = min(EvalLimits.chunk, limits["max_chunk_bytes"] as? Int ?? EvalLimits.chunk)
        guard chunk > 0 else { throw EvalFailure.full }
        if unlimited {
            if let serverCap = limits["max_session_bytes"] as? Int, serverCap > 0 {
                guard bytes.count <= serverCap else { throw EvalFailure.full }
            }
        } else {
            let cap = min(EvalLimits.session, limits["max_session_bytes"] as? Int ?? EvalLimits.session)
            guard bytes.count <= cap, (bytes.count-1)/chunk < 128 else { throw EvalFailure.full }
        }
        for (index,start) in stride(from:0,to:bytes.count,by:chunk).enumerated() {
            let part = bytes.subdata(in:start..<min(start+chunk,bytes.count))
            let r = try request("/\(id)/chunks/\(index)",part,put:true)
            for attempt in 0...2 {
                try Task.checkCancellation()
                do {
                    let result = try await send(r)
                    if [200,201,204].contains(result.status) { break }
                    guard attempt < 2, (500...599).contains(result.status) else { throw EvalFailure.uncertain }
                } catch let error as URLError where attempt < 2 &&
                    [.timedOut,.networkConnectionLost].contains(error.code) {}
                try await Task.sleep(for:.milliseconds(150*(attempt+1)))
            }
        }
        try Task.checkCancellation()
        let result = try await send(request("/\(id)/seal",Data("{}".utf8)))
        guard [200,201].contains(result.status) else { throw EvalFailure.uncertain }
        let sealed = try result.object()
        let digest = EvalLimits.hash(bytes)
        let hashes = ["sha256","payload_sha256","full_sha256","ciphertext_sha256"].compactMap { sealed[$0] as? String }
        if let state = sealed["state"], (state as? String) != "sealed" { throw EvalFailure.uncertain }
        if let flag = sealed["sealed"], (flag as? Bool) != true { throw EvalFailure.uncertain }
        if let returned = sealed["session_id"], (returned as? String) != id { throw EvalFailure.uncertain }
        guard !hashes.isEmpty, hashes.allSatisfy({ $0.lowercased() == digest }),
              !Task.isCancelled else { throw EvalFailure.uncertain }
        return digest
    }
}
