import Foundation
import Darwin

struct LidLease: Sendable {
    let directory: URL
    var marker: URL { directory.appendingPathComponent("active") }

    static func create() throws -> LidLease {
        var path = Array("/private/tmp/local.macpowerpanel.XXXXXX".utf8CString)
        guard path.withUnsafeMutableBufferPointer({ mkdtemp($0.baseAddress!) != nil }) else {
            throw PanelError("无法创建保持唤醒会话。")
        }
        let directory = path.withUnsafeBufferPointer {
            URL(fileURLWithPath: String(cString: $0.baseAddress!), isDirectory: true)
        }
        let lease = LidLease(directory: directory)
        do {
            try Data().write(to: lease.marker, options: .withoutOverwriting)
            return lease
        } catch {
            lease.cancel()
            throw error
        }
    }

    func cancel() { try? FileManager.default.removeItem(at: directory) }
}

enum LidGuard {
    static let label = "local.macpowerpanel.lid"
    static let jobPath = "/Library/LaunchDaemons/\(label).plist"

    static var hasJob: Bool { FileManager.default.fileExists(atPath: jobPath) }

    static func authorize(_ lease: LidLease, minutes: Int) throws -> Date {
        let parts = [
            "/bin/sh", "-p", "-c", installerScript, "mac-power-panel-authorize",
            try jobPlist(marker: lease.marker.path, pid: getpid()),
            String(minutes * 60), lease.marker.path, String(getpid()), String(getuid())
        ]
        let result = try SystemCommand.withAdministratorPrivileges(parts)
        guard let timestamp = TimeInterval(result) else {
            throw PanelError("无法确认合盖保持唤醒已生效。")
        }
        return Date(timeIntervalSince1970: timestamp)
    }

    static func jobPlist(marker: String, pid: pid_t) throws -> String {
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [
                "/bin/sh", "-p", "-c", watchdogScript, "mac-power-panel-watchdog",
                marker, String(pid), "0", "pending"
            ],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "EnvironmentVariables": ["LC_ALL": "C"]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        return String(decoding: data, as: UTF8.self)
    }

    private static let sharedScript = #"""
    export LC_ALL=C
    job="/Library/LaunchDaemons/local.macpowerpanel.lid.plist"

    sleep_disabled() {
        /usr/sbin/ioreg -r -n IOPMrootDomain -d 1 |
            /usr/bin/awk -F ' = ' '$1 ~ /"SleepDisabled"$/ && $2 ~ /^(Yes|No)$/ {print $2; exit}'
    }

    on_power_adapter() {
        /usr/bin/pmset -g batt | /usr/bin/grep -q "^Now drawing from 'AC Power'"
    }

    boot_id() {
        /usr/sbin/sysctl -n kern.bootsessionuuid
    }
    """#

    // The system job always exists before it changes the global setting. launchd can
    // relaunch the job after a crash or reboot to restore the setting it owns.
    static let watchdogScript = sharedScript + "\n" + #"""
    marker="$1"
    app_pid="$2"
    deadline="$3"
    original_boot="$4"
    current_boot=$(boot_id)

    restore() {
        trap '' HUP INT TERM
        counter=0
        while [ "$counter" -lt 5 ]; do
            if /usr/bin/pmset -a disablesleep 0 && [ "$(sleep_disabled)" = No ]; then
                /bin/rm -f "$job" || exit 1
                exit 0
            fi
            counter=$((counter + 1))
            /bin/sleep 1
        done
        # A nonzero exit lets launchd retry without losing the recovery job.
        exit 1
    }

    active() {
        [ -n "$current_boot" ] &&
            [ "$current_boot" = "$original_boot" ] &&
            [ "$(/bin/date +%s)" -lt "$deadline" ] &&
            [ -f "$marker" ] &&
            kill -0 "$app_pid" 2>/dev/null &&
            on_power_adapter
    }

    trap 'restore' HUP INT TERM
    active || restore
    /usr/bin/pmset -a disablesleep 1 || restore
    while active; do /bin/sleep 2; done
    restore
    """#

    // Only constant code and a generated plist cross the admin boundary. The marker
    // can end the session, but the job never reads commands from any user-writable file.
    static let installerScript = sharedScript + "\n" + #"""
    label="local.macpowerpanel.lid"
    lock="/private/var/run/local.macpowerpanel.lid.install"
    stage=""

    fail() { printf '%s\n' "$1" >&2; exit 1; }

    /bin/mkdir -m 700 "$lock" || fail "另一项合盖操作正在进行，请稍后再试。"
    cleanup() {
        [ -z "$stage" ] || /bin/rm -f "$stage"
        /bin/rmdir "$lock"
    }
    trap 'cleanup' EXIT
    trap 'exit 1' HUP INT TERM

    if [ -e "$job" ] || [ -L "$job" ]; then
        fail "上一项合盖会话仍在执行或恢复中。"
    fi
    [ "$(sleep_disabled)" = No ] || fail "无法确认系统允许睡眠，或已有其他工具禁止了睡眠。"
    on_power_adapter || fail "接入电源适配器后再开启合盖保持唤醒。"
    [ -f "$3" ] && kill -0 "$4" 2>/dev/null || fail "面板已退出，合盖会话已取消。"
    [ "$(/usr/bin/stat -f %u "$3")" = "$5" ] || fail "无法确认会话所有者。"
    current_boot=$(boot_id) && [ -n "$current_boot" ] || fail "无法确认本次系统启动状态。"
    deadline=$(( $(/bin/date +%s) + $2 ))

    stage=$(/usr/bin/mktemp "/Library/LaunchDaemons/.local.macpowerpanel.XXXXXX") || fail "无法创建恢复任务。"
    printf '%s' "$1" > "$stage" &&
        /usr/bin/plutil -replace ProgramArguments.7 -string "$deadline" "$stage" &&
        /usr/bin/plutil -replace ProgramArguments.8 -string "$current_boot" "$stage" &&
        /usr/sbin/chown root:wheel "$stage" &&
        /bin/chmod 0644 "$stage" ||
        fail "无法准备恢复任务。"

    # A previously completed job may still be registered without a running process.
    /bin/launchctl bootout "system/$label" >/dev/null 2>&1 || true
    /bin/mv -f "$stage" "$job" || fail "无法登记恢复任务。"
    stage=""
    if ! /bin/launchctl bootstrap system "$job"; then
        # Leave the plist if launchd accepted the job despite returning an error.
        # The app cancels the marker as soon as this error returns.
        if ! /bin/launchctl print "system/$label" >/dev/null 2>&1; then
            /bin/rm -f "$job"
        fi
        fail "macOS 未能启动合盖保护任务。"
    fi

    counter=0
    while [ "$counter" -lt 25 ]; do
        if [ -e "$job" ] && [ "$(sleep_disabled)" = Yes ]; then
            printf '%s\n' "$deadline"
            exit 0
        fi
        [ -e "$job" ] || break
        counter=$((counter + 1))
        /bin/sleep 0.2
    done
    fail "macOS 未确认合盖保持唤醒，面板将撤销此次请求。"
    """#
}
