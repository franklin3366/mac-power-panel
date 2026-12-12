import AppKit
import Combine
import Foundation
import IOKit.pwr_mgt
import Network

enum PanelAction: String, CaseIterable, Identifiable {
    case screenOff = "1"
    case sleep = "2"
    case stayAwake = "3"
    case lidAwake = "4"
    case scheduleSleep = "5"
    case stop = "0"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .screenOff: "仅关闭屏幕"
        case .sleep: "立即系统睡眠"
        case .scheduleSleep: "定时睡眠"
        case .stayAwake: "防止空闲睡眠"
        case .lidAwake: "合盖保持唤醒"
        case .stop: "结束保持唤醒"
        }
    }

    var detail: String {
        switch self {
        case .screenOff: "熄屏，系统按当前电源设置运行"
        case .sleep: "暂停本地任务，执行前需要确认"
        case .scheduleSleep: "指定日期和时间，到点由 macOS 执行"
        case .stayAwake: "定时保持系统运行，屏幕可以熄灭"
        case .lidAwake: "插电时合盖继续运行，需要管理员授权"
        case .stop: "释放面板开启的唤醒会话"
        }
    }

    var icon: String {
        switch self {
        case .screenOff: "display"
        case .sleep: "moon"
        case .scheduleSleep: "clock"
        case .stayAwake: "bolt"
        case .lidAwake: "laptopcomputer"
        case .stop: "arrow.counterclockwise"
        }
    }
}

struct ActiveSession {
    let action: PanelAction
    let expires: Date
}

struct PanelNotice {
    let text: String
    var isError = false
}

@MainActor
final class PanelModel: ObservableObject {
    static let durations = [30, 60, 120, 240, 480]

    @Published var duration = 60
    @Published private(set) var status: PowerSnapshot?
    @Published private(set) var session: ActiveSession?
    @Published private(set) var secondsLeft = 0
    @Published private(set) var notice: PanelNotice?
    @Published private(set) var busy = false
    @Published private(set) var refreshing = false
    @Published private(set) var networkAvailable: Bool?
    @Published var editingSleepPlan = false
    @Published private(set) var sleepPlanDates: [Date]?
    @Published private(set) var sleepPlanNotice: PanelNotice?
    @Published var editingIdleTimers = false
    @Published private(set) var idleTimerNotice: PanelNotice?

    var nextSleep: Date? { sleepPlanDates?.first }

    private var idleID: IOPMAssertionID?
    private var lidLease: LidLease?
    private var pendingLease: LidLease?
    private var timer: Timer?
    private var wakeObserver: Any?
    private let network = NWPathMonitor()
    private var lastPoll = Date.distantPast
    private var refreshLogAgain = false
    private var refreshAgain = false
    private var planRevision = 0
    private var profileRevision = 0

    func start() {
        guard timer == nil else { return }
        refresh()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        network.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor in self?.networkAvailable = available }
        }
        network.start(queue: DispatchQueue(label: "local.macpowerpanel.network"))
    }

    func shutdown() {
        timer?.invalidate()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        network.cancel()
        pendingLease?.cancel()
        releaseIdle()
        lidLease?.cancel()
    }

    func refresh(includeLog: Bool = true) {
        if refreshing {
            refreshAgain = true
            refreshLogAgain = refreshLogAgain || includeLog
            return
        }
        refreshing = true
        lastPoll = Date()
        let latest = status?.lastEvent
        let revision = planRevision
        let profileRevisionAtStart = profileRevision
        Task { [weak self] in
            var result = await Task.detached(priority: .utility) {
                PowerSnapshot.read(includeLog: includeLog, previousEvent: latest)
            }.value
            guard let self else { return }
            if profileRevisionAtStart != profileRevision {
                result.profiles = status?.profiles
            }
            status = result
            if planRevision == revision, let schedule = result.schedule {
                sleepPlanDates = schedule.panelSleepDates
            }
            refreshing = false
            if refreshAgain {
                let readLog = refreshLogAgain
                refreshAgain = false
                refreshLogAgain = false
                refresh(includeLog: readLog)
            }
        }
    }

    func changeDuration(_ step: Int) {
        guard !busy, let index = Self.durations.firstIndex(of: duration) else { return }
        let newIndex = max(0, min(Self.durations.count - 1, index + step))
        duration = Self.durations[newIndex]
    }

    func perform(_ action: PanelAction) {
        guard !busy else { return }
        if sleepPlanIsDue, action == .stayAwake || action == .lidAwake {
            notice = PanelNotice(text: "定时睡眠即将执行，暂时无法开始保持唤醒。")
            return
        }
        switch action {
        case .screenOff:
            runSleepCommand("displaysleepnow", success: "已向 macOS 发送熄屏请求。")
        case .sleep:
            confirmSleep()
        case .scheduleSleep:
            sleepPlanNotice = nil
            editingSleepPlan = true
            refresh(includeLog: false)
        case .stayAwake:
            startIdleHold()
        case .lidAwake:
            startLidHold()
        case .stop:
            stopHold()
        }
    }

    private func tick() {
        // A registered system sleep may be blocked while this app's lid override
        // is active. Give its existing watcher time to restore the power setting.
        if sleepPlanIsDue, session != nil || pendingLease != nil {
            pendingLease?.cancel()
            pendingLease = nil
            releaseIdle()
            lidLease?.cancel()
            lidLease = nil
            setSession(nil)
            notice = PanelNotice(text: "定时睡眠即将执行，已结束面板的保持唤醒。")
        }
        if let session {
            let remaining = max(0, Int(ceil(session.expires.timeIntervalSinceNow)))
            if secondsLeft != remaining { secondsLeft = remaining }
            if !busy, remaining == 0 {
                stopHold(expired: true)
            } else if !busy, session.action == .lidAwake, !LidGuard.hasJob {
                lidLease?.cancel()
                lidLease = nil
                setSession(nil)
                notice = PanelNotice(text: "合盖会话已结束。")
                refresh(includeLog: false)
            }
        }
        if !refreshing, Date().timeIntervalSince(lastPoll) >= 12 {
            refresh(includeLog: false)
        }
    }

    private var sleepPlanIsDue: Bool {
        nextSleep.map { SleepPlan.isAboutToFire($0) } ?? false
    }

    func openIdleTimers() {
        guard !busy else { return }
        editingIdleTimers = true
        reloadIdleTimers()
    }

    func reloadIdleTimers() {
        idleTimerNotice = nil
        refresh(includeLog: false)
    }

    func updateIdleTimers(_ change: IdleTimerChange) {
        guard !busy else { return }
        busy = true
        idleTimerNotice = PanelNotice(text: "请在 macOS 授权对话框中确认。")
        Task { [weak self] in
            guard let self else { return }
            defer { busy = false; refresh(includeLog: false) }
            do {
                let profiles = try await Task.detached {
                    try change.apply()
                }.value
                profileRevision += 1
                status?.profiles = profiles
                editingIdleTimers = false
                notice = PanelNotice(text: "已保存\(change.source.title)的自动睡眠与熄屏设置。")
            } catch {
                idleTimerNotice = PanelNotice(text: error.localizedDescription, isError: true)
            }
        }
    }

    func updateSleepPlan(to date: Date?) {
        guard !busy else { return }
        busy = true
        planRevision += 1
        sleepPlanNotice = PanelNotice(text: "请在 macOS 授权对话框中确认。")
        Task { [weak self] in
            guard let self else { return }
            defer { busy = false; refresh(includeLog: false) }
            do {
                let confirmed = try await Task.detached {
                    try SleepPlan.update(to: date)
                }.value
                planRevision += 1
                sleepPlanDates = confirmed
                editingSleepPlan = false
                notice = PanelNotice(text: confirmed.first.map {
                    "已设定 \(SleepPlan.display($0)) 睡眠。"
                } ?? "已取消面板的定时睡眠。")
                tick()
            } catch {
                sleepPlanNotice = PanelNotice(text: error.localizedDescription, isError: true)
            }
        }
    }

    private func setSession(_ newValue: ActiveSession?) {
        session = newValue
        secondsLeft = newValue.map { max(0, Int(ceil($0.expires.timeIntervalSinceNow))) } ?? 0
    }

    private func releaseIdle() {
        if let idleID {
            IOPMAssertionRelease(idleID)
            self.idleID = nil
        }
    }

    private func startIdleHold() {
        if lidLease != nil {
            notice = PanelNotice(text: "当前合盖会话已涵盖防止空闲睡眠。按 0 结束后可切换。")
            return
        }
        do {
            let seconds = TimeInterval(duration * 60)
            let newID = try IdleSleep.hold(for: seconds)
            releaseIdle()
            idleID = newID
            setSession(ActiveSession(action: .stayAwake, expires: Date().addingTimeInterval(seconds)))
            notice = PanelNotice(text: "已开始定时保持唤醒。")
            refresh(includeLog: false)
        } catch {
            notice = PanelNotice(text: error.localizedDescription, isError: true)
        }
    }

    private func startLidHold() {
        if lidLease != nil {
            notice = PanelNotice(text: "已有合盖会话。按 0 结束后可重新选择时长。")
            return
        }
        let minutes = duration
        busy = true
        notice = PanelNotice(text: "正在检查合盖保持唤醒条件。")
        Task { [weak self] in
            guard let self else { return }
            defer { busy = false; refresh(includeLog: false) }
            let supply = await Task.detached { Supply.read() }.value
            guard supply.source == .adapter else {
                notice = PanelNotice(text: "请接入电源适配器后再试。", isError: true)
                return
            }
            guard LidStatus.read().sleepDisabled == false else {
                notice = PanelNotice(text: "系统已禁止睡眠或状态无法读取。若由其他工具开启，请先在原工具中结束。", isError: true)
                return
            }
            do {
                let lease = try LidLease.create()
                pendingLease = lease
                defer { pendingLease = nil }
                notice = PanelNotice(text: "请在 macOS 对话框中授权合盖保持唤醒。")
                do {
                    let expires = try await Task.detached {
                        try LidGuard.authorize(lease, minutes: minutes)
                    }.value
                    guard !sleepPlanIsDue, FileManager.default.fileExists(atPath: lease.marker.path) else {
                        lease.cancel()
                        return
                    }
                    lidLease = lease
                    releaseIdle()
                    setSession(ActiveSession(action: .lidAwake, expires: expires))
                    notice = PanelNotice(text: "合盖保持唤醒已开启。")
                } catch {
                    lease.cancel()
                    throw error
                }
            } catch {
                notice = PanelNotice(text: error.localizedDescription, isError: true)
            }
        }
    }

    private func stopHold(expired: Bool = false) {
        guard session != nil else {
            notice = PanelNotice(text: "面板当前没有保持唤醒会话。")
            return
        }
        busy = true
        Task { [weak self] in
            guard let self else { return }
            let restored = await releaseSession()
            if restored {
                notice = PanelNotice(text: expired ? "计时结束，已释放保持唤醒。" : "已结束面板的保持唤醒。")
            } else {
                notice = PanelNotice(text: "已请求结束，macOS 仍在恢复合盖睡眠设置。", isError: true)
            }
            busy = false
            refresh(includeLog: false)
        }
    }

    private func releaseSession() async -> Bool {
        releaseIdle()
        let lease = lidLease
        lidLease = nil
        setSession(nil)
        guard let lease else { return true }
        lease.cancel()
        if !LidGuard.hasJob, LidStatus.read().sleepDisabled == false { return true }
        for _ in 0..<25 {
            try? await Task.sleep(for: .milliseconds(200))
            if !LidGuard.hasJob, LidStatus.read().sleepDisabled == false { return true }
        }
        return false
    }

    private func confirmSleep() {
        guard let window = NSApp.keyWindow, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "让 Mac 立即睡眠？"
        alert.informativeText = "正在运行的本地任务会暂停。面板会先结束当前的保持唤醒会话。"
        alert.addButton(withTitle: "立即睡眠").keyEquivalent = "\r"
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { @MainActor in self?.runSleepCommand("sleepnow", success: "已向 macOS 发送系统睡眠请求。") }
        }
    }

    private func runSleepCommand(_ verb: String, success: String) {
        guard !busy else { return }
        busy = true
        Task { [weak self] in
            guard let self else { return }
            defer { busy = false; refresh() }
            if verb == "sleepnow" {
                let restored = await releaseSession()
                guard restored, LidStatus.read().sleepDisabled != true else {
                    notice = PanelNotice(text: "macOS 当前禁止系统睡眠，请先结束相应的防睡眠设置。", isError: true)
                    return
                }
            }
            let result = await Task.detached { SystemCommand.pmset(verb) }.value
            notice = result.succeeded
                ? PanelNotice(text: success)
                : PanelNotice(text: result.message.isEmpty ? "macOS 未执行此次请求。" : result.message, isError: true)
        }
    }
}
