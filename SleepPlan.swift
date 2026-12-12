import Foundation

enum SleepPlan {
    static let owner = "local.macpowerpanel.sleep"
    static let holdReleaseLead: TimeInterval = 4

    static func minute(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970 / 60) * 60)
    }

    static func defaultDate(after now: Date = Date()) -> Date {
        minute(now).addingTimeInterval(15 * 60)
    }

    static func display(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    static func isAboutToFire(_ date: Date, now: Date = Date()) -> Bool {
        let interval = date.timeIntervalSince(now)
        return interval <= holdReleaseLead && interval >= -holdReleaseLead
    }

    static func read() throws -> [Date] {
        let result = SystemCommand.pmset("-g", "sched")
        guard result.succeeded else { throw PanelError("无法读取 macOS 的定时电源事件，请刷新后再试。") }
        return PowerSchedule.parse(result.output, after: Date()).panelSleepDates
    }

    static func update(to selection: Date?) throws -> [Date] {
        let target = selection.map(minute)
        if let target, target <= Date() {
            throw PanelError("请选择一个尚未到达的日期和时间。")
        }
        let existing = try read()
        let obsolete = existing.filter { $0 != target }
        let add: Date? = target.flatMap { existing.contains($0) ? nil : $0 }
        if obsolete.isEmpty, add == nil { return existing }

        let arguments = [
            "/bin/bash", "-p", "-c", changeScript, "mac-power-panel-schedule",
            owner, add.map { String(Int64($0.timeIntervalSince1970)) } ?? ""
        ] + obsolete.map { String(Int64($0.timeIntervalSince1970)) }
        _ = try SystemCommand.withAdministratorPrivileges(arguments)

        let confirmed = try read()
        let expected = target.map { [$0] } ?? []
        guard confirmed == expected else {
            throw PanelError("macOS 中的计划与所选时间不一致，请核对当前计划后再试。")
        }
        return confirmed
    }

    // The exact owner and each event's timestamp are supplied as arguments. An edit
    // registers its replacement first and rolls it back if removing the old plan fails.
    static let changeScript = #"""
    export LC_ALL=C
    owner="$1"
    replacement="$2"
    shift 2

    fail() { printf '%s\n' "$1" >&2; exit 1; }
    stamp() { /bin/date -r "$1" '+%m/%d/%Y %H:%M:%S'; }
    schedule() { /usr/bin/pmset schedule sleep "$(stamp "$1")" "$owner"; }
    cancel() { /usr/bin/pmset schedule cancel sleep "$(stamp "$1")" "$owner"; }

    if [ -n "$replacement" ]; then
        [ "$replacement" -gt "$(/bin/date +%s)" ] ||
            fail "授权完成时所选时间已过，请重新选择。"
        schedule "$replacement" || fail "macOS 未能设定睡眠计划。"
    fi

    removed=()
    for event in "$@"; do
        if cancel "$event"; then
            removed+=("$event")
        elif [ "$event" -gt "$(/bin/date +%s)" ]; then
            if [ -n "$replacement" ]; then cancel "$replacement" || true; fi
            for previous in "${removed[@]}"; do
                if [ "$previous" -gt "$(/bin/date +%s)" ]; then schedule "$previous" || true; fi
            done
            fail "macOS 未能取消原计划，请核对当前计划。"
        fi
    done
    """#
}
