import CoreGraphics
import Foundation

/// How a photo is placed on the frame. Coordinates use a top-left origin.
struct PhotoEdit: Codable, Equatable, Sendable {
    /// Clockwise quarter turns, 0–3.
    var turns = 0
    var landscape: Bool
    /// Show the whole photo with white borders instead of filling the frame.
    var fit = false
    /// 1 just fills the frame; larger crops in further.
    var zoom = 1.0
    /// The point of the rotated photo at the middle of the frame, 0–1 on each axis.
    var centerX = 0.5
    var centerY = 0.5
    /// Optional so edits saved before adjustments existed still load.
    private var savedLook: PhotoLook?

    var look: PhotoLook {
        get { savedLook ?? .neutral }
        set { savedLook = newValue == .neutral ? nil : newValue }
    }

    init(landscape: Bool) { self.landscape = landscape }

    static let maxZoom = 5.0

    /// Auto-crop: fill the frame, in whichever orientation suits the photo.
    static func automatic(for image: CGImage) -> PhotoEdit {
        PhotoEdit(landscape: image.width > image.height)
    }

    var orientation: String { landscape ? "landscape" : "portrait" }

    mutating func rotate(clockwise: Bool) {
        turns = (turns + (clockwise ? 1 : 3)) % 4
        landscape.toggle()
        // Keep the same part of the photo in the middle.
        (centerX, centerY) = clockwise ? (1 - centerY, centerX) : (centerY, 1 - centerX)
    }

    mutating func resetCrop() {
        zoom = 1
        centerX = 0.5
        centerY = 0.5
    }

    /// Where to draw the rotated photo inside a frame of `frame` size.
    func imageRect(image: CGSize, frame: CGSize) -> CGRect {
        let sx = frame.width / image.width, sy = frame.height / image.height
        let scale = fit ? min(sx, sy) : max(sx, sy) * zoom
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        func origin(_ center: Double, _ length: CGFloat, _ frameLength: CGFloat) -> CGFloat {
            if fit || length <= frameLength { return (frameLength - length) / 2 }
            return min(0, max(frameLength - length, frameLength / 2 - center * length))
        }
        return CGRect(origin: CGPoint(x: origin(centerX, size.width, frame.width),
                                      y: origin(centerY, size.height, frame.height)), size: size)
    }

    /// Pulls the center back inside the range that keeps the frame filled.
    mutating func clamp(image: CGSize, frame: CGSize) {
        zoom = min(Self.maxZoom, max(1, zoom))
        guard !fit else { return }
        let r = imageRect(image: image, frame: frame)
        centerX = (frame.width / 2 - r.minX) / r.width
        centerY = (frame.height / 2 - r.minY) / r.height
    }
}

/// Full photos and their edits, kept on this Mac because the server only stores the cropped result.
enum OriginalStore {
    private static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PaperlessNative/Originals", isDirectory: true)
    }
    private static func photoURL(_ id: String) -> URL { directory.appendingPathComponent("\(id).photo") }
    private static func editURL(_ id: String) -> URL { directory.appendingPathComponent("\(id).json") }

    static func photo(for id: String) -> Data? { try? Data(contentsOf: photoURL(id)) }

    static func edit(for id: String) -> PhotoEdit? {
        (try? Data(contentsOf: editURL(id))).flatMap { try? JSONDecoder().decode(PhotoEdit.self, from: $0) }
    }

    static func save(id: String, photo: Data, edit: PhotoEdit) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: photoURL(id).path) {
            try photo.write(to: photoURL(id), options: .atomic)
        }
        try JSONEncoder().encode(edit).write(to: editURL(id), options: .atomic)
    }

    static func remove(id: String) {
        try? FileManager.default.removeItem(at: photoURL(id))
        try? FileManager.default.removeItem(at: editURL(id))
    }
}
