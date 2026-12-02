import Foundation

/// Battery reading from `GET /devices/:id` → `deviceStatus`.
/// Mirrors paperlesspaper-web/src/helpers/devices/batteryStatus.ts.
struct BatteryStatus: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case unknown
        /// `percent` is nil when the voltage isn't believable, which is common on USB power.
        case usb(percent: Int?)
        /// `percent` is nil when the frame reports charging without a usable voltage.
        case charging(percent: Int?)
        case battery(percent: Int, low: Bool)
    }

    let state: State
    let lastSeen: Date?
    /// When the frame is expected to check for a new picture.
    let nextUpdate: Date?
    /// True when the frame missed its expected check-in, so the reading can't be trusted.
    let isStale: Bool
    /// Last percentage seen while running on battery, remembered by the app.
    var lastBatteryPercent: Int?

    init(kind: String?, deviceStatus s: JSONValue?, now: Date = Date()) {
        func number(_ key: String) -> Double? {
            s?[key]?.stringValue.flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil }
        }
        func date(_ key: String) -> Date? {
            if let n = number(key) {
                return n > 0 ? Date(timeIntervalSince1970: n >= 1e12 ? n / 1000 : n) : nil
            }
            return Paper.parseDate(s?[key]?.stringValue)
        }

        lastSeen = date("lastReachableAgo")
        let interval = number("sleepTime").flatMap { $0 > 0 ? $0 : nil }
        var stale = false
        var upcoming: Date?
        if let seen = lastSeen {
            var expected = interval.map { seen.addingTimeInterval($0) }
            if let next = date("nextDeviceSync"), next > seen { expected = next }
            upcoming = expected
            // Allow one missed wake-up, or 48 hours if we don't know the schedule.
            let deadline = expected?.addingTimeInterval(max(15 * 60, interval ?? 0))
                ?? seen.addingTimeInterval(48 * 3600)
            stale = now > deadline
        }
        isStale = stale
        nextUpdate = upcoming

        // The frames report the whole 4×AA pack in millivolts.
        let isFrame = kind == "epd7" || kind == "openpaper13"
        let (low, high) = isFrame ? (4200.0, 6000.0) : (3300.0, 3900.0)
        let percent = number("batLevel").flatMap { mv -> Double? in
            mv > 0 ? min(1, max(0, (mv - low) / (high - low))) * 100 : nil
        }

        let isPaperFrame = isFrame || kind == "epaper"
        if lastSeen == nil || stale {
            state = .unknown
        } else if isPaperFrame, s?["usbConnected"] == .bool(true) {
            let mv = number("batLevel") ?? 0
            let believable = mv >= low && mv <= high * 1.1
            state = .usb(percent: believable ? percent.map { Int($0.rounded()) } : nil)
        } else if s?["chargerState"]?.stringValue == "charging" {
            state = .charging(percent: percent.map { Int($0.rounded()) })
        } else if let percent {
            state = .battery(percent: Int(percent.rounded()), low: percent < (isFrame ? 15 : 30))
        } else {
            state = .unknown
        }
    }

    var help: String {
        if case .usb(let p) = state {
            if p != nil { return "Estimated while plugged in, so it may be less accurate" }
            return lastBatteryPercent == nil
                ? "No believable battery reading yet. Unplug the USB cable and wake the frame to get one."
                : "Last reading taken on battery power"
        }
        return "Estimated from the frame’s last voltage reading"
    }

    var isLow: Bool {
        if case .battery(_, true) = state { return true }
        return false
    }

    var label: String {
        switch state {
        case .unknown: return isStale ? "Not heard from lately" : "Unknown"
        case .usb(let p):
            if let p { return "USB power, about \(p)%" }
            return lastBatteryPercent.map { "USB power, last \($0)%" } ?? "USB power"
        case .charging(let p): return p.map { "Charging, about \($0)%" } ?? "Charging"
        case .battery(let p, _): return "About \(p)%"
        }
    }

    var symbol: String {
        switch state {
        case .unknown: return "questionmark.circle"
        case .usb: return "powerplug.fill"
        case .charging: return "battery.100percent.bolt"
        case .battery(let p, _):
            switch p {
            case ..<10: return "battery.0percent"
            case ..<38: return "battery.25percent"
            case ..<63: return "battery.50percent"
            case ..<88: return "battery.75percent"
            default: return "battery.100percent"
            }
        }
    }
}
