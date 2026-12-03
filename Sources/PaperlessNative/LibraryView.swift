import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(AppModel.self) private var model

    @State private var selection: Set<String> = []
    @State private var previewPaper: Paper?
    @State private var editingPaper: Paper?
    @State private var renamingPaper: Paper?
    @State private var renameText = ""
    @State private var confirmDelete = false
    @State private var newSlideshowIDs: [String]?
    @State private var makingLibrarySlideshow = false
    @State private var showPhotosLibrary = false
    @State private var choosingFiles = false
    @State private var pendingImport: PendingImport?
    @State private var isDropTargeted = false
    @FocusState private var gridFocused: Bool
    @AppStorage("photoSize") private var photoSize = 170.0
    @State private var pinchStartSize: Double?

    enum PendingImport {
        case files([URL])
        case data([(name: String, data: Data)])
    }

    private var item: SidebarItem? { model.sidebarSelection }
    private var entries: [Paper] { model.papers(for: item) }

    private var currentFrameID: String? {
        if case .frame(let id) = item { return id }
        return nil
    }

    private var canMakeLibrarySlideshow: Bool {
        let devices = currentFrameID.flatMap { model.device(id: $0) }.map { [$0] } ?? model.devices
        return devices.contains { !model.slideshowPhotoIDs(for: $0).isEmpty }
    }

    private var title: String {
        switch item {
        case .slideshows: return "Slideshows"
        case .frame(let id): return model.device(id: id)?.displayName ?? "Frame"
        default: return "All Photos"
        }
    }

    var body: some View {
        @Bindable var model = model
        Group {
            if entries.isEmpty {
                emptyState
            } else {
                grid
            }
        }
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .glassEffect(.clear.tint(.accentColor.opacity(0.15)), in: .rect(cornerRadius: 12))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let images = urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) ?? false }
            guard !images.isEmpty else { return false }
            beginImport(.files(images))
            return true
        } isTargeted: { isDropTargeted = $0 }
        .safeAreaInset(edge: .bottom) { UploadStatusBar() }
        .toolbar { toolbar }
        .onChange(of: model.importRequested, initial: true) { _, requested in
            guard requested else { return }
            model.importRequested = false
            guard !choosingFiles else { return }
            choosingFiles = true
            Task {
                let urls = await FilePicker.chooseImages()
                choosingFiles = false
                if !urls.isEmpty { beginImport(.files(urls)) }
            }
        }
        .sheet(isPresented: $showPhotosLibrary) {
            PhotosLibrarySheet { items in
                Task {
                    var loaded: [(name: String, data: Data)] = []
                    for (i, item) in items.enumerated() {
                        if let data = try? await item.loadTransferable(type: Data.self) {
                            loaded.append((name: "Photo \(i + 1)", data: data))
                        }
                    }
                    if loaded.count < items.count {
                        model.errorMessage = "Some photos couldn’t be loaded from your Photos library."
                    }
                    if !loaded.isEmpty { beginImport(.data(loaded)) }
                }
            }
        }
        .onChange(of: model.sidebarSelection) { selection = [] }
        .confirmationDialog("Which frame should these photos go to?",
                            isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } })) {
            ForEach(model.devices) { device in
                Button(device.displayName) { runImport(to: device) }
            }
        }
        .confirmationDialog(deleteTitle, isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                let ids = selection
                selection = []
                Task { await model.delete(ids) }
            }
        } message: {
            Text("This removes them from your paperlesspaper library. This can’t be undone.")
        }
        .sheet(item: $previewPaper) { paper in
            if paper.isSlideshow {
                SlideshowEditor(slideshow: paper)
            } else {
                PaperPreview(paper: paper)
            }
        }
        .sheet(item: $editingPaper) { paper in
            if let device = model.device(id: paper.deviceId) {
                PhotoEditor(paper: paper, device: device)
            }
        }
        .sheet(item: $renamingPaper) { paper in
            RenameSheet(name: paper.name ?? "") { name in
                Task { await model.rename(paper, to: name) }
            }
        }
        .sheet(isPresented: Binding(get: { newSlideshowIDs != nil }, set: { if !$0 { newSlideshowIDs = nil } })) {
            NewSlideshowSheet(photoIDs: newSlideshowIDs ?? [])
        }
        .sheet(isPresented: $makingLibrarySlideshow) {
            NewSlideshowSheet(photoIDs: nil, preferredDeviceID: currentFrameID)
        }
    }

    private var subtitle: String {
        let n = entries.count
        if item == .slideshows { return n == 1 ? "1 slideshow" : "\(n) slideshows" }
        return n == 1 ? "1 item" : "\(n) items"
    }

    private var deleteTitle: String {
        selection.count == 1 ? "Delete this item?" : "Delete \(selection.count) items?"
    }

    // MARK: Grid

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: photoSize, maximum: photoSize * 1.4), spacing: 22)], spacing: 26) {
                ForEach(entries) { paper in
                    PaperCell(paper: paper, isSelected: selection.contains(paper.id), large: photoSize > 280)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { previewPaper = paper }
                        .onTapGesture { tap(paper) }
                        .contextMenu { contextMenu(for: paper) }
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.0001))
        .onTapGesture { selection = [] }
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    let start = pinchStartSize ?? photoSize
                    pinchStartSize = start
                    photoSize = min(600, max(90, start * value.magnification))
                }
                .onEnded { _ in pinchStartSize = nil }
        )
        .focusable()
        .focusEffectDisabled()
        .focused($gridFocused)
        .onKeyPress(.space) {
            guard selection.count == 1, let p = model.paper(id: selection.first!) else { return .ignored }
            previewPaper = p
            return .handled
        }
        .onDeleteCommand { if !selection.isEmpty { confirmDelete = true } }
        .onAppear { gridFocused = true }
    }

    private func tap(_ paper: Paper) {
        gridFocused = true
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            if selection.contains(paper.id) { selection.remove(paper.id) } else { selection.insert(paper.id) }
        } else if mods.contains(.shift), let anchor = selection.first,
                  let a = entries.firstIndex(where: { $0.id == anchor }),
                  let b = entries.firstIndex(where: { $0.id == paper.id }) {
            selection = Set(entries[min(a, b)...max(a, b)].map(\.id))
        } else {
            selection = [paper.id]
        }
    }

    private func targets(for paper: Paper) -> Set<String> {
        selection.contains(paper.id) ? selection : [paper.id]
    }

    @ViewBuilder
    private func contextMenu(for paper: Paper) -> some View {
        let ids = targets(for: paper)
        let device = model.device(id: paper.deviceId)
        Button {
            Task { await model.showOnFrame(paper) }
        } label: {
            Label(device.map { "Show on “\($0.displayName)”" } ?? "Show on Frame", systemImage: "photo.artframe")
        }
        .disabled(ids.count > 1 || device == nil)

        Button {
            previewPaper = paper
        } label: {
            Label(paper.isSlideshow ? "Edit Slideshow…" : "Quick Look", systemImage: paper.isSlideshow ? "slider.horizontal.3" : "eye")
        }

        Divider()

        if !paper.isSlideshow {
            Button {
                newSlideshowIDs = Array(ids)
            } label: {
                Label("New Slideshow with \(ids.count == 1 ? "Photo" : "\(ids.count) Photos")…", systemImage: "play.rectangle.on.rectangle")
            }
            if !model.slideshows.isEmpty {
                Menu("Add to Slideshow") {
                    ForEach(model.slideshows) { show in
                        Button(show.displayName) { Task { await model.addToSlideshow(show, ids: ids) } }
                    }
                }
            }
            Divider()
        }

        if paper.kind == "image" {
            Button("Edit Photo…") { editingPaper = paper }
                .disabled(ids.count > 1 || device == nil)
        }
        Button("Rename…") {
            renameText = paper.name ?? ""
            renamingPaper = paper
        }
        .disabled(ids.count > 1)

        Button(role: .destructive) {
            selection = ids
            confirmDelete = true
        } label: {
            Label(ids.count == 1 ? "Delete" : "Delete \(ids.count) Items", systemImage: "trash")
        }
    }

    // MARK: Empty state

    @ViewBuilder
    private var emptyState: some View {
        if item == .slideshows {
            ContentUnavailableView {
                Label("No Slideshows", systemImage: "play.rectangle.on.rectangle")
            } description: {
                Text("Use every photo on a frame, or select some photos, Control-click, and choose New Slideshow.")
            } actions: {
                Button("Use All Photos…") { makingLibrarySlideshow = true }
                    .buttonStyle(.glassProminent)
                    .disabled(!canMakeLibrarySlideshow)
            }
        } else if model.devices.isEmpty {
            ContentUnavailableView {
                Label("No Frames", systemImage: "photo.artframe")
            } description: {
                Text("Set up your frame in the paperlesspaper app first. It will appear here after that.")
            } actions: {
                Button("Refresh") { Task { await model.refresh() } }
                    .buttonStyle(.glass)
            }
        } else {
            ContentUnavailableView {
                Label("Drop Photos Here", systemImage: "square.and.arrow.down.on.square")
            } description: {
                Text("Drag photos from Finder or Photos to add them to your library, then choose which one to show. They’re resized and dithered for the e-ink panel automatically.")
            } actions: {
                Button("Choose Photos…") { model.importRequested = true }
                    .buttonStyle(.glassProminent)
            }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if model.isLoading {
                ProgressView().controlSize(.small)
            }
            if selection.count == 1, let p = model.paper(id: selection.first!), model.device(id: p.deviceId) != nil {
                Button {
                    Task { await model.showOnFrame(p) }
                } label: {
                    Label("Show on Frame", systemImage: "photo.artframe")
                }
                .help("Show the selected photo on its frame at the next wake-up")
                if p.kind == "image" {
                    Button {
                        editingPaper = p
                    } label: {
                        Label("Edit Photo", systemImage: "crop.rotate")
                    }
                    .keyboardShortcut("e")
                    .help("Crop, rotate, or fit the photo (⌘E)")
                }
            }
            Button {
                makingLibrarySlideshow = true
            } label: {
                Label("Slideshow with All Photos", systemImage: "play.rectangle.on.rectangle")
            }
            .help("Make a slideshow from every photo on a frame")
            .disabled(!canMakeLibrarySlideshow)
            Button {
                showPhotosLibrary = true
            } label: {
                Label("Photos Library", systemImage: "photo.stack")
            }
            .help("Add photos from your Photos library")
            .disabled(model.devices.isEmpty)
            Button {
                model.importRequested = true
            } label: {
                Label("Import", systemImage: "plus")
            }
            .help("Import photos from files (⇧⌘I)")
            .disabled(model.devices.isEmpty)
        }
    }

    // MARK: Import

    private func beginImport(_ pending: PendingImport) {
        if let device = model.defaultImportDevice {
            pendingImport = pending
            runImport(to: device)
        } else if model.devices.isEmpty {
            model.errorMessage = "There are no frames in this organization yet."
        } else {
            pendingImport = pending
        }
    }

    private func runImport(to device: Device) {
        guard let pending = pendingImport else { return }
        pendingImport = nil
        Task {
            switch pending {
            case .files(let urls): await model.importFiles(urls, to: device)
            case .data(let items): await model.importData(items, to: device)
            }
        }
    }
}

// MARK: - Cell

struct PaperCell: View {
    @Environment(AppModel.self) private var model
    let paper: Paper
    let isSelected: Bool
    /// Big enough that the small thumbnail would look blurry.
    var large = false

    var body: some View {
        let showing = model.devicesShowing(paper)
        VStack(spacing: 8) {
            FramedImage(paper: paper, kind: large ? "original" : "thumbnail.jpg", mat: 6)
                .overlay(alignment: .topLeading) {
                    if !showing.isEmpty {
                        Label("On Display", systemImage: "dot.radiowaves.left.and.right")
                            .font(.caption2.weight(.semibold))
                            .labelStyle(.titleAndIcon)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .foregroundStyle(.white)
                            .glassEffect(.regular.tint(.green), in: .capsule)
                            .padding(6)
                            .help("Showing on \(showing.map(\.displayName).formatted())")
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if paper.isSlideshow {
                        Label("\(paper.slideshowPaperIDs.count)", systemImage: "play.rectangle.on.rectangle.fill")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .glassEffect(.regular, in: .capsule)
                            .padding(6)
                    }
                }
                .overlay {
                    if model.busyPaperIDs.contains(paper.id) {
                        ProgressView().controlSize(.small)
                            .padding(10)
                            .glassEffect(.regular, in: .circle)
                    }
                }
                .padding(5)
                .background {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(isSelected ? Color.accentColor.opacity(0.18) : .clear)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2.5)
                }

            VStack(spacing: 2) {
                Text(paper.displayName)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 6)
                    .background(isSelected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(isSelected ? .white : .primary)
                if let date = paper.updatedDate {
                    Text(date, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// An image presented like a print in a frame: white mat, thin edge, soft shadow,
/// with the aspect ratio of the frame it belongs to.
struct FramedImage: View {
    @Environment(AppModel.self) private var model
    let paper: Paper
    /// A stored image kind, or "original" for the undithered photo (dithered if there isn't one).
    let kind: String
    var mat: CGFloat = 0
    @State private var image: NSImage?
    @State private var failed = false

    private var aspect: CGFloat {
        let m = model.device(id: paper.deviceId)?.model ?? FrameModel(kind: nil)
        let w = CGFloat(m.width), h = CGFloat(m.height)
        return paper.orientation == "landscape" ? w / h : h / w
    }

    var body: some View {
        ZStack {
            Rectangle().fill(Color(white: 0.97))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(kind == ".png" ? .none : .high)
                    .aspectRatio(contentMode: .fit)
                    .padding(mat)
            } else if failed {
                Image(systemName: paper.isSlideshow ? "play.rectangle.on.rectangle" : "photo")
                    .font(.largeTitle)
                    .foregroundStyle(.tertiary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)
        .task(id: "\(paper.id)-\(paper.imageVersion)-\(kind)") {
            failed = false
            var loaded: NSImage?
            for k in kind == "original" ? ["original.jpg", "original.png", ".png"] : [kind] {
                loaded = await ImageLoader.shared.image(for: paper, kind: k, client: model.client)
                if loaded != nil || Task.isCancelled { break }
            }
            guard !Task.isCancelled else { return }
            image = loaded
            failed = loaded == nil
        }
    }
}

// MARK: - Upload status

struct UploadStatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let jobs = model.uploads
        if !jobs.isEmpty {
            let done = jobs.filter { $0.state == .done }.count
            let failed = jobs.filter { if case .failed = $0.state { return true }; return false }
            let active = jobs.first { $0.state == .uploading }
            HStack(spacing: 10) {
                if let active {
                    ProgressView(value: Double(done + failed.count), total: Double(jobs.count))
                        .frame(width: 120)
                    Text("Adding “\(active.name)”…")
                        .lineLimit(1)
                } else if failed.isEmpty {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(done == 1 ? "1 photo added" : "\(done) photos added")
                }
                if !failed.isEmpty {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(failed.count == 1 ? "1 photo couldn’t be uploaded." : "\(failed.count) photos couldn’t be uploaded.")
                        .help(failed.compactMap { if case .failed(let m) = $0.state { return "\($0.name): \(m)" }; return nil }.joined(separator: "\n"))
                    if active == nil {
                        Button("Dismiss") { model.dismissFailedUploads() }
                            .controlSize(.small)
                            .buttonStyle(.glass)
                    }
                }
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
            .padding(12)
        }
    }
}
