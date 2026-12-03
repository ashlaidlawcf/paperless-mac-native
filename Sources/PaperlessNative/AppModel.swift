import AppKit
import Observation
import SwiftUI

enum SidebarItem: Hashable {
    case allPhotos
    case slideshows
    case frame(String)
}

struct UploadJob: Identifiable {
    let id = UUID()
    let name: String
    var state: State = .waiting
    enum State: Equatable { case waiting, uploading, done, failed(String) }
}

@MainActor
@Observable
final class AppModel {
    var apiKey: String {
        didSet { client.apiKey = apiKey }
    }
    let client: APIClient

    var organizations: [Organization] = []
    var selectedOrganizationID: String? {
        didSet {
            if oldValue != selectedOrganizationID {
                UserDefaults.standard.set(selectedOrganizationID, forKey: "selectedOrganization")
            }
        }
    }
    var devices: [Device] = []
    var papers: [Paper] = []
    var batteries: [String: BatteryStatus] = [:]
    var sidebarSelection: SidebarItem? = .allPhotos
    var isLoading = false
    var hasLoaded = false
    var errorMessage: String?
    var uploads: [UploadJob] = []
    var busyPaperIDs: Set<String> = []
    private var lastFrameTask: Task<Void, Error>?
    var importRequested = false

    init() {
        let key = Keychain.load()
        apiKey = key
        client = APIClient(apiKey: key)
        selectedOrganizationID = UserDefaults.standard.string(forKey: "selectedOrganization")
    }

    var hasKey: Bool { !apiKey.isEmpty }

    var selectedOrganization: Organization? {
        organizations.first { $0.id == selectedOrganizationID }
    }

    var currentPaperIDs: Set<String> { Set(devices.compactMap(\.paper)) }

    func device(id: String?) -> Device? { devices.first { $0.id == id } }
    func paper(id: String) -> Paper? { papers.first { $0.id == id } }

    func devicesShowing(_ paper: Paper) -> [Device] {
        devices.filter { $0.paper == paper.id }
    }

    var slideshows: [Paper] { papers.filter(\.isSlideshow) }

    /// Photos made for this frame, so each one matches its screen.
    func slideshowPhotoIDs(for device: Device?) -> [String] {
        guard let device else { return [] }
        return papers.filter { $0.isPhoto && $0.deviceId == device.id }.map(\.id)
    }

    func papers(for item: SidebarItem?) -> [Paper] {
        switch item {
        case .slideshows: return slideshows
        case .frame(let id): return papers.filter { $0.deviceId == id }
        case .allPhotos, .none: return papers.filter { !$0.isSlideshow }
        }
    }

    // MARK: Loading

    func saveKey(_ key: String) async {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.save(trimmed)
        apiKey = trimmed
        organizations = []
        devices = []
        papers = []
        hasLoaded = false
        await ImageLoader.shared.clear()
        await refresh()
    }

    func refresh() async {
        guard hasKey else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            organizations = try await client.organizations()
            if selectedOrganization == nil { selectedOrganizationID = organizations.first?.id }
            try await loadOrganizationContents()
            hasLoaded = true
        } catch {
            present(error)
        }
    }

    func switchOrganization(to id: String) async {
        selectedOrganizationID = id
        sidebarSelection = .allPhotos
        isLoading = true
        defer { isLoading = false }
        do { try await loadOrganizationContents() } catch { present(error) }
    }

    private func loadOrganizationContents() async throws {
        guard let org = selectedOrganizationID else { devices = []; papers = []; return }
        async let d = client.devices(organization: org)
        async let p = client.papers(organization: org)
        devices = try await d
        papers = try await p
        Task { await loadBatteries() }
    }

    /// Runs separately so a missing battery reading never blocks the library.
    private func loadBatteries() async {
        for device in devices {
            guard let status = try? await client.deviceStatus(id: device.id) else {
                batteries[device.id] = nil
                continue
            }
            var battery = BatteryStatus(kind: device.kind, deviceStatus: status)
            let key = "lastBatteryPercent-\(device.id)"
            if case .battery(let percent, _) = battery.state {
                UserDefaults.standard.set(percent, forKey: key)
            }
            battery.lastBatteryPercent = UserDefaults.standard.object(forKey: key) as? Int
            batteries[device.id] = battery
        }
    }

    func refreshFrameStatus() async { await loadBatteries() }

    /// Returns whether the new interval was saved.
    func setUpdateInterval(_ seconds: Int, for device: Device) async -> Bool {
        await changeSettings(of: device) { $0["sleepTime"] = .string(String(seconds)) }
    }

    /// Returns whether the schedule was saved.
    func setNightSleep(_ sleep: NightSleep, for device: Device) async -> Bool {
        await changeSettings(of: device) { $0["updateSchedule"] = sleep.schedule(updating: $0["updateSchedule"]) }
    }

    private func changeSettings(of device: Device, _ change: @escaping (inout [String: JSONValue]) -> Void) async -> Bool {
        do {
            try await serially {
                let meta = try await self.client.updateDeviceMeta(deviceID: device.id, change)
                if let i = self.devices.firstIndex(where: { $0.id == device.id }) { self.devices[i].meta = meta }
            }
            return true
        } catch {
            present(error)
            return false
        }
    }

    private func reloadQuietly() async {
        try? await loadOrganizationContents()
    }

    func present(_ error: Error) {
        if (error as? URLError)?.code == .cancelled { return }
        errorMessage = error.localizedDescription
    }

    // MARK: Importing

    /// Default frame for imports: the selected frame, else the only frame.
    var defaultImportDevice: Device? {
        if case .frame(let id) = sidebarSelection, let d = device(id: id) { return d }
        return devices.count == 1 ? devices.first : nil
    }

    func importFiles(_ urls: [URL], to device: Device, showOnFrame: Bool = true) async {
        let items: [(String, () -> Data?)] = urls.map { url in
            (url.lastPathComponent, {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try? Data(contentsOf: url)
            })
        }
        await importItems(items, to: device)
    }

    func importData(_ items: [(name: String, data: Data)], to device: Device) async {
        await importItems(items.map { item in (item.name, { item.data }) }, to: device)
    }

    private func importItems(_ items: [(String, () -> Data?)], to device: Device) async {
        guard let org = selectedOrganizationID else { return }
        let jobs = items.map { UploadJob(name: $0.0) }
        uploads.append(contentsOf: jobs)

        for (job, item) in zip(jobs, items) {
            setJob(job.id, .uploading)
            do {
                guard let raw = item.1(),
                      let prepared = ImagePrep.prepare(data: raw, suggestedName: item.0, frame: device.model) else {
                    throw APIError.http(0, "“\(item.0)” isn’t an image macOS can read.")
                }
                let meta: JSONValue = .object([
                    "id": .string(UUID().uuidString.lowercased()),
                    "lut": .string("default"),
                    "orientation": .string(prepared.edit.orientation),
                    "frameKind": .string(device.kind ?? "epd7"),
                ])
                let body = PaperBody(
                    name: (item.0 as NSString).deletingPathExtension,
                    deviceId: device.id, kind: "image", meta: meta, organization: org
                )
                try await serially {
                    try await self.addWithoutShowing(body, prepared: prepared, source: raw, device: device)
                }
                setJob(job.id, .done)
            } catch {
                setJob(job.id, .failed(error.localizedDescription))
            }
        }
        await reloadQuietly()
        // Let finished jobs linger briefly so the user sees them complete.
        try? await Task.sleep(for: .seconds(3))
        uploads.removeAll { job in jobs.contains { $0.id == job.id } && job.state == .done }
    }

    private func addWithoutShowing(_ body: PaperBody, prepared: ImagePrep.Prepared, source: Data, device: Device) async throws {
        try await preservingPicture(on: device.id, org: body.organization) { uploadStarting in
            let paper = try await self.client.createPaper(body)
            uploadStarting()
            // Sending only `picture` lets the server dither for the panel.
            try await self.client.uploadImage(paperId: paper.id, files: [
                .init(field: "picture", filename: prepared.filename, mimeType: "image/jpeg", data: prepared.data)
            ])
            // Only needed for later edits, so a full disk shouldn't fail the upload.
            try? OriginalStore.save(id: paper.id, photo: source, edit: prepared.edit)
        }
    }

    /// The server pushes every uploaded photo to the frame, so put the previous picture
    /// back straight away. An empty frame has nothing to put back and shows the new photo.
    private func preservingPicture(on deviceID: String, org: String, _ work: (_ uploadStarting: () -> Void) async throws -> Void) async throws {
        let before = try await client.devices(organization: org).first { $0.id == deviceID }?.paper
        var previousPNG: Data?
        if let before {
            // Fetched first: without it the frame couldn't be restored, so don't upload at all.
            previousPNG = try await client.download(client.signedImageURL(paperId: before, kind: ".png"))
        }
        var uploadStarted = false
        let result: Result<Void, Error>
        do {
            try await keepingCurrentPaper(on: deviceID) {
                try await work { uploadStarted = true }
            }
            result = .success(())
        } catch {
            result = .failure(error)
        }
        if uploadStarted, let previousPNG {
            do {
                try await client.uploadToDevice(id: deviceID, devicePNG: previousPNG)
            } catch {
                throw APIError.http(0, "The app couldn’t put the previous picture back on the frame. Use Show on Frame to choose a picture.")
            }
        }
        try result.get()
        if let before {
            let after = try await client.devices(organization: org).first { $0.id == deviceID }?.paper
            if after != before {
                throw APIError.http(0, "The photo was saved, but the server marked it as the current picture. Use Show on Frame to choose a picture.")
            }
        }
    }

    // MARK: Editing

    /// The full original if this Mac has it, otherwise the server's copy.
    func editableSource(for paper: Paper) async throws -> (data: Data, edit: PhotoEdit?, isOriginal: Bool) {
        if let data = OriginalStore.photo(for: paper.id) {
            return (data, OriginalStore.edit(for: paper.id), true)
        }
        for kind in ["original.jpg", "original.png"] {
            if let url = try? await client.signedImageURL(paperId: paper.id, kind: kind),
               let data = try? await client.download(url) { return (data, nil, false) }
        }
        throw APIError.http(0, "The photo couldn’t be downloaded.")
    }

    /// Re-renders the photo. If it's on display the frame updates too; otherwise the frame is left alone.
    func saveEdit(_ edit: PhotoEdit, of paper: Paper, source: Data, device: Device) async throws {
        guard let org = paper.organization ?? selectedOrganizationID,
              let prepared = ImagePrep.prepare(data: source, suggestedName: paper.displayName, frame: device.model, edit: edit) else {
            throw APIError.http(0, "The edited photo couldn’t be created.")
        }
        // Keep the source before the server's copy is replaced by the edited one.
        let previousEdit = OriginalStore.edit(for: paper.id)
        try OriginalStore.save(id: paper.id, photo: source, edit: edit)
        busyPaperIDs.insert(paper.id)
        defer { busyPaperIDs.remove(paper.id) }
        do {
            try await serially {
                func upload(force: Bool) async throws {
                    try await self.client.uploadImage(
                        paperId: paper.id,
                        files: [.init(field: "picture", filename: "photo.jpg", mimeType: "image/jpeg", data: prepared.data)],
                        settings: .object(["orientation": .string(edit.orientation)]),
                        forceUpload: force)
                }
                let current = try await self.client.devices(organization: org).first { $0.id == device.id }?.paper
                if current == paper.id {
                    try await upload(force: true)
                } else {
                    try await self.preservingPicture(on: device.id, org: org) { uploadStarting in
                        uploadStarting()
                        try await upload(force: false)
                    }
                }
            }
        } catch {
            // Never remove the photo here: the server may already have replaced its own copy.
            if let previousEdit { try? OriginalStore.save(id: paper.id, photo: source, edit: previousEdit) }
            await reloadQuietly()
            throw error
        }
        await reloadQuietly()
    }

    /// Runs changes that can affect a frame's picture one at a time, so restoring the
    /// previous picture can't overwrite one chosen in the meantime.
    private func serially(_ work: @escaping @MainActor () async throws -> Void) async throws {
        let previous = lastFrameTask
        let task = Task { @MainActor in
            _ = await previous?.result
            try await work()
        }
        lastFrameTask = task
        try await task.value
    }

    private func setJob(_ id: UUID, _ state: UploadJob.State) {
        if let i = uploads.firstIndex(where: { $0.id == id }) { uploads[i].state = state }
    }

    func dismissFailedUploads() {
        uploads.removeAll { if case .failed = $0.state { return true }; return false }
    }

    // MARK: Actions

    /// Makes this paper the one the frame shows at its next wake-up.
    func showOnFrame(_ paper: Paper) async {
        busyPaperIDs.insert(paper.id)
        defer { busyPaperIDs.remove(paper.id) }
        try? await serially { await self.sendToFrame(paper) }
    }

    private func sendToFrame(_ paper: Paper) async {
        do {
            // Uploading alone doesn't change the frame's current paper; saving the paper does.
            func makeCurrent() async throws {
                try await client.updatePaper(id: paper.id, body(for: paper, name: paper.name, meta: paper.meta))
            }
            if paper.isPhoto {
                // Re-send the stored images: device-ready .png as-is, original kept for edits.
                let devicePNG = try await client.download(client.signedImageURL(paperId: paper.id, kind: ".png"))
                var files: [APIClient.UploadFile] = []
                var original: (Data, String)?
                for kind in ["original.jpg", "original.png"] {
                    if let url = try? await client.signedImageURL(paperId: paper.id, kind: kind),
                       let data = try? await client.download(url) {
                        original = (data, kind); break
                    }
                }
                if let original {
                    files.append(.init(field: "picture", filename: original.1,
                                       mimeType: original.1.hasSuffix("jpg") ? "image/jpeg" : "image/png", data: original.0))
                }
                files.append(.init(field: "pictureDevice", filename: "device.png", mimeType: "image/png", data: devicePNG))
                try await makeCurrent()
                try await client.uploadImage(paperId: paper.id, files: files, forceUpload: true)
            } else {
                // Slideshows and integrations are rendered server-side.
                try await makeCurrent()
                try await client.uploadImage(paperId: paper.id, files: [], forceUpload: true)
            }
            await reloadQuietly()
        } catch {
            present(error)
        }
    }

    func rename(_ paper: Paper, to name: String) async {
        try? await serially { await self.saveName(paper, name) }
    }

    private func saveName(_ paper: Paper, _ name: String) async {
        do {
            try await keepingCurrentPaper(on: paper.deviceId) {
                try await client.updatePaper(id: paper.id, body(for: paper, name: name, meta: paper.meta))
            }
            if let i = papers.firstIndex(where: { $0.id == paper.id }) { papers[i].name = name }
        } catch { present(error) }
    }

    func delete(_ ids: Set<String>) async {
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for id in ids { group.addTask { try await self.client.deletePaper(id: id); OriginalStore.remove(id: id) } }
                try await group.waitForAll()
            }
        } catch { present(error) }
        papers.removeAll { ids.contains($0.id) }
        await reloadQuietly()
    }

    func createSlideshow(named name: String, with ids: [String], on device: Device, shuffle: Bool, showNow: Bool) async {
        try? await serially { await self.saveNewSlideshow(named: name, with: ids, on: device, shuffle: shuffle, showNow: showNow) }
    }

    private func saveNewSlideshow(named name: String, with ids: [String], on device: Device, shuffle: Bool, showNow: Bool) async {
        guard let org = selectedOrganizationID else { return }
        let photos = ids.compactMap(paper(id:)).filter { !$0.isSlideshow }
        let orientation = photos.first?.orientation ?? "portrait"
        var meta: [String: JSONValue] = [
            "id": .string(UUID().uuidString.lowercased()),
            "lut": .string("default"),
            "orientation": .string(orientation),
            "frameKind": .string(device.kind ?? "epd7"),
            "deviceId": .string(device.id),
            "selectedPapers": .object(Dictionary(uniqueKeysWithValues: photos.map { ($0.id, JSONValue.bool(true)) })),
            "currentSlide": .number(0),
        ]
        if shuffle { meta["order"] = .string("random") }
        do {
            let newShow = PaperBody(
                name: name.isEmpty ? nil : name, deviceId: device.id, kind: "slides", meta: .object(meta), organization: org)
            if showNow {
                let show = try await client.createPaper(newShow)
                try await client.uploadImage(paperId: show.id, files: [])
            } else {
                try await keepingCurrentPaper(on: device.id) {
                    _ = try await client.createPaper(newShow)
                }
            }
            await reloadQuietly()
            sidebarSelection = .slideshows
        } catch { present(error) }
    }

    func updateSlideshow(_ slideshow: Paper, ids: [String], shuffle: Bool) async {
        try? await serially { await self.saveSlideshow(slideshow, ids: ids, shuffle: shuffle) }
    }

    private func saveSlideshow(_ slideshow: Paper, ids: [String], shuffle: Bool) async {
        var meta = slideshow.meta?.objectValue ?? [:]
        meta["selectedPapers"] = .object(Dictionary(uniqueKeysWithValues: ids.map { ($0, JSONValue.bool(true)) }))
        if shuffle { meta["order"] = .string("random") } else { meta["order"] = nil }
        if case .number? = meta["currentSlide"] {} else { meta["currentSlide"] = .number(0) }
        do {
            try await keepingCurrentPaper(on: slideshow.deviceId) {
                try await client.updatePaper(id: slideshow.id, body(for: slideshow, name: slideshow.name, meta: .object(meta)))
            }
            // Uploading moves to the next photo, so a shuffle change alone doesn't upload.
            if Set(ids) != Set(slideshow.slideshowPaperIDs), devicesShowing(slideshow).isEmpty == false {
                try await client.uploadImage(paperId: slideshow.id, files: [])
            }
            await reloadQuietly()
        } catch { present(error) }
    }

    func addToSlideshow(_ slideshow: Paper, ids: Set<String>) async {
        let merged = Array(Set(slideshow.slideshowPaperIDs).union(ids.filter { paper(id: $0)?.isSlideshow == false }))
        await updateSlideshow(slideshow, ids: merged, shuffle: slideshow.isShuffled)
    }

    /// The server makes any paper it creates or updates the frame's current one, even for a
    /// rename. After such an edit, re-save the previously current paper to put it back.
    private func keepingCurrentPaper(on deviceID: String?, _ edit: () async throws -> Void) async throws {
        guard let org = selectedOrganizationID, let deviceID else { return try await edit() }
        let before = try await client.devices(organization: org).first { $0.id == deviceID }?.paper
        // Put the previous paper back even if the edit failed partway.
        let result: Result<Void, Error>
        do { try await edit(); result = .success(()) } catch { result = .failure(error) }
        try await restoreCurrentPaper(before, on: deviceID, org: org)
        try result.get()
    }

    private func restoreCurrentPaper(_ before: String?, on deviceID: String, org: String) async throws {
        guard let before else { return }
        let after = try await client.devices(organization: org).first { $0.id == deviceID }?.paper
        guard after != before,
              let previous = try await client.papers(organization: org).first(where: { $0.id == before }),
              previous.deviceId == deviceID else { return }
        try await client.updatePaper(id: previous.id, body(for: previous, name: previous.name, meta: previous.meta))
    }

    private func body(for paper: Paper, name: String?, meta: JSONValue?) -> PaperBody {
        PaperBody(
            name: name,
            deviceId: paper.deviceId ?? "",
            kind: paper.kind ?? "image",
            meta: meta ?? .object([:]),
            organization: paper.organization ?? selectedOrganizationID ?? ""
        )
    }

    func events(for device: Device) async -> [DeviceEvent] {
        (try? await client.events(deviceId: device.id)) ?? []
    }
}
