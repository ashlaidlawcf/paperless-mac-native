import AppKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum PickerSize {
    /// Most of the screen, capped so it isn't overwhelming on a large display.
    @MainActor static var preferred: CGSize {
        let screen = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
        return CGSize(width: min(1200, screen.width * 0.8), height: min(850, screen.height * 0.8))
    }
}

enum FilePicker {
    /// The standard macOS open window, opened large.
    @MainActor static func chooseImages() async -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Add"
        panel.setContentSize(PickerSize.preferred)
        panel.center()
        let response = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
        return response == .OK ? panel.urls : []
    }
}

/// The Photos picker in a large sheet. The standard button version can't be resized.
struct PhotosLibrarySheet: View {
    @Environment(\.dismiss) private var dismiss
    let onAdd: ([PhotosPickerItem]) -> Void
    @State private var items: [PhotosPickerItem] = []
    @State private var size = PickerSize.preferred

    var body: some View {
        VStack(spacing: 0) {
            PhotosPicker(selection: $items, maxSelectionCount: 50, selectionBehavior: .continuous, matching: .images) {
                Text("Photos Library")
            }
            .photosPickerStyle(.inline)
            .photosPickerDisabledCapabilities(.selectionActions)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack {
                Text(items.isEmpty ? "Select photos to add" : "\(items.count) selected")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.glass)
                Button("Add") {
                    onAdd(items)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
                .disabled(items.isEmpty)
            }
            .padding(14)
        }
        .frame(width: size.width, height: size.height)
    }
}
