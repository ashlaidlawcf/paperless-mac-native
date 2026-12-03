import SwiftUI

struct PaperPreview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let paper: Paper
    @State private var mode: Mode = .frame

    enum Mode: String, CaseIterable { case frame = "On Frame", original = "Original" }

    var body: some View {
        let device = model.device(id: paper.deviceId)
        VStack(spacing: 0) {
            ZStack {
                Color(nsColor: .underPageBackgroundColor)
                Group {
                    switch mode {
                    case .frame: FramedImage(paper: paper, kind: ".png")
                    case .original: OriginalImage(paper: paper)
                    }
                }
                .padding(28)
            }
            .frame(minWidth: 560, minHeight: 460)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(paper.displayName).font(.headline)
                    if let device {
                        Text("\(device.displayName) · \(paper.orientation.capitalized)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button("Show on Frame") {
                    Task { await model.showOnFrame(paper) }
                    dismiss()
                }
                .disabled(device == nil)
                .buttonStyle(.glass)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
            }
            .padding(14)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .padding(12)
            .background(Color(nsColor: .underPageBackgroundColor))
        }
        .onKeyPress(.space) { dismiss(); return .handled }
    }
}

/// The untouched source image (no frame aspect, no dithering).
struct OriginalImage: View {
    @Environment(AppModel.self) private var model
    let paper: Paper
    @State private var image: NSImage?
    @State private var loading = true

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
            } else if loading {
                ProgressView()
            } else {
                ContentUnavailableView("Original Not Available", systemImage: "photo")
            }
        }
        .task {
            for kind in ["original.jpg", "original.png"] {
                if let img = await ImageLoader.shared.image(for: paper, kind: kind, client: model.client) {
                    image = img; break
                }
            }
            loading = false
        }
    }
}

struct RenameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var name: String
    let onSave: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename").font(.headline)
            TextField("Name", text: $name)
                .glassField()
                .frame(width: 300)
                .onSubmit(save)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.glass)
                Button("Rename", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
    }

    private func save() {
        onSave(name.trimmingCharacters(in: .whitespaces))
        dismiss()
    }
}

struct NewSlideshowSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Nil makes a slideshow of every photo on the chosen frame.
    let photoIDs: [String]?
    var preferredDeviceID: String?
    @State private var name = ""
    @State private var deviceID: String?
    @State private var shuffle = false
    @State private var showNow = true
    @State private var saving = false

    private var ids: [String] { photoIDs ?? model.slideshowPhotoIDs(for: model.device(id: deviceID)) }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name, prompt: Text(photoIDs == nil ? "All Photos" : "Slideshow"))
                Picker("Frame", selection: $deviceID) {
                    ForEach(model.devices) { Text($0.displayName).tag(Optional($0.id)) }
                }
                Toggle("Shuffle", isOn: $shuffle)
                Toggle("Start showing it now", isOn: $showNow)
            } header: {
                Text(photoIDs == nil ? "New Slideshow with All Photos" : "New Slideshow")
            } footer: {
                Text("\(ids.count) photo\(ids.count == 1 ? "" : "s"). The frame moves to the next photo each time it wakes up.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.glass)
                Button("Create") {
                    guard let device = model.device(id: deviceID) else { return }
                    saving = true
                    Task {
                        await model.createSlideshow(named: name.isEmpty && photoIDs == nil ? "All Photos" : name, with: ids, on: device, shuffle: shuffle, showNow: showNow)
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
                .disabled(deviceID == nil || ids.isEmpty || saving)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .onAppear {
            let firstDevice = photoIDs?.compactMap { model.paper(id: $0)?.deviceId }.first
            deviceID = firstDevice ?? preferredDeviceID ?? model.devices.first { !model.slideshowPhotoIDs(for: $0).isEmpty }?.id ?? model.devices.first?.id
        }
    }
}

struct SlideshowEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let slideshow: Paper
    @State private var ids: [String] = []
    @State private var shuffle = false
    @State private var saving = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                if ids.isEmpty {
                    ContentUnavailableView("No Photos", systemImage: "photo.on.rectangle",
                                           description: Text("Add photos from the library with Add to Slideshow."))
                        .padding(.top, 40)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120, maximum: 160), spacing: 16)], spacing: 16) {
                    ForEach(ids, id: \.self) { id in
                        if let paper = model.paper(id: id) {
                            FramedImage(paper: paper, kind: "thumbnail.jpg", mat: 6)
                                .overlay(alignment: .topTrailing) {
                                    Button {
                                        ids.removeAll { $0 == id }
                                    } label: {
                                        Label("Remove from slideshow", systemImage: "xmark")
                                            .labelStyle(.iconOnly)
                                    }
                                    .buttonStyle(.glass)
                                    .buttonBorderShape(.circle)
                                    .controlSize(.small)
                                    .padding(4)
                                    .help("Remove from slideshow")
                                }
                        }
                    }
                }
                .padding(18)
            }
            .frame(minWidth: 560, minHeight: 480)
        }
        .safeAreaBar(edge: .top) {
            HStack {
                VStack(alignment: .leading) {
                    Text(slideshow.displayName).font(.headline)
                    Text("\(ids.count) photo\(ids.count == 1 ? "" : "s") · Control-click photos in the library to add more")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Shuffle", isOn: $shuffle)
                    .toggleStyle(.switch)
            }
            .padding(14)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .padding(12)
        }
        .safeAreaBar(edge: .bottom) {
            HStack {
                Button("Show on Frame") {
                    Task { await model.showOnFrame(slideshow) }
                    dismiss()
                }
                .disabled(model.device(id: slideshow.deviceId) == nil)
                .buttonStyle(.glass)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.glass)
                Button("Save") {
                    saving = true
                    Task {
                        await model.updateSlideshow(slideshow, ids: ids, shuffle: shuffle)
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
                .disabled(saving || (Set(ids) == Set(slideshow.slideshowPaperIDs) && shuffle == slideshow.isShuffled))
            }
            .padding(14)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .padding(12)
        }
        .onAppear {
            ids = slideshow.slideshowPaperIDs.filter { model.paper(id: $0) != nil }
            shuffle = slideshow.isShuffled
        }
    }
}

// MARK: - Inspector

struct FrameInspector: View {
    @Environment(AppModel.self) private var model
    @State private var events: [DeviceEvent] = []
    @State private var loadingEvents = false

    private var device: Device? {
        if case .frame(let id) = model.sidebarSelection { return model.device(id: id) }
        return model.devices.count == 1 ? model.devices.first : nil
    }

    var body: some View {
        if let device {
            Form {
                Section("Now Showing") {
                    if let id = device.paper, let paper = model.paper(id: id) {
                        FramedImage(paper: paper, kind: "original")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        LabeledContent("Item", value: paper.displayName)
                        if let d = paper.updatedDate {
                            LabeledContent("Sent") { Text(d, format: .relative(presentation: .named)) }
                        }
                    } else {
                        Text("Nothing assigned yet").foregroundStyle(.secondary)
                    }
                }
                Section("Frame") {
                    LabeledContent("Name", value: device.displayName)
                    LabeledContent("Battery") {
                        let battery = model.batteries[device.id]
                        Label(battery?.label ?? "Unknown", systemImage: battery?.symbol ?? "questionmark.circle")
                            .foregroundStyle(battery?.isLow == true ? Color.red : Color.secondary)
                            .help(battery?.help ?? "")
                    }
                    if let seen = model.batteries[device.id]?.lastSeen {
                        LabeledContent("Last Seen") { Text(seen, format: .relative(presentation: .named)) }
                    }
                    UpdateRows(device: device)
                    LabeledContent("Model", value: device.model.name)
                    LabeledContent("Resolution", value: "\(device.model.width) × \(device.model.height)")
                    if let serial = device.deviceId {
                        LabeledContent("Device ID") { Text(serial).textSelection(.enabled).font(.caption.monospaced()) }
                    }
                }
                NightSleepSection(device: device)
                Section {
                    if loadingEvents && events.isEmpty {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                    } else if events.isEmpty {
                        Text("No recent activity").foregroundStyle(.secondary)
                    } else {
                        ForEach(events.prefix(12)) { e in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Self.describe(e)).font(.callout)
                                if let d = e.date {
                                    Text(d, format: .dateTime.month().day().hour().minute())
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Recent Activity")
                } footer: {
                    Text("The frame sleeps between update windows to save battery. Press its button or shake it to check for a new picture right away.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .task(id: device.id) {
                loadingEvents = true
                events = await model.events(for: device)
                loadingEvents = false
            }
        } else {
            ContentUnavailableView("No Frame Selected", systemImage: "photo.artframe",
                                   description: Text("Select a frame in the sidebar to see its details."))
        }
    }

    static func describe(_ e: DeviceEvent) -> String {
        switch e.value {
        case "update_checked_nopicture": return "Woke up. No new picture"
        case "update_checked_ok": return "Woke up. New picture found"
        case "download_ok": return "Downloaded picture"
        case "update_ok": return "Display updated"
        case "update_failed": return "Display update failed"
        default:
            if e.type == "activate" { return "Woke up" }
            return e.value.isEmpty ? e.type.capitalized : e.value.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
