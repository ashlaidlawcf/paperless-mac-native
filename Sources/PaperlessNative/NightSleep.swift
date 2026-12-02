import SwiftUI

/// Hours when the frame doesn't check for pictures. The server stores the opposite: one daily
/// window when checks are allowed. Times are minutes after midnight.
struct NightSleep: Equatable {
    var enabled = false
    var sleepAt = 22 * 60
    var wakeAt = 7 * 60

    init() {}

    /// Returns nil if the saved schedule is something this simple form can't show.
    init?(schedule: JSONValue?) {
        self.init()
        enabled = schedule?["enabled"] == .bool(true)
        guard case .array(let windows)? = schedule?["windows"], !windows.isEmpty else {
            // Enabled with no hours means "never check", which isn't a nightly sleep.
            if enabled { return nil }
            return
        }
        guard windows.count == 1, windows[0]["repeat"]?.stringValue == "daily",
              let duration = windows[0]["durationMinutes"]?.stringValue.flatMap(Int.init), (1..<1440).contains(duration),
              let rule = windows[0]["rrule"]?.stringValue, rule.contains("FREQ=DAILY"),
              let match = rule.firstMatch(of: #/DTSTART[^:\n]*:\d{8}T(\d{2})(\d{2})/#),
              let hour = Int(match.1), let minute = Int(match.2), hour < 24, minute < 60 else { return nil }
        wakeAt = hour * 60 + minute
        sleepAt = (wakeAt + duration) % 1440
    }

    var isValid: Bool { !enabled || sleepAt != wakeAt }

    /// Merges into the saved schedule. Turning it off keeps the hours for next time.
    func schedule(updating old: JSONValue?, timeZone: TimeZone = .current, now: Date = Date()) -> JSONValue {
        var result = old?.objectValue ?? [:]
        result["enabled"] = .bool(enabled)
        guard enabled else { return .object(result) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        // Start yesterday so hours that run past midnight already apply tonight.
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let start = calendar.date(bySettingHour: wakeAt / 60, minute: wakeAt % 60, second: 0, of: yesterday) ?? yesterday
        let day = calendar.dateComponents([.year, .month, .day], from: yesterday)
        let local = String(format: "%04d%02d%02dT%02d%02d00", day.year ?? 0, day.month ?? 0, day.day ?? 0, wakeAt / 60, wakeAt % 60)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        result["timezone"] = .string(timeZone.identifier)
        result["windows"] = .array([.object([
            "id": .string(UUID().uuidString.lowercased()),
            "startsAt": .string(iso.string(from: start)),
            "durationMinutes": .number(Double((sleepAt - wakeAt + 1440) % 1440)),
            "repeat": .string("daily"),
            "rrule": .string("DTSTART;TZID=\(timeZone.identifier):\(local)\nRRULE:FREQ=DAILY;INTERVAL=1"),
        ])])
        return .object(result)
    }
}

struct NightSleepSection: View {
    @Environment(AppModel.self) private var model
    let device: Device
    @State private var draft = NightSleep()
    @State private var saving = false
    @State private var saved = false

    private var current: NightSleep? { NightSleep(schedule: device.meta?["updateSchedule"]) }
    private var isCustom: Bool { current == nil }
    private var hasChanges: Bool {
        guard let current else { return true }
        return draft.enabled || current.enabled ? draft != current : false
    }

    var body: some View {
        Section {
            Toggle("Sleep at Night", isOn: $draft.enabled)
            if draft.enabled {
                DatePicker("Sleep At", selection: time($draft.sleepAt), displayedComponents: .hourAndMinute)
                DatePicker("Wake At", selection: time($draft.wakeAt), displayedComponents: .hourAndMinute)
            }
            if hasChanges || saving {
                HStack {
                    Spacer()
                    if saving { ProgressView().controlSize(.small) }
                    Button("Save Schedule", action: save)
                        .buttonStyle(.glassProminent)
                        .disabled(saving || !draft.isValid)
                }
            }
        } header: {
            Text("Schedule")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if isCustom {
                    Text("This frame has a different schedule from the paperlesspaper app. Saving here replaces or turns off that schedule.")
                }
                if !draft.isValid {
                    Text("Choose different times for sleeping and waking.")
                } else if saved {
                    Text("Saved. Press the frame’s button to start now.")
                } else if draft.enabled {
                    Text("The picture stays on screen while the frame sleeps.")
                }
            }
            .foregroundStyle(.secondary)
        }
        .disabled(saving)
        .onChange(of: device.id, initial: true) {
            reset()
            saved = false
        }
        .onChange(of: device.meta?["updateSchedule"]) { reset() }
        .onChange(of: draft) { if hasChanges { saved = false } }
    }

    private func reset() {
        if let current {
            draft = current
        } else {
            draft = NightSleep()
            draft.enabled = device.hasUpdateSchedule
        }
    }

    private func save() {
        saving = true
        Task {
            saved = await model.setNightSleep(draft, for: device)
            saving = false
        }
    }

    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date()
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}
