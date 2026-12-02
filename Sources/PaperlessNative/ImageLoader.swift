import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Fetches paper images through signed URLs and caches them on disk, keyed by image version,
/// so browsing the library doesn't burn through the API's 300 requests/minute.
actor ImageLoader {
    static let shared = ImageLoader()

    private var memory: [String: NSImage] = [:]
    private var inFlight: [String: Task<NSImage?, Never>] = [:]
    private let cacheDir: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PaperlessNative/Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    func image(for paper: Paper, kind: String, client: APIClient) async -> NSImage? {
        let safeVersion = paper.imageVersion.replacingOccurrences(of: ":", with: "-")
        let key = "\(paper.id)-\(safeVersion)-\(kind)"
        if let img = memory[key] { return img }
        if let task = inFlight[key] { return await task.value }

        let file = cacheDir.appendingPathComponent(key)
        let task = Task<NSImage?, Never> {
            if let data = try? Data(contentsOf: file), let img = NSImage(data: data) { return img }
            let kinds = kind == "thumbnail.jpg" ? ["thumbnail.jpg", ".png"] : [kind]
            for k in kinds {
                guard let url = try? await client.signedImageURL(paperId: paper.id, kind: k),
                      let data = try? await client.download(url),
                      let img = NSImage(data: data) else { continue }
                try? data.write(to: file)
                return img
            }
            return nil
        }
        inFlight[key] = task
        let img = await task.value
        inFlight[key] = nil
        if let img { memory[key] = img }
        return img
    }

    func clear() {
        memory.removeAll()
        try? FileManager.default.removeItem(at: cacheDir)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }
}

enum ImagePrep {
    struct Prepared {
        let data: Data
        let filename: String
        let orientation: String
    }

    /// Converts any image (HEIC, RAW, PNG…) into an upright sRGB JPEG capped at `maxPixel`,
    /// so the server can resize and dither it reliably.
    static func prepare(data: Data, suggestedName: String, maxPixel: Int = 3200) -> Prepared? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        let base = (suggestedName as NSString).deletingPathExtension
        return Prepared(
            data: out as Data,
            filename: (base.isEmpty ? "photo" : base) + ".jpg",
            orientation: cg.width > cg.height ? "landscape" : "portrait"
        )
    }
}
