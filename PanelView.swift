import SwiftUI

private let canvasColor = Color(red: 0.051, green: 0.077, blue: 0.075)
private let surface = Color(red: 0.075, green: 0.105, blue: 0.102)
private let borderColor = Color(red: 0.154, green: 0.206, blue: 0.191)
private let primary = Color(red: 0.935, green: 0.964, blue: 0.949)
private let secondary = Color(red: 0.626, green: 0.694, blue: 0.662)
private let mint = Color(red: 0.628, green: 0.935, blue: 0.752)
private let amber = Color(red: 0.981, green: 0.774, blue: 0.540)

struct PanelView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            HStack(alignment: .top, spacing: 18) {
                controls
                    .frame(minWidth: 440, maxWidth: .infinity)
                statusCard
                    .frame(width: 316)
            }
            footer
        }
        .padding(.horizontal, 27)
        .padding(.top, 44)
        .padding(.bottom, 20)
        .frame(minWidth: 850, maxWidth: .infinity, minHeight: 700, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack(alignment: .topLeading) {
                canvasColor
                RadialGradient(
                    colors: [Color(red: 0.084, green: 0.167, blue: 0.134), canvasColor.opacity(0)],
                    center: .topLeading,
                    startRadius: 5,
                    endRadius: 440
                )
            }.ignoresSafeArea()
        }
        .foregroundStyle(primary)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $model.editingSleepPlan) {
            SleepPlanEditor(model: model)
        }
        .sheet(isPresented: $model.editingIdleTimers) {
            IdleTimerEditor(model: model)
        }
    }

    private var header: some View {
        HStack(spacing: 15) {
            Image(systemName: "power")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(mint)
                .frame(width: 55, height: 55)
                .background(mint.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(mint.opacity(0.20)) }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                Text("Mac 电源面板")
                    .font(.system(size: 29, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("保持任务运行，查看这台 Mac 的睡眠与唤醒条件。")
                    .font(.system(size: 13))
                    .foregroundStyle(secondary)
            }
            Spacer(minLength: 14)
            sessionPill
        }
    }

    private var sessionPill: some View {
        let recovery = model.session == nil && model.status?.lid.sleepDisabled == true
        let title = model.session?.action.name ?? (recovery ? "系统已禁止睡眠" : "面板暂无会话")
        let tint = model.session != nil ? mint : (recovery ? amber : secondary)
        return HStack(spacing: 8) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text(title).font(.system(size: 12, weight: .medium))
            if model.session != nil {
                Text(countdown)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .contentTransition(.numericText())
                    .padding(.leading, 3)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .foregroundStyle(tint)
        .background(tint.opacity(0.08), in: Capsule())
        .overlay { Capsule().strokeBorder(tint.opacity(0.17)) }
        .accessibilityElement(children: .combine)
    }

    private var countdown: String {
        let seconds = model.secondsLeft
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("电源操作")
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("按数字键或点击")
                    .font(.system(size: 12))
                    .foregroundStyle(secondary)
            }
            .frame(height: 29)

            durationPicker

            VStack(spacing: 7) {
                ForEach(PanelAction.allCases) { action in
                    let plan = action == .scheduleSleep ? model.nextSleep : nil
                    let detail = plan.map { "已安排 \(SleepPlan.display($0))" } ?? action.detail
                    ActionRow(action: action, detail: detail,
                              selected: model.session?.action == action || plan != nil, busy: model.busy) {
                        model.perform(action)
                    }
                }
            }
        }
    }

    private var durationPicker: some View {
        HStack(spacing: 10) {
            Image(systemName: "timer")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(secondary)
                .accessibilityHidden(true)
            Text("保持时长").font(.system(size: 12, weight: .medium))
            Spacer(minLength: 3)
            ForEach(PanelModel.durations, id: \.self) { (minutes: Int) in
                let selected = model.duration == minutes
                Button {
                    model.duration = minutes
                } label: {
                    Text(minutes < 60 ? "\(minutes) 分钟" : "\(minutes / 60) 小时")
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .padding(.horizontal, 10)
                        .frame(height: 29)
                        .background(selected ? mint : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(selected ? canvasColor : secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(9)
        .padding(.leading, 4)
        .background(surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(borderColor) }
        .disabled(model.busy)
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("唤醒状态")
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    model.refresh()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .accessibilityHidden(true)
                        Text("刷新").font(.system(size: 12, weight: .medium))
                        Keycap("R", compact: true)
                    }
                    .foregroundStyle(secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("重新读取当前电源设置、定时计划和最近的睡眠日志")
            }
            .frame(height: 29)
            .padding(.bottom, 12)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 11) {
                    Image(systemName: "network")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(wakeTint)
                        .frame(width: 38, height: 38)
                        .background(wakeTint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("网络唤醒")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(secondary)
                        Text(wakeLabel)
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(wakeTint)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 12)

                statusRow("供电", supplyLabel)
                HStack(spacing: 12) {
                    VStack(spacing: 0) {
                        statusRow(IdleTimer.sleep.title, idleSetting(model.status?.profile?.idleSleepMinutes))
                        statusRow(IdleTimer.display.title, idleSetting(model.status?.profile?.displaySleepMinutes))
                    }
                    Button("调整") { model.openIdleTimers() }
                        .tint(mint)
                        .accessibilityLabel("调整自动睡眠与熄屏")
                        .disabled(model.busy || model.status == nil)
                }
                let shutdown = shutdownSetting
                statusRow("定时关机", shutdown.value, detail: shutdown.detail)
                statusRow("合盖策略", lidLabel)
                statusRow("网络路径", networkLabel)
                statusRow("定时唤醒", scheduleLabel, detail: scheduleDetail)
                statusRow("最近电源事件", eventLabel, detail: eventDetail)

                Text("网络唤醒设置已启用时，仍需在实际网络下验证手机能否唤醒合盖的 Mac。")
                    .font(.system(size: 11))
                    .foregroundStyle(secondary)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 11)
            }
            .padding(15)
            .background(surface, in: RoundedRectangle(cornerRadius: 15))
            .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(borderColor) }
        }
    }

    private func statusRow(_ label: String, _ value: String, detail: String? = nil) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(borderColor).frame(height: 1).accessibilityHidden(true)
            HStack(alignment: .top, spacing: 10) {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(secondary)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(value)
                        .font(.system(size: 12, weight: .medium))
                    if let detail {
                        Text(detail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(secondary)
                    }
                }
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 8)
        }
        .accessibilityElement(children: .combine)
    }

    private var wakeLabel: String {
        guard let status = model.status else { return "正在读取" }
        switch status.networkWake {
        case true?: return "已启用"
        case false?: return "已关闭"
        case nil: return "无法读取"
        }
    }

    private var wakeTint: Color {
        switch model.status?.networkWake {
        case true?: mint
        case false?: amber
        case nil: secondary
        }
    }

    private var supplyLabel: String {
        guard let supply = model.status?.supply else { return "正在读取" }
        guard let percentage = supply.percentage else { return supply.source.title }
        return "\(supply.source.title) · \(percentage)%"
    }

    private var lidLabel: String {
        guard let lid = model.status?.lid else { return "正在读取" }
        if lid.sleepDisabled == true { return "系统禁止睡眠" }
        if lid.causesSleep == true { return "合盖会睡眠" }
        if lid.causesSleep == false { return "合盖不会触发睡眠" }
        return "未报告"
    }

    private var networkLabel: String {
        switch model.networkAvailable {
        case true?: "本机有可用路径"
        case false?: "暂无可用路径"
        case nil: "正在读取"
        }
    }

    private func idleSetting(_ minutes: Int?) -> String {
        guard let minutes else { return model.status == nil ? "正在读取" : "无法读取" }
        return minutes == 0 ? "已关闭" : "空闲 \(Self.duration(minutes))后"
    }

    private var shutdownSetting: (value: String, detail: String?) {
        guard let status = model.status else { return ("正在读取", nil) }
        guard let schedule = status.schedule else { return ("无法读取", nil) }
        if let date = schedule.nextShutdown {
            let remaining = date.timeIntervalSince(status.updatedAt)
            let value = remaining < 60 ? "不到 1 分钟" : "约 \(Self.duration(Int(ceil(remaining / 60))))后"
            return (value, Self.fullDate.string(from: date))
        }
        if let rule = schedule.repeatingShutdown {
            return ("已设置重复关机", rule)
        }
        return ("无关机计划", nil)
    }

    private static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours == 0 { return "\(minutes) 分钟" }
        return remainder == 0 ? "\(hours) 小时" : "\(hours) 小时 \(remainder) 分钟"
    }

    private var scheduleLabel: String {
        guard let schedule = model.status?.schedule else {
            return model.status == nil ? "正在读取" : "无法读取"
        }
        if let first = schedule.userEvents.first { return Self.shortDate.string(from: first) }
        if schedule.repeatingWake { return "已设置重复唤醒" }
        return "暂无明确计划"
    }

    private var scheduleDetail: String? {
        guard let schedule = model.status?.schedule else { return nil }
        if let first = schedule.backgroundEvents.first {
            return "系统后台维护 \(Self.shortDate.string(from: first))"
        }
        if schedule.repeatingWake && !schedule.userEvents.isEmpty {
            return "另有重复唤醒"
        }
        return nil
    }

    private var eventLabel: String { model.status?.lastEvent?.title ?? "暂无记录" }
    private var eventDetail: String? {
        model.status?.lastEvent.map { Self.shortDate.string(from: $0.date) }
    }

    private var footer: some View {
        HStack(alignment: .top, spacing: 9) {
            if let notice = model.notice {
                Image(systemName: notice.isError ? "exclamationmark.circle" : "info.circle")
                    .padding(.top, 1)
                    .accessibilityHidden(true)
                Text(notice.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(3)
            } else {
                Keycap("← →", compact: true)
                Text("调整时长")
                    .padding(.top, 2)
            }
            Spacer(minLength: 12)
            if model.refreshing {
                Text("正在读取系统状态…")
                    .fixedSize()
            } else if let date = model.status?.updatedAt {
                Text("更新于 \(Self.clock.string(from: date))")
                    .monospacedDigit()
                    .fixedSize()
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(model.notice?.isError == true ? amber : secondary)
        .frame(minHeight: 17, alignment: .topLeading)
    }

    private static let shortDate = formatter("MM-dd HH:mm")
    private static let fullDate = formatter("yyyy-MM-dd HH:mm")
    private static let clock = formatter("HH:mm:ss")

    private static func formatter(_ pattern: String) -> DateFormatter {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = pattern
        return dateFormatter
    }
}

private struct ActionRow: View {
    let action: PanelAction
    let detail: String
    let selected: Bool
    let busy: Bool
    let invoke: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: invoke) {
            HStack(spacing: 12) {
                Image(systemName: action.icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 35, height: 35)
                    .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(action.name).font(.system(size: 14, weight: .semibold))
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Keycap(action.rawValue, highlighted: selected)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            .foregroundStyle(primary)
            .background(rowFill, in: RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(selected || hovered ? tint.opacity(0.42) : borderColor)
            }
            .contentShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .disabled(busy)
        .opacity(busy ? 0.60 : 1)
        .accessibilityLabel(action.name)
        .accessibilityHint("\(detail)。按 \(action.rawValue)。")
    }

    private var tint: Color {
        switch action {
        case .lidAwake, .stayAwake: mint
        case .sleep: amber
        case .scheduleSleep: selected ? mint : secondary
        case .screenOff, .stop: secondary
        }
    }

    private var rowFill: Color {
        if selected { return Color(red: 0.099, green: 0.168, blue: 0.132) }
        if hovered && !busy { return Color(red: 0.107, green: 0.143, blue: 0.131) }
        return surface
    }
}

private struct SleepPlanEditor: View {
    @ObservedObject var model: PanelModel
    @State private var selection: Date

    init(model: PanelModel) {
        self.model = model
        _selection = State(initialValue: model.nextSleep ?? SleepPlan.defaultDate())
    }

    private var isFuture: Bool { SleepPlan.minute(selection) > Date() }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "clock")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(mint)
                    .frame(width: 42, height: 42)
                    .background(mint.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text("定时睡眠")
                        .font(.system(size: 21, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("由 macOS 执行一次，退出面板后计划仍有效。")
                        .font(.system(size: 12))
                        .foregroundStyle(secondary)
                }
            }

            VStack(spacing: 11) {
                DatePicker("日期", selection: $selection, displayedComponents: .date)
                    .datePickerStyle(.stepperField)
                Divider().overlay(borderColor)
                DatePicker("时间", selection: $selection, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.stepperField)
            }
            .padding(14)
            .background(surface, in: RoundedRectangle(cornerRadius: 11))
            .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(borderColor) }
            .disabled(model.busy)

            if let date = model.nextSleep {
                Text("当前计划  \(SleepPlan.display(date))")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(mint)
            }

            if let notice = model.sleepPlanNotice {
                Text(notice.text)
                    .font(.system(size: 12))
                    .foregroundStyle(notice.isError ? amber : secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(4)
            } else if !isFuture {
                Text("请选择一个尚未到达的日期和时间。")
                    .font(.system(size: 12))
                    .foregroundStyle(amber)
            } else {
                Text("使用本机时间。执行前会结束面板的保持唤醒。保存或取消计划时，macOS 会请求管理员授权。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondary)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                if model.nextSleep != nil {
                    Button("取消计划", role: .destructive) { model.updateSleepPlan(to: nil) }
                }
                Spacer()
                Button("关闭") { model.editingSleepPlan = false }.keyboardShortcut(.cancelAction)
                Button(model.nextSleep == nil ? "设定睡眠" : "保存时间") { model.updateSleepPlan(to: selection) }
                    .keyboardShortcut(.defaultAction)
                    .tint(mint)
                    .disabled(!isFuture)
            }
            .disabled(model.busy)
        }
        .foregroundStyle(primary)
        .padding(24)
        .frame(width: 440)
        .background(canvasColor)
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .interactiveDismissDisabled(model.busy)
    }
}

private enum IdleTimerPreset: String, CaseIterable, Identifiable {
    case longTask = "长时间跑任务"
    case everyday = "日常使用"
    case saver = "省电"

    var id: String { rawValue }

    var values: [IdleTimer: Int] {
        switch self {
        case .longTask: [.sleep: 0, .display: 5]
        case .everyday: [.sleep: 30, .display: 10]
        case .saver: [.sleep: 10, .display: 3]
        }
    }
}

private struct IdleTimerDraft {
    enum Choice: Hashable {
        case off
        case common(Int)
        case custom
    }

    static let commonMinutes = [1, 3, 5, 10, 15, 30, 60, 120, 180]

    var choice: Choice
    var customMinutes: String

    init(minutes: Int) {
        customMinutes = minutes > 0 ? String(minutes) : ""
        switch minutes {
        case 0: choice = .off
        case let value where Self.commonMinutes.contains(value): choice = .common(value)
        default: choice = .custom
        }
    }

    var minutes: Int? {
        switch choice {
        case .off: return 0
        case .common(let value): return value
        case .custom:
            guard let value = Int32(customMinutes.trimmingCharacters(in: .whitespacesAndNewlines)), value > 0 else {
                return nil
            }
            return Int(value)
        }
    }

    static func label(_ minutes: Int) -> String { minutes == 0 ? "关闭" : "\(minutes) 分钟" }
}

private struct IdleTimerEditor: View {
    @ObservedObject var model: PanelModel
    @State private var source: PowerSource
    @State private var previous: [IdleTimer: Int]
    @State private var drafts: [IdleTimer: IdleTimerDraft]

    init(model: PanelModel) {
        self.model = model
        let supply = model.status?.supply.source ?? .unknown
        let selected = supply == .unknown ? .adapter : supply
        let timers = model.status?.profiles?[selected]?.idleTimers ?? [:]
        _source = State(initialValue: selected)
        _previous = State(initialValue: timers)
        _drafts = State(initialValue: timers.mapValues(IdleTimerDraft.init))
    }

    private var liveTimers: [IdleTimer: Int] { model.status?.profiles?[source]?.idleTimers ?? [:] }

    private var change: IdleTimerChange {
        IdleTimerChange(source: source, previous: previous, requested: drafts.compactMapValues(\.minutes))
    }

    private var hasConflict: Bool {
        change.changedTimers.contains { liveTimers[$0] != previous[$0] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "timer")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(mint)
                    .frame(width: 42, height: 42)
                    .background(mint.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text("调整自动睡眠与熄屏")
                        .font(.system(size: 21, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    if let actual = model.status?.supply.source, actual != .unknown {
                        Text("当前使用\(actual.title)")
                            .font(.system(size: 12))
                            .foregroundStyle(secondary)
                    }
                }
            }

            Picker("供电方式", selection: $source) {
                Text("插电").tag(PowerSource.adapter)
                Text("电池").tag(PowerSource.battery)
                if source == .ups || model.status?.profiles?[.ups] != nil {
                    Text("UPS").tag(PowerSource.ups)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.busy)

            if !previous.isEmpty {
                timerFields
            } else {
                Text(model.refreshing ? "正在读取系统设置…" : "未读到\(source.title)的空闲计时设置。")
                    .font(.system(size: 12))
                    .foregroundStyle(secondary)
            }

            if hasConflict {
                feedback("系统设置已变化，请重读当前值后再保存。", error: true)
            } else if !change.isValid {
                feedback("自定义时间请输入有效的正整数分钟。", error: true)
            } else if let notice = model.idleTimerNotice {
                feedback(notice.text, error: notice.isError)
            } else if !previous.isEmpty {
                feedback("保存时需使用 macOS 管理员授权。")
            }

            HStack(spacing: 10) {
                if hasConflict || previous.isEmpty || model.idleTimerNotice?.isError == true {
                    Button("重读当前值") {
                        loadCurrentValues()
                        model.reloadIdleTimers()
                    }
                }
                Spacer()
                Button("取消") { model.editingIdleTimers = false }
                    .keyboardShortcut(.cancelAction)
                Button("保存设置") { model.updateIdleTimers(change) }
                    .keyboardShortcut(.defaultAction)
                    .tint(mint)
                    .disabled(change.changedTimers.isEmpty || !change.isValid || hasConflict)
            }
            .disabled(model.busy)
        }
        .foregroundStyle(primary)
        .padding(24)
        .frame(width: 520)
        .background(canvasColor)
        .interactiveDismissDisabled(model.busy)
        .onChange(of: source) {
            loadCurrentValues()
            model.reloadIdleTimers()
        }
        .onChange(of: liveTimers) {
            let edited = change.changedTimers
            for timer in IdleTimer.allCases where !edited.contains(timer) {
                previous[timer] = liveTimers[timer]
                drafts[timer] = liveTimers[timer].map(IdleTimerDraft.init)
            }
        }
    }

    private var timerFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            if previous.count == IdleTimer.allCases.count {
                HStack(spacing: 8) {
                    Text("快捷策略")
                        .font(.system(size: 12))
                        .foregroundStyle(secondary)
                    ForEach(IdleTimerPreset.allCases) { preset in
                        Button(preset.rawValue) {
                            drafts = preset.values.mapValues(IdleTimerDraft.init)
                        }
                        .buttonStyle(.bordered)
                        .tint(change.requested == preset.values ? mint : secondary)
                    }
                }
            }

            VStack(spacing: 12) {
                ForEach(IdleTimer.allCases) { timer in
                    if timer == .display { Divider().overlay(borderColor) }
                    if let minutes = previous[timer] {
                        IdleTimerField(timer: timer, currentMinutes: minutes, draft: Binding(
                            get: { drafts[timer] ?? IdleTimerDraft(minutes: minutes) },
                            set: { drafts[timer] = $0 }
                        ))
                    } else {
                        HStack {
                            Text(timer.title)
                            Spacer()
                            Text("无法读取").foregroundStyle(secondary)
                        }
                        .font(.system(size: 12))
                    }
                }
            }
            .padding(14)
            .background(surface, in: RoundedRectangle(cornerRadius: 11))
            .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(borderColor) }
        }
        .disabled(model.busy)
    }

    private func feedback(_ text: String, error: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(error ? amber : secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func loadCurrentValues() {
        previous = liveTimers
        drafts = previous.mapValues(IdleTimerDraft.init)
    }
}

private struct IdleTimerField: View {
    let timer: IdleTimer
    let currentMinutes: Int
    @Binding var draft: IdleTimerDraft

    private var currentLabel: String {
        let before = IdleTimerDraft.label(currentMinutes)
        if let minutes = draft.minutes, minutes != currentMinutes {
            return "\(before) → \(IdleTimerDraft.label(minutes))"
        }
        return "当前 \(before)"
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(timer.title).font(.system(size: 13, weight: .medium))
                Text(currentLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(secondary)
            }
            Spacer(minLength: 4)
            Picker(timer.title, selection: $draft.choice) {
                Text("关闭").tag(IdleTimerDraft.Choice.off)
                ForEach(IdleTimerDraft.commonMinutes, id: \.self) { minutes in
                    Text(IdleTimerDraft.label(minutes)).tag(IdleTimerDraft.Choice.common(minutes))
                }
                Text("自定义").tag(IdleTimerDraft.Choice.custom)
            }
            .labelsHidden()
            .frame(width: 110)

            if draft.choice == .custom {
                TextField("分钟", text: $draft.customMinutes)
                    .accessibilityLabel("\(timer.title)自定义分钟数")
                    .frame(width: 78)
                Text("分钟")
                    .font(.system(size: 12))
                    .foregroundStyle(secondary)
            }
        }
    }
}

private struct Keycap: View {
    let title: String
    var compact: Bool
    var highlighted: Bool

    init(_ title: String, compact: Bool = false, highlighted: Bool = false) {
        self.title = title
        self.compact = compact
        self.highlighted = highlighted
    }

    var body: some View {
        Text(title)
            .font(.system(size: compact ? 10 : 13, weight: .semibold, design: .monospaced))
            .foregroundStyle(highlighted ? mint : secondary)
            .padding(.horizontal, compact ? 5 : 6)
            .frame(minWidth: compact ? 18 : 29, minHeight: compact ? 17 : 28)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(borderColor) }
            .accessibilityHidden(true)
    }
}
