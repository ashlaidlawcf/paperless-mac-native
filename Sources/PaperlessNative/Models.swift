import Foundation

/// Loosely-typed JSON so we can round-trip `paper.meta` without losing fields
/// the official app relies on.
enum JSONValue: Codable, Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n):
            if n.rounded() == n, abs(n) < 1e15 { try c.encode(Int(n)) } else { try c.encode(n) }
        case .bool(let b): try c.encode(b)
        case .object(let o): try c.encode(o)
        case .array(let a): try c.encode(a)
        case .null: try c.encodeNil()
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return n.rounded() == n ? String(Int(n)) : String(n)
        case .bool(let b): return String(b)
        default: return nil
        }
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }
}

/// An ID that the API sometimes returns as a plain string and sometimes as a populated object.
struct FlexibleID: Decodable, Hashable, Sendable {
    let value: String
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s; return }
        struct Obj: Decodable { let id: String?; let _id: String? }
        let o = try c.decode(Obj.self)
        guard let v = o.id ?? o._id else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Missing id")
        }
        value = v
    }
}

struct PageResponse<T: Decodable>: Decodable {
    let results: [T]
    let page: Int?
    let totalPages: Int?
}

struct Organization: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String?

    var displayName: String { name?.isEmpty == false ? name! : "Organization" }
}

struct Device: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String?
    let deviceId: String?
    let kind: String?
    let organization: String?
    let paper: String?
    var meta: JSONValue?

    /// Seconds between the frame's checks for a new picture.
    var updateInterval: Int {
        meta?["sleepTime"]?.stringValue.flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil } ?? UpdateInterval.standard
    }

    var hasUpdateSchedule: Bool { meta?["updateSchedule"]?["enabled"] == .bool(true) }

    enum CodingKeys: String, CodingKey { case id, name, deviceId, kind, organization, paper, meta }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        deviceId = try? c.decodeIfPresent(String.self, forKey: .deviceId)
        kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        organization = (try? c.decodeIfPresent(FlexibleID.self, forKey: .organization))?.value
        paper = (try? c.decodeIfPresent(FlexibleID.self, forKey: .paper))?.value
        meta = try? c.decodeIfPresent(JSONValue.self, forKey: .meta)
    }

    var displayName: String {
        if let name, !name.isEmpty { return name }
        if let n = meta?["name"]?.stringValue, !n.isEmpty { return n }
        return deviceId ?? "Frame"
    }

    var model: FrameModel { FrameModel(kind: kind) }
}

struct FrameModel: Sendable {
    let name: String
    let width: Int
    let height: Int

    /// Panel size in pixels for the way the frame hangs.
    func size(landscape: Bool) -> CGSize {
        let long = max(width, height), short = min(width, height)
        return CGSize(width: landscape ? long : short, height: landscape ? short : long)
    }

    init(kind: String?) {
        switch kind {
        case "openpaper13": name = "OpenPaper 13"; width = 1600; height = 1200
        case "epd7": name = "OpenPaper 7"; width = 800; height = 480
        case "epaper": name = "eInk Display"; width = 600; height = 448
        default: name = kind ?? "eInk Display"; width = 800; height = 480
        }
    }
}

struct Paper: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String?
    let kind: String?
    let deviceId: String?
    let organization: String?
    var meta: JSONValue?
    let createdAt: String?
    let updatedAt: String?
    let imageUpdatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, name, kind, deviceId, organization, meta, createdAt, updatedAt, imageUpdatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        deviceId = (try? c.decodeIfPresent(FlexibleID.self, forKey: .deviceId))?.value
        organization = (try? c.decodeIfPresent(FlexibleID.self, forKey: .organization))?.value
        meta = try? c.decodeIfPresent(JSONValue.self, forKey: .meta)
        createdAt = try? c.decodeIfPresent(String.self, forKey: .createdAt)
        updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
        imageUpdatedAt = try? c.decodeIfPresent(String.self, forKey: .imageUpdatedAt)
    }

    var isSlideshow: Bool { kind == "slides" }
    var isShuffled: Bool { meta?["order"]?.stringValue == "random" }
    var isPhoto: Bool { kind == "image" || kind == "printer" }

    var displayName: String {
        if let name, !name.isEmpty { return name }
        switch kind {
        case "slides": return "Slideshow"
        case "image": return "Photo"
        default: return (kind ?? "Screen").replacingOccurrences(of: "-", with: " ").capitalized
        }
    }

    var orientation: String { meta?["orientation"]?.stringValue ?? "portrait" }

    var slideshowPaperIDs: [String] {
        guard let map = meta?["selectedPapers"]?.objectValue else { return [] }
        return map.compactMap { key, value in
            if case .bool(true) = value { return key }
            return nil
        }.sorted()
    }

    var updatedDate: Date? {
        Paper.parseDate(imageUpdatedAt ?? updatedAt ?? createdAt)
    }

    /// Cache key that changes whenever the image does.
    var imageVersion: String { imageUpdatedAt ?? updatedAt ?? "0" }

    static func parseDate(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

/// Body for POST /papers and POST /papers/:id
struct PaperBody: Encodable {
    var name: String?
    var deviceId: String
    var kind: String
    var meta: JSONValue
    var organization: String
}

struct DeviceEvent: Identifiable, Hashable {
    let id = UUID()
    let type: String
    let value: String
    let date: Date?
}
