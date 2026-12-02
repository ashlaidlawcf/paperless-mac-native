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
        let edit: PhotoEdit
    }

    /// Reads any image macOS supports (HEIC, RAW, PNG…), upright.
    static func load(_ data: Data, maxPixel: Int = 6000) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    private static func makeContext(_ size: CGSize) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        return context
    }

    /// Rotates by clockwise quarter turns.
    static func rotate(_ image: CGImage, turns: Int) -> CGImage? {
        guard turns % 4 != 0 else { return image }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let size = turns % 2 == 0 ? CGSize(width: w, height: h) : CGSize(width: h, height: w)
        guard let context = makeContext(size) else { return nil }
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.rotate(by: -CGFloat(turns) * .pi / 2)
        context.draw(image, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        return context.makeImage()
    }

    /// Makes an sRGB JPEG at the frame's exact size; the server stretches any other shape.
    /// Without an edit, the photo is auto-cropped to fill the frame.
    static func prepare(data: Data, suggestedName: String, frame: FrameModel, edit: PhotoEdit? = nil) -> Prepared? {
        guard let loaded = load(data) else { return nil }
        let edit = edit ?? .automatic(for: loaded)
        guard let adjusted = edit.look.apply(to: loaded),
              let image = rotate(adjusted, turns: edit.turns) else { return nil }
        let size = frame.size(landscape: edit.landscape)
        guard let context = makeContext(size) else { return nil }
        var rect = edit.imageRect(image: CGSize(width: image.width, height: image.height), frame: size)
        rect.origin.y = size.height - rect.maxY // Core Graphics measures from the bottom.
        context.draw(image, in: rect)
        guard let result = context.makeImage() else { return nil }

        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, result, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        let base = (suggestedName as NSString).deletingPathExtension
        return Prepared(data: out as Data, filename: (base.isEmpty ? "photo" : base) + ".jpg", edit: edit)
    }
}
