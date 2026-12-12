import Foundation
import IOKit
import IOKit.pwr_mgt

struct CommandResult: Sendable {
    let exitCode: Int32
    let output: String

    var succeeded: Bool { exitCode == 0 }
    var message: String { output.trimmingCharacters(in: .whitespacesAndNewlines) }
}

enum SystemCommand {
    static func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            try? pipe.fileHandleForWriting.close()
            return CommandResult(exitCode: -1, output: error.localizedDescription)
        }
        // Drain the pipe before waiting. Power logs can exceed the pipe's buffer.
        try? pipe.fileHandleForWriting.close()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return CommandResult(exitCode: process.terminationStatus, output: String(decoding: output, as: UTF8.self))
    }

    static func pmset(_ arguments: String...) -> CommandResult {
        run("/usr/bin/pmset", arguments)
    }

    static func withAdministratorPrivileges(_ arguments: [String]) throws -> String {
        let command = arguments.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
            .joined(separator: " ")
        let result = run("/usr/bin/osascript", [
            "-e", "on run argv",
            "-e", "do shell script (item 1 of argv) with administrator privileges",
            "-e", "end run",
            command
        ])
        guard result.succeeded else {
            if result.message.contains("(-128)") { throw PanelError("已取消管理员授权。") }
            throw PanelError(result.message.isEmpty ? "macOS 未完成这次操作。" : result.message)
        }
        return result.message
    }
}

enum PowerSource: String, Sendable {
    case adapter = "AC Power"
    case battery = "Battery Power"
    case ups = "UPS Power"
    case unknown

    var title: String {
        switch self {
        case .adapter: "电源适配器"
        case .battery: "电池供电"
        case .ups: "UPS 供电"
        case .unknown: "无法读取"
        }
    }

    var profileFlag: String? {
        switch self {
        case .adapter: "-c"
        case .battery: "-b"
        case .ups: "-u"
        case .unknown: nil
        }
    }
}

struct Supply: Sendable {
    let source: PowerSource
    let percentage: Int?

    static func read() -> Supply { parse(SystemCommand.pmset("-g", "batt").output) }

    static func parse(_ output: String) -> Supply {
        let source = output.firstMatch(of: /Now drawing from '([^']+)'/).flatMap {
            PowerSource(rawValue: String($0.1))
        } ?? .unknown
        let percentage = output.firstMatch(of: /\b(\d{1,3})%/).flatMap { Int($0.1) }
        return Supply(source: source, percentage: percentage)
    }
}

enum IdleTimer: String, CaseIterable, Identifiable, Sendable {
    case sleep
    case display = "displaysleep"

    var id: String { rawValue }
    var title: String { self == .sleep ? "自动睡眠" : "自动熄屏" }
}

struct PowerProfile: Sendable {
    let idleSleepMinutes: Int?
    let displaySleepMinutes: Int?
    let networkWake: Bool?

    var idleTimers: [IdleTimer: Int] {
        var timers: [IdleTimer: Int] = [:]
        timers[.sleep] = idleSleepMinutes
        timers[.display] = displaySleepMinutes
        return timers
    }

    static func read() -> [PowerSource: PowerProfile]? {
        let result = SystemCommand.pmset("-g", "custom")
        guard result.succeeded else { return nil }
        var profiles: [PowerSource: PowerProfile] = [:]
        for source in [PowerSource.adapter, .battery, .ups] {
            profiles[source] = parse(result.output, for: source)
        }
        return profiles
    }

    static func parse(_ output: String, for source: PowerSource) -> PowerProfile? {
        guard source != .unknown else { return nil }
        var inActiveProfile = false
        var values: [String: Int] = [:]
        for rawLine in output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasSuffix(":") {
                inActiveProfile = line == "\(source.rawValue):"
            } else if inActiveProfile, let match = line.firstMatch(of: #/^(sleep|displaysleep|womp)\s+(\d+)(?:\s|$)/#),
                      let value = Int(match.2) {
                values[String(match.1)] = value
            }
        }
        guard !values.isEmpty else { return nil }
        let networkWake = values["womp"].flatMap { setting -> Bool? in
            switch setting {
            case 0: false
            case 1: true
            default: nil
            }
        }
        return PowerProfile(
            idleSleepMinutes: values["sleep"],
            displaySleepMinutes: values["displaysleep"],
            networkWake: networkWake
        )
    }
}

struct IdleTimerChange: Sendable {
    let source: PowerSource
    let previous: [IdleTimer: Int]
    let requested: [IdleTimer: Int]

    var changedTimers: [IdleTimer] {
        IdleTimer.allCases.filter { previous[$0] != requested[$0] }
    }

    var isValid: Bool {
        Set(previous.keys) == Set(requested.keys) && requested.values.allSatisfy {
            $0 >= 0 && Int32(exactly: $0) != nil
        }
    }

    func apply(
        read: () -> [PowerSource: PowerProfile]? = PowerProfile.read,
        authorize: ([String]) throws -> String = SystemCommand.withAdministratorPrivileges
    ) throws -> [PowerSource: PowerProfile] {
        let timers = changedTimers
        guard let flag = source.profileFlag, isValid, !timers.isEmpty else {
            throw PanelError("请选择有效的供电方式和时间。")
        }
        guard let current = read()?[source]?.idleTimers else {
            throw PanelError("无法读取该供电方式的系统设置，请重读后再试。")
        }
        guard timers.allSatisfy({ current[$0] == previous[$0] }) else {
            throw PanelError("系统设置已变化，请重读当前值后再保存。")
        }

        var arguments = ["/usr/bin/pmset", flag]
        for timer in timers {
            if let minutes = requested[timer] {
                arguments += [timer.rawValue, String(minutes)]
            }
        }
        _ = try authorize(arguments)

        guard let profiles = read(), let saved = profiles[source]?.idleTimers else {
            throw PanelError("已请求保存，暂时无法核实，请重读当前设置。")
        }
        guard timers.allSatisfy({ saved[$0] == requested[$0] }) else {
            throw PanelError("macOS 保存的时间与所选时间不一致，请重读当前设置。")
        }
        return profiles
    }
}

struct LidStatus: Sendable {
    let closed: Bool?
    let causesSleep: Bool?
    let sleepDisabled: Bool?

    static func read() -> LidStatus {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return LidStatus(closed: nil, causesSleep: nil, sleepDisabled: nil) }
        defer { IOObjectRelease(service) }

        func bool(_ key: String) -> Bool? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Bool
        }

        return LidStatus(
            closed: bool("AppleClamshellState"),
            causesSleep: bool("AppleClamshellCausesSleep"),
            sleepDisabled: bool("SleepDisabled")
        )
    }
}

struct PowerSchedule: Sendable {
    let userEvents: [Date]
    let backgroundEvents: [Date]
    let repeatingWake: Bool
    let panelSleepDates: [Date]
    let nextShutdown: Date?
    let repeatingShutdown: String?

    static func parse(_ text: String, after now: Date) -> PowerSchedule {
        var userEvents: [Date] = []
        var backgroundEvents: [Date] = []
        var panelSleepDates: [Date] = []
        var repeatingWake = false
        var inRepeatingSection = false
        var shutdownDates: [Date] = []
        var repeatingShutdown: String?
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")

        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Repeating power events:") { inRepeatingSection = true; continue }
            if line.hasPrefix("Scheduled power events:") { inRepeatingSection = false; continue }
            let entry = line.replacing(/^\[\d+\]\s*/, with: "")
            let isWake = entry.starts(with: #/(?:wakeorpoweron|wake|poweron) at /#)
            let isShutdown = entry.hasPrefix("shutdown at ")
            let isPanelSleep = entry.hasPrefix("sleep at ") && entry.contains(" by '\(SleepPlan.owner)'")
            guard isWake || isShutdown || isPanelSleep else { continue }

            if inRepeatingSection {
                if isWake { repeatingWake = true }
                if isShutdown { repeatingShutdown = String(entry.dropFirst("shutdown at ".count)) }
                continue
            }
            guard let match = entry.firstMatch(
                of: /\b(\d{1,2}\/\d{1,2}\/\d{2,4} \d{1,2}:\d{2}:\d{2})\b/
            ) else { continue }
            let timestamp = String(match.1)
            let yearLength = timestamp.split(separator: "/").last?.split(separator: " ").first?.count
            parser.dateFormat = yearLength == 4 ? "MM/dd/yyyy HH:mm:ss" : "MM/dd/yy HH:mm:ss"
            guard let date = parser.date(from: timestamp), date >= now else { continue }
            if isShutdown {
                shutdownDates.append(date)
            } else if isPanelSleep {
                panelSleepDates.append(date)
            } else if line.contains("user-invisible") || line.contains("com.apple.alarm.") {
                backgroundEvents.append(date)
            } else {
                userEvents.append(date)
            }
        }
        if repeatingShutdown != nil,
           let preferences = try? Data(contentsOf: URL(fileURLWithPath: "/Library/Preferences/SystemConfiguration/com.apple.AutoWake.plist")),
           let contents = try? PropertyListSerialization.propertyList(from: preferences, format: nil) as? [String: Any],
           let powerOff = contents["RepeatingPowerOff"] as? [String: Any],
           let date = nextRepeatedShutdown(in: powerOff, after: now) {
            shutdownDates.append(date)
        }
        return PowerSchedule(
            userEvents: userEvents.sorted(),
            backgroundEvents: backgroundEvents.sorted(),
            repeatingWake: repeatingWake,
            panelSleepDates: panelSleepDates.sorted(),
            nextShutdown: shutdownDates.min(),
            repeatingShutdown: repeatingShutdown
        )
    }

    // pmset abbreviates arbitrary weekday combinations as "Some days". The system
    // schedule's weekday bitmask provides the full rule when that file is readable.
    static func nextRepeatedShutdown(in rule: [String: Any], after now: Date, calendar: Calendar = .current) -> Date? {
        guard rule["eventtype"] as? String == "shutdown",
              let minutes = rule["time"] as? Int, (0..<1440).contains(minutes),
              let weekdays = rule["weekdays"] as? Int, (1...127).contains(weekdays)
        else { return nil }

        return (0..<7).compactMap { day -> Date? in
            guard weekdays & (1 << day) != 0 else { return nil }
            // The bitmask starts on Monday. Calendar numbers Sunday as 1.
            let components = DateComponents(hour: minutes / 60, minute: minutes % 60, second: 0, weekday: (day + 1) % 7 + 1)
            return calendar.nextDate(after: now, matching: components, matchingPolicy: .nextTime)
        }.min()
    }
}

struct PowerEvent: Sendable {
    let title: String
    let date: Date

    static func mostRecent(in log: String) -> PowerEvent? {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        for line in log.split(separator: "\n").reversed() {
            let title: String
            if line.contains("DarkWake from ") {
                title = "后台唤醒"
            } else if line.contains(" Wake ") && line.contains("Wake from ") {
                title = "系统唤醒"
            } else if line.contains("Entering Sleep state due to 'Clamshell Sleep'") {
                title = "合盖进入睡眠"
            } else if line.contains("Entering Sleep state") {
                title = "系统进入睡眠"
            } else {
                continue
            }
            if let date = parser.date(from: String(line.prefix(25))) {
                return PowerEvent(title: title, date: date)
            }
        }
        return nil
    }
}

struct PowerSnapshot: Sendable {
    let supply: Supply
    let lid: LidStatus
    var profiles: [PowerSource: PowerProfile]?
    let schedule: PowerSchedule?
    let lastEvent: PowerEvent?
    let updatedAt: Date

    var profile: PowerProfile? { profiles?[supply.source] }
    var networkWake: Bool? { profile?.networkWake }

    static func read(includeLog: Bool, previousEvent: PowerEvent?) -> PowerSnapshot {
        let supply = Supply.read()
        let profiles = PowerProfile.read()
        let schedules = SystemCommand.pmset("-g", "sched")
        let now = Date()
        let lastEvent: PowerEvent?
        if includeLog {
            let log = SystemCommand.pmset("-g", "log")
            lastEvent = log.succeeded ? PowerEvent.mostRecent(in: log.output) : nil
        } else {
            lastEvent = previousEvent
        }
        return PowerSnapshot(
            supply: supply,
            lid: LidStatus.read(),
            profiles: profiles,
            schedule: schedules.succeeded ? PowerSchedule.parse(schedules.output, after: now) : nil,
            lastEvent: lastEvent,
            updatedAt: Date()
        )
    }
}

enum IdleSleep {
    static func hold(for seconds: TimeInterval) throws -> IOPMAssertionID {
        var id: IOPMAssertionID = 0
        let code = IOPMAssertionCreateWithDescription(
            "PreventUserIdleSystemSleep" as CFString,
            "Mac 电源面板 · 保持唤醒" as CFString,
            nil, nil, nil, seconds, "TimeoutActionRelease" as CFString, &id
        )
        guard code == kIOReturnSuccess else {
            throw PanelError("macOS 拒绝了保持唤醒请求（\(code)）。")
        }
        return id
    }
}

struct PanelError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
