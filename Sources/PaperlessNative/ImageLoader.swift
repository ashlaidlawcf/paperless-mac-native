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

    /// Converts any image (HEIC, RAW, PNG…) into an upright sRGB JPEG at the frame's exact size,
    /// center-cropped to fill it. The server stretches anything with a different shape.
    static func prepare(data: Data, suggestedName: String, frame: FrameModel) -> Prepared? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 6000,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let landscape = cg.width > cg.height
        let long = max(frame.width, frame.height), short = min(frame.width, frame.height)
        let width = landscape ? long : short, height = landscape ? short : long

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let scale = max(CGFloat(width) / CGFloat(cg.width), CGFloat(height) / CGFloat(cg.height))
        let drawn = CGSize(width: CGFloat(cg.width) * scale, height: CGFloat(cg.height) * scale)
        context.draw(cg, in: CGRect(x: (CGFloat(width) - drawn.width) / 2, y: (CGFloat(height) - drawn.height) / 2,
                                    width: drawn.width, height: drawn.height))
        guard let cropped = context.makeImage() else { return nil }

        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cropped, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        let base = (suggestedName as NSString).deletingPathExtension
        return Prepared(
            data: out as Data,
            filename: (base.isEmpty ? "photo" : base) + ".jpg",
            orientation: landscape ? "landscape" : "portrait"
        )
    }
}
