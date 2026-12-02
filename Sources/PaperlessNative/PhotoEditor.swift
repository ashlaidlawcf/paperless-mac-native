import SwiftUI

struct PhotoEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let paper: Paper
    let device: Device
    @State private var source: Data?
    @State private var image: CGImage?
    @State private var edit = PhotoEdit(landscape: false)
    @State private var initialEdit: PhotoEdit?
    @State private var hasOriginal = true
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if let image {
                    CropCanvas(image: image, frame: device.model, edit: $edit)
                } else if let error {
                    ContentUnavailableView("Can’t Edit This Photo", systemImage: "photo", description: Text(error))
                } else {
                    ProgressView()
                }
            }
            .frame(minWidth: 720, maxWidth: .infinity, minHeight: 340, maxHeight: .infinity)

            VStack(spacing: 10) {
                if image != nil {
                    EditorControls(edit: $edit)
                        .disabled(saving)
                    LookControls(look: $edit.look)
                        .disabled(saving)
                    if !hasOriginal {
                        Text("The full original isn’t on this Mac, so you can only edit the version already on the server.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red)
                    }
                }
                HStack {
                    Button("Auto-Crop") {
                        if let image {
                            let look = edit.look
                            edit = .automatic(for: image)
                            edit.look = look
                        }
                    }
                    .buttonStyle(.glass)
                    .help("Undo cropping and rotating, and fill the frame")
                    .disabled(image == nil || saving)
                    Spacer()
                    if saving { ProgressView().controlSize(.small) }
                    if !model.devicesShowing(paper).isEmpty {
                        Text("Saving also updates the frame").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Cancel", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(.glass)
                        .disabled(saving)
                    Button("Save", action: save)
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.glassProminent)
                        .disabled(image == nil || saving || edit == initialEdit)
                }
            }
            .padding(16)
        }
        .frame(idealWidth: 900, idealHeight: 780)
        .interactiveDismissDisabled(saving)
        .task { await load() }
    }

    private func load() async {
        do {
            let loaded = try await model.editableSource(for: paper)
            guard let cg = ImagePrep.load(loaded.data, maxPixel: 2000) else {
                error = "macOS can’t read this image."
                return
            }
            source = loaded.data
            hasOriginal = loaded.isOriginal
            edit = loaded.edit ?? .automatic(for: cg)
            initialEdit = edit
            image = cg
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save() {
        guard let source else { return }
        saving = true
        error = nil
        Task {
            do {
                try await model.saveEdit(edit, of: paper, source: source, device: device)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}

struct EditorControls: View {
    @Binding var edit: PhotoEdit

    var body: some View {
        HStack(spacing: 14) {
            Button { edit.rotate(clockwise: false) } label: {
                Label("Rotate Left", systemImage: "rotate.left").labelStyle(.iconOnly)
            }
            .help("Rotate left")
            .keyboardShortcut("l", modifiers: .command)
            Button { edit.rotate(clockwise: true) } label: {
                Label("Rotate Right", systemImage: "rotate.right").labelStyle(.iconOnly)
            }
            .help("Rotate right")
            .keyboardShortcut("r", modifiers: [.command, .option])

            Picker("Size", selection: $edit.fit) {
                Text("Fill").tag(false)
                Text("Fit").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Fill crops the photo to cover the frame. Fit shows the whole photo with white borders.")

            Picker("Orientation", selection: $edit.landscape) {
                Text("Tall").tag(false)
                Text("Wide").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Which way the frame hangs")

            HStack {
                Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
                Slider(value: $edit.zoom, in: 1...PhotoEdit.maxZoom)
                    .accessibilityLabel("Zoom")
                Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
            }
            .frame(maxWidth: 220)
            .disabled(edit.fit)
        }
        .buttonStyle(.glass)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }
}

/// The photo under a frame-shaped window. Drag to move it and pinch to zoom.
struct CropCanvas: View {
    let image: CGImage
    let frame: FrameModel
    @Binding var edit: PhotoEdit
    @State private var adjusted: CGImage?
    @State private var rotated: CGImage?
    @State private var dragStart: PhotoEdit?
    @State private var pinchStart: Double?

    var body: some View {
        GeometryReader { geo in
            let shown = rotated ?? image
            let imageSize = CGSize(width: shown.width, height: shown.height)
            let panel = frame.size(landscape: edit.landscape)
            let scale = min(geo.size.width * 0.8 / panel.width, geo.size.height * 0.85 / panel.height)
            let window = CGSize(width: panel.width * scale, height: panel.height * scale)
            let rect = edit.imageRect(image: imageSize, frame: window)
            let origin = CGPoint(x: (geo.size.width - window.width) / 2, y: (geo.size.height - window.height) / 2)

            ZStack(alignment: .topLeading) {
                Color(nsColor: .underPageBackgroundColor)
                if !edit.fit {
                    photo(shown, rect.offsetBy(dx: origin.x, dy: origin.y)).opacity(0.25)
                }
                ZStack(alignment: .topLeading) {
                    Color.white
                    photo(shown, rect)
                }
                .frame(width: window.width, height: window.height, alignment: .topLeading)
                .clipped()
                .overlay(Rectangle().strokeBorder(.white, lineWidth: 1.5))
                .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                .offset(x: origin.x, y: origin.y)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .onChanged { value in
                        guard !edit.fit else { return }
                        var start = dragStart ?? edit
                        if dragStart == nil {
                            start.clamp(image: imageSize, frame: window)
                            dragStart = start
                        }
                        var next = edit
                        next.centerX = start.centerX - value.translation.width / rect.width
                        next.centerY = start.centerY - value.translation.height / rect.height
                        next.clamp(image: imageSize, frame: window)
                        edit = next
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        guard !edit.fit else { return }
                        let start = pinchStart ?? edit.zoom
                        pinchStart = start
                        var next = edit
                        next.zoom = start * value.magnification
                        next.clamp(image: imageSize, frame: window)
                        edit = next
                    }
                    .onEnded { _ in pinchStart = nil }
            )
        }
        .onChange(of: edit.turns, initial: true) { _, turns in
            rotated = ImagePrep.rotate(adjusted ?? image, turns: turns)
        }
        .task(id: edit.look) {
            let look = edit.look, source = image
            let result = await Task.detached(priority: .userInitiated) { look.apply(to: source) }.value
            guard !Task.isCancelled, let result else { return }
            adjusted = result
            rotated = ImagePrep.rotate(result, turns: edit.turns)
        }
        .accessibilityLabel("Photo crop. Drag to move the photo.")
    }

    private func photo(_ image: CGImage, _ rect: CGRect) -> some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(.high)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
    }
}
