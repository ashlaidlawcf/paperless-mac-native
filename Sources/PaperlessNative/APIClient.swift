import Foundation

enum APIError: LocalizedError {
    case missingKey
    case http(Int, String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .missingKey: return "Add your paperlesspaper API key in Settings."
        case .http(401, _): return "Your API key was rejected. Check it in Settings."
        case .http(403, _): return "Your API key doesn’t have access to this item."
        case .http(429, _): return "Too many requests. Wait a minute and try again."
        case .http(let code, let message):
            return message.isEmpty ? "The server returned an error (\(code))." : message
        case .invalidResponse: return "The server sent an unexpected response."
        }
    }
}

/// Thin client for https://api.paperlesspaper.de/v1 (see paperlesspaper-web/packages/paperlesspaper-api).
final class APIClient: @unchecked Sendable {
    static let baseURL = URL(string: "https://api.paperlesspaper.de/v1")!

    var apiKey: String
    private let session: URLSession
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    init(apiKey: String) {
        self.apiKey = apiKey
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 90
        session = URLSession(configuration: config)
    }

    // MARK: Core

    private func makeRequest(_ method: String, _ path: String, query: [String: String] = [:]) throws -> URLRequest {
        guard !apiKey.isEmpty else { throw APIError.missingKey }
        var comps = URLComponents(url: Self.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            comps.queryItems = query.sorted(by: { $0.key < $1.key }).map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        return req
    }

    private func send(_ req: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            var message = ""
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let m = obj["message"] as? String { message = m }
            throw APIError.http(http.statusCode, message)
        }
        return data
    }

    private func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        let data = try await send(makeRequest("GET", path, query: query))
        return try decoder.decode(T.self, from: data)
    }

    private func postJSON<B: Encodable, T: Decodable>(_ path: String, body: B) async throws -> T {
        var req = try makeRequest("POST", path)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try encoder.encode(body)
        let data = try await send(req)
        return try decoder.decode(T.self, from: data)
    }

    private func allPages<T: Decodable>(_ path: String, query: [String: String], paginated: Bool = true) async throws -> [T] {
        var results: [T] = []
        var page = 1
        while true {
            var q = query
            if paginated {
                q["limit"] = "100"
                q["page"] = String(page)
            }
            let data = try await send(makeRequest("GET", path, query: q))
            // Some list endpoints return a bare array, others a paginated object.
            if let array = try? decoder.decode([T].self, from: data) { return array }
            let resp = try decoder.decode(PageResponse<T>.self, from: data)
            results += resp.results
            let total = resp.totalPages ?? 1
            if !paginated || page >= total || resp.results.isEmpty { break }
            page += 1
        }
        return results
    }

    // MARK: Endpoints

    func organizations() async throws -> [Organization] {
        try await allPages("organizations", query: [:], paginated: false)
    }

    func devices(organization: String) async throws -> [Device] {
        try await allPages("devices", query: ["organization": organization])
    }

    /// Battery and wake-up data is only included when fetching a single device.
    func deviceStatus(id: String) async throws -> JSONValue? {
        let device: JSONValue = try await get("devices/\(id)")
        return device["deviceStatus"]
    }

    /// Changes only the check interval. The server replaces all of `meta`, so send back the
    /// latest copy with everything else untouched. Returns the saved `meta`.
    func setUpdateInterval(_ seconds: Int, deviceID: String) async throws -> JSONValue {
        struct Body: Encodable { let meta: JSONValue }
        let device: JSONValue = try await get("devices/\(deviceID)")
        guard device["id"] != nil || device["_id"] != nil else { throw APIError.invalidResponse }
        var meta: [String: JSONValue]
        switch device["meta"] {
        case .object(let o)?: meta = o
        case nil, .null?: meta = [:]
        default: throw APIError.invalidResponse
        }
        meta["sleepTime"] = .string(String(seconds))
        var req = try makeRequest("PATCH", "devices/\(deviceID)")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try encoder.encode(Body(meta: .object(meta)))
        _ = try await send(req)
        return .object(meta)
    }

    func papers(organization: String) async throws -> [Paper] {
        try await allPages("papers", query: ["organization": organization, "sortBy": "updatedAt:desc"])
    }

    func createPaper(_ body: PaperBody) async throws -> Paper {
        try await postJSON("papers", body: body)
    }

    func updatePaper(id: String, _ body: PaperBody) async throws {
        let _: JSONValue = try await postJSON("papers/\(id)", body: body)
    }

    func deletePaper(id: String) async throws {
        _ = try await send(makeRequest("DELETE", "papers/\(id)"))
    }

    /// Returns a short-lived signed S3 URL. Kinds: ".png" (device-ready), "original.png",
    /// "original.jpg", "thumbnail.jpg", "editable.json".
    func signedImageURL(paperId: String, kind: String) async throws -> URL {
        struct Body: Encodable { let kind: String }
        struct Resp: Decodable { let signedUrl: String }
        let resp: Resp = try await postJSON("papers/image/\(paperId)", body: Body(kind: kind))
        guard let url = URL(string: resp.signedUrl) else { throw APIError.invalidResponse }
        return url
    }

    func download(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw APIError.invalidResponse
        }
        return data
    }

    struct UploadFile {
        let field: String
        let filename: String
        let mimeType: String
        let data: Data
    }

    /// POST /papers/uploadSingleImage/:paperId — uploads and pushes the paper to its frame.
    /// With only `picture`, the server resizes and dithers for the frame.
    func uploadImage(paperId: String, files: [UploadFile], settings: JSONValue? = nil, forceUpload: Bool = false) async throws {
        try await uploadMultipart("papers/uploadSingleImage/\(paperId)", files: files, settings: settings, forceUpload: forceUpload)
    }

    /// POST /devices/uploadSingleImage/:deviceId — sends a device-ready picture to the frame
    /// without touching any paper or advancing a slideshow.
    func uploadToDevice(id: String, devicePNG: Data) async throws {
        try await uploadMultipart("devices/uploadSingleImage/\(id)", files: [
            .init(field: "picture", filename: "device.png", mimeType: "image/png", data: devicePNG)
        ])
    }

    private func uploadMultipart(_ path: String, files: [UploadFile], settings: JSONValue? = nil, forceUpload: Bool = false) async throws {
        var req = try makeRequest("POST", path)
        req.timeoutInterval = 180
        let boundary = "Boundary-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        for f in files {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(f.field)\"; filename=\"\(f.filename)\"\r\nContent-Type: \(f.mimeType)\r\n\r\n")
            body.append(f.data)
            body.append("\r\n")
        }
        if let settings, let json = try? String(data: encoder.encode(settings), encoding: .utf8) {
            field("settings", json)
        }
        if forceUpload { field("forceUpload", "true") }
        body.append("--\(boundary)--\r\n")
        req.httpBody = body
        let data = try await send(req)
        // The server reports a failed hand-off to the frame with a 200 status.
        if let json = try? decoder.decode(JSONValue.self, from: data), json["uploadFailed"] == .bool(true) {
            throw APIError.http(502, "The server couldn’t send the picture to the frame.")
        }
    }

    /// GET /devices/events/:deviceId — wake-ups and update states reported by the frame.
    func events(deviceId: String) async throws -> [DeviceEvent] {
        let data = try await send(makeRequest("GET", "devices/events/\(deviceId)"))
        let json = try decoder.decode(JSONValue.self, from: data)
        let items: [JSONValue]
        switch json {
        case .array(let a): items = a
        case .object(let o):
            if case .array(let a)? = o["results"] { items = a }
            else if case .array(let a)? = o["events"] { items = a }
            else { items = [] }
        default: items = []
        }
        return items.prefix(50).compactMap { item in
            guard let o = item.objectValue else { return nil }
            let payload = o["payload"]
            let type = (o["EventType"] ?? o["eventType"] ?? o["type"])?.stringValue ?? "event"
            let value = (o["EventValue"] ?? o["eventValue"] ?? o["value"] ?? o["state"]
                         ?? payload?["state"] ?? payload?["value"] ?? payload?["EventValue"])?.stringValue ?? ""
            let dateString = (o["createdAt"] ?? o["timestamp"] ?? o["date"] ?? o["time"])?.stringValue
            var date = Paper.parseDate(dateString)
            if date == nil, let s = dateString, let t = Double(s) {
                date = Date(timeIntervalSince1970: t > 1e12 ? t / 1000 : t)
            }
            return DeviceEvent(type: type, value: value, date: date)
        }
    }
}

private extension Data {
    mutating func append(_ string: String) { append(Data(string.utf8)) }
}
