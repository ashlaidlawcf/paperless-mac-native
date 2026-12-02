import Foundation
import SwiftUI

/// How often a frame wakes up to check for a new picture. Values and battery estimates match the official app.
struct UpdateInterval: Identifiable, Hashable {
    let seconds: Int
    let name: String
    let batteryLife: String
    var id: Int { seconds }

    static let standard = 3600
    static let all: [UpdateInterval] = [
        .init(seconds: 180, name: "3 minutes", batteryLife: "5 days"),
        .init(seconds: 300, name: "5 minutes", batteryLife: "2 weeks"),
        .init(seconds: 600, name: "10 minutes", batteryLife: "1 month"),
        .init(seconds: 1800, name: "30 minutes", batteryLife: "3 months"),
        .init(seconds: 3600, name: "1 hour", batteryLife: "6 months"),
        .init(seconds: 7200, name: "2 hours", batteryLife: "10 months"),
        .init(seconds: 28800, name: "8 hours", batteryLife: "1 year"),
        .init(seconds: 43200, name: "12 hours", batteryLife: "1.2 years"),
        .init(seconds: 57600, name: "16 hours", batteryLife: "1.4 years"),
        .init(seconds: 86400, name: "1 day", batteryLife: "1.5 years"),
    ]

    /// Includes a custom value set elsewhere, so the menu always shows the real setting.
    static func options(including seconds: Int) -> [UpdateInterval] {
        if all.contains(where: { $0.seconds == seconds }) { return all }
        let name = Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .wide))
        return (all + [.init(seconds: seconds, name: name, batteryLife: "")]).sorted { $0.seconds < $1.seconds }
    }
}

enum NextUpdate {
    static func text(_ next: Date?, now: Date) -> String {
        guard let next else { return "Unknown" }
        let seconds = next.timeIntervalSince(now)
        if seconds <= -120 { return "Overdue" }
        if seconds < 60 { return "Any moment" }
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes < 60 { return "In \(minutes) minute\(minutes == 1 ? "" : "s")" }
        let hours = minutes / 60, rest = minutes % 60
        if hours < 24 { return rest == 0 ? "In \(hours) hr" : "In \(hours) hr \(rest) min" }
        return next.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

/// Frame settings rows: when it next checks, and how often.
struct UpdateRows: View {
    @Environment(AppModel.self) private var model
    let device: Device
    @State private var saving = false
    @State private var changed = false

    var body: some View {
        let next = model.batteries[device.id]?.nextUpdate
        TimelineView(.periodic(from: .now, by: 10)) { context in
            LabeledContent("Next Update", value: NextUpdate.text(next, now: context.date))
        }
        Picker("Checks Every", selection: Binding(
            get: { device.updateInterval },
            set: { seconds in
                saving = true
                Task {
                    changed = await model.setUpdateInterval(seconds, for: device)
                    saving = false
                }
            }
        )) {
            ForEach(UpdateInterval.options(including: device.updateInterval)) { Text($0.name).tag($0.seconds) }
        }
        .disabled(saving)
        .onChange(of: device.id) { changed = false }
        VStack(alignment: .leading, spacing: 4) {
            if let life = UpdateInterval.all.first(where: { $0.seconds == device.updateInterval })?.batteryLife {
                Text("Batteries last about \(life)")
            }
            if device.hasUpdateSchedule {
                Text("A schedule set in the paperlesspaper app limits when the frame checks.")
            }
            if changed {
                Text("Starts after the frame’s next update. Press its button to start now.")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .task(id: device.id) {
            // Keep the countdown honest while it's visible.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if !Task.isCancelled { await model.refreshFrameStatus() }
            }
        }
    }
}
