import Foundation

/// The words and numbers the preview shows. Everything here is worked out from the
/// sample catalog and the pretend state, never taken from generated text.
public enum DemoText {

    public static let weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    /// `1 file`, `3 copies`.
    public static func count(_ number: Int, _ noun: String, _ plural: String? = nil) -> String {
        "\(number) \(number == 1 ? noun : (plural ?? noun + "s"))"
    }

    /// `45 min`, `2 hr`, `1 hr 30 min`.
    public static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        let rest = minutes % 60
        return "\(minutes / 60) hr" + (rest == 0 ? "" : " \(rest) min")
    }

    /// `9:41 AM`.
    public static func clock(_ time: Int) -> String {
        let minuteOfDay = ((time % 1440) + 1440) % 1440
        let hour = (minuteOfDay / 60) % 12
        let minute = minuteOfDay % 60
        return "\(hour == 0 ? 12 : hour):\(minute < 10 ? "0" : "")\(minute) \(minuteOfDay < 720 ? "AM" : "PM")"
    }

    public static func day(_ time: Int) -> Int {
        time >= 0 ? time / 1440 : -((-time + 1439) / 1440)
    }

    public static func weekday(_ time: Int) -> String {
        weekdays[((day(time) % 7) + 7) % 7]
    }

    /// The time, with the day in front unless it is today: `10:00 AM`,
    /// `Tomorrow, 6:00 PM`, `Wed, 9:00 AM`.
    public static func stamp(_ time: Int, now: Int) -> String {
        let prefix: String
        if day(time) == day(now) {
            prefix = ""
        } else if day(time) == day(now) + 1 {
            prefix = "Tomorrow, "
        } else {
            prefix = String(weekday(time).prefix(3)) + ", "
        }
        return prefix + clock(time)
    }

    /// `800 MB`, `2.4 GB`, `3.2 GB`. Megabytes below a thousand, then gigabytes with
    /// at most two decimals.
    public static func size(_ megabytes: Int) -> String {
        if megabytes < 1000 { return "\(megabytes) MB" }
        let hundredths = Int((Double(megabytes) / 10).rounded())
        let whole = hundredths / 100
        let fraction = hundredths % 100
        if fraction == 0 { return "\(whole) GB" }
        if fraction % 10 == 0 { return "\(whole).\(fraction / 10) GB" }
        return "\(whole).\(fraction < 10 ? "0" : "")\(fraction) GB"
    }

    /// How much of one kind `ids` come to: a size, or a count of files, copies or apps.
    public static func amount(_ task: DemoTask, _ ids: [String]) -> String {
        switch task {
        case .cache: size(DemoCatalog.megabytes(ids))
        case .downloads: count(DemoCatalog.fileCount(ids), "file")
        case .duplicates: count(ids.count, "copy", "copies")
        case .apps: count(ids.count, "app")
        }
    }

    /// `a`, `a and b`, `a, b, and c`.
    public static func sentenceList(_ parts: [String]) -> String {
        switch parts.count {
        case 0: ""
        case 1: parts[0]
        case 2: "\(parts[0]) and \(parts[1])"
        default: parts.dropLast().joined(separator: ", ") + ", and " + (parts.last ?? "")
        }
    }

    // MARK: Names of things

    public static func label(_ task: DemoTask) -> String {
        switch task {
        case .cache: "Clear caches"
        case .downloads: "Sort Downloads"
        case .duplicates: "Remove duplicates"
        case .apps: "Quit idle apps"
        }
    }

    public static func label(_ subject: DemoSubject) -> String {
        switch subject {
        case .plan: "Review cleanup"
        case .task(let task): label(task)
        }
    }

    /// What a finished run did, said in the past.
    public static func finished(_ task: DemoTask) -> String {
        switch task {
        case .cache: "Caches cleared"
        case .downloads: "Downloads sorted"
        case .duplicates: "Copies in Trash"
        case .apps: "Apps closed"
        }
    }

    /// One word for a kind of work, for lists of what a schedule covers.
    public static func area(_ task: DemoTask) -> String {
        switch task {
        case .cache: "Caches"
        case .downloads: "Downloads"
        case .duplicates: "Duplicates"
        case .apps: "Idle apps"
        }
    }

    public static func frequency(_ every: Int) -> String {
        switch every {
        case 15: "Every 15 minutes"
        case 30: "Every 30 minutes"
        case 60: "Hourly"
        case 120: "Every 2 hours"
        case 240: "Every 4 hours"
        case 1440: "Daily"
        case 10080: "Weekly"
        default: "Every \(every) minutes"
        }
    }

    public static func idleLimit(_ minutes: Int) -> String {
        switch minutes {
        case 15: "15 minutes"
        case 30: "30 minutes"
        case 60: "1 hour"
        case 120: "2 hours"
        case 240: "4 hours"
        default: duration(minutes)
        }
    }

    /// `Every 30 minutes · 1 hr idle`, `Daily at 6:00 PM`, `Mondays at 6:00 PM`.
    public static func describe(_ rule: DemoRule) -> String {
        let timing: String
        if rule.every == 1440 {
            timing = "Daily at " + clock(rule.time ?? 0)
        } else if rule.every == 10080 {
            timing = weekdays[((rule.day % 7) + 7) % 7] + "s at " + clock(rule.time ?? 0)
        } else {
            timing = frequency(rule.every)
        }
        return timing + (rule.tasks.contains(.apps) ? " · " + duration(rule.idle) + " idle" : "")
    }

    /// `Quit Chrome, Slack · Clear caches`.
    public static func summary(of rule: DemoRule) -> String {
        rule.tasks.map { task in
            guard task == .apps else { return label(task) }
            let names = rule.apps.map { $0 == "chrome" ? "Chrome" : DemoCatalog.item($0)?.name ?? $0 }
            return "Quit " + names.joined(separator: ", ")
        }.joined(separator: " · ")
    }

    /// The name a schedule gets when none was typed.
    public static func defaultName(for rule: DemoRule) -> String {
        if rule.tasks.count == 1, let only = rule.tasks.first { return label(only) }
        return frequency(rule.every) + " cleanup"
    }
}
