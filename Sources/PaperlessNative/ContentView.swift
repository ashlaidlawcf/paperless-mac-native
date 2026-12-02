import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("showInspector") private var showInspector = true
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
                // Replace the system glass toggle with a flat one that matches the other buttons.
                .toolbar(removing: .sidebarToggle)
                .toolbar {
                    ToolbarItem(placement: .automatic) {
                        Button {
                            withAnimation {
                                columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
                            }
                        } label: {
                            Label("Toggle Sidebar", systemImage: "sidebar.left")
                        }
                        .help("Show or hide the sidebar")
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
        } detail: {
            Group {
                if !model.hasKey {
                    WelcomeView()
                } else if !model.hasLoaded && model.isLoading {
                    ProgressView("Loading your frames…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    LibraryView()
                }
            }
            // Toolbar and inspector live on the detail column so the sidebar
            // keeps its own full-height column and the title starts after it.
            .inspector(isPresented: $showInspector) {
                FrameInspector()
                    .inspectorColumnWidth(min: 240, ideal: 280, max: 360)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showInspector.toggle()
                    } label: {
                        Label("Frame Info", systemImage: "sidebar.right")
                    }
                    .help("Show or hide frame details")
                    .disabled(!model.hasKey)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        .task { await model.refresh() }
        .alert("Something went wrong",
               isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.sidebarSelection) {
            Section("Library") {
                Label("All Photos", systemImage: "photo.on.rectangle")
                    .badge(model.papers(for: .allPhotos).count)
                    .tag(SidebarItem.allPhotos)
                Label("Slideshows", systemImage: "play.rectangle.on.rectangle")
                    .badge(model.slideshows.count)
                    .tag(SidebarItem.slideshows)
            }
            Section("Frames") {
                ForEach(model.devices) { device in
                    Label {
                        HStack(spacing: 5) {
                            Text(device.displayName).lineLimit(1)
                            if model.batteries[device.id]?.isLow == true {
                                Image(systemName: "battery.25percent")
                                    .foregroundStyle(.red)
                                    .help("Battery low")
                                    .accessibilityLabel("Battery low")
                            }
                        }
                    } icon: {
                        Image(systemName: "photo.artframe")
                    }
                        .badge(model.papers(for: .frame(device.id)).count)
                        .tag(SidebarItem.frame(device.id))
                }
                if model.hasLoaded && model.devices.isEmpty {
                    Text("No frames yet")
                        .foregroundStyle(.secondary)
                }
            }
            if model.organizations.count > 1 {
                Section("Organization") {
                    Picker("Organization", selection: Binding(
                        get: { model.selectedOrganizationID ?? "" },
                        set: { id in Task { await model.switchOrganization(to: id) } }
                    )) {
                        ForEach(model.organizations) { Text($0.displayName).tag($0.id) }
                    }
                    .labelsHidden()
                }
            }
        }
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var key = ""
    @State private var connecting = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "photo.artframe")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.tint)
            Text("Connect Your paperlesspaper Account")
                .font(.title2.weight(.semibold))
            Text("Create an API key in your paperlesspaper account settings, then paste it here. It’s stored in your Keychain.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 380)
            HStack {
                SecureField("API Key", text: $key)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 140, maxWidth: 300)
                    .onSubmit(connect)
                Button("Connect", action: connect)
                    .buttonStyle(.flatProminent)
                    .fixedSize()
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || connecting)
            }
            Link("Get an API key at web.paperlesspaper.de/account",
                 destination: URL(string: "https://web.paperlesspaper.de/account")!)
                .font(.callout)
            if connecting { ProgressView().controlSize(.small) }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func connect() {
        connecting = true
        Task {
            await model.saveKey(key)
            connecting = false
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var key = ""
    @State private var saved = false

    var body: some View {
        Form {
            Section {
                SecureField("API Key", text: $key)
                HStack {
                    Link("Manage API keys…", destination: URL(string: "https://web.paperlesspaper.de/account")!)
                    Spacer()
                    if saved { Label("Saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    Button("Save") {
                        Task {
                            await model.saveKey(key)
                            saved = true
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.flatProminent)
                }
            } header: {
                Text("Account")
            } footer: {
                Text("Your key is stored securely in the macOS Keychain and only sent to api.paperlesspaper.de.")
                    .foregroundStyle(.secondary)
            }
            Section("Storage") {
                LabeledContent("Image cache") {
                    Button("Clear") { Task { await ImageLoader.shared.clear() } }
                        .buttonStyle(.flat)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .onAppear { key = model.apiKey }
    }
}
