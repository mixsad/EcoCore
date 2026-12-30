import SwiftUI

/// The menu bar popover dashboard.
///
/// Layout rules (Apple HIG / Liquid Glass):
/// - The panel sits on the system's own popover material; no custom background glass or cards.
/// - Glass is used only on the functional layer: the mode selector and the quit button.
/// - Data (battery ring, core bars, metrics) is flat content with hierarchy from typography,
///   spacing and hairline dividers rather than boxes.
public struct DashboardView: View {
    @ObservedObject private var model: DashboardModel
    private let onQuit: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: DashboardModel, onQuit: @escaping () -> Void = {}) {
        self.model = model
        self.onQuit = onQuit
    }

    public var body: some View {
        ZStack {
            EcoBackdrop()

            VStack(alignment: .leading, spacing: 0) {
                header

                ModeSelector(selected: model.mode) { mode in
                    model.setMode(mode)
                }
                .padding(.top, 16)

                statusRow
                    .padding(.top, 10)

                heroSection
                    .padding(.top, 12)

                Hairline()
                    .padding(.top, 16)

                coresSection
                    .padding(.top, 12)

                Hairline()
                    .padding(.top, 14)

                metricsRow
                    .padding(.top, 12)

                Hairline()
                    .padding(.top, 12)

                footer
                    .padding(.top, 9)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 10)
        }
        .frame(width: EcoTheme.panelWidth)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 9) {
            Image(systemName: model.mode.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(EcoTheme.tint(for: model.mode))
                .frame(width: 20, height: 20)
                .contentTransition(.symbolEffect(.replace))
                .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: model.mode)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1.5) {
                Text("EcoCore")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(headerSubtitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 8)

            Button(action: onQuit) {
                Image(systemName: "power")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.9))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .ecoGlassCircle(interactive: true)
            .help("退出 EcoCore（恢复全部进程）")
            .accessibilityLabel("退出 EcoCore")
        }
    }

    private var headerSubtitle: String {
        let hw = model.metrics.hardware
        return "\(hw.chipName) · \(hw.coreSummary) · \(hw.strategy.name)"
    }

    // MARK: - Status line

    private var statusRow: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 5.5, height: 5.5)
            Text(statusLine)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .contentTransition(.opacity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: statusLine)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var statusDotColor: Color {
        let status = model.status
        switch model.mode {
        case .off:
            return status.lastRestoreClean ? Color.primary.opacity(0.38) : EcoTheme.amberSoft
        case .efficiency:
            return EcoTheme.brandSoft
        case .extreme:
            return EcoTheme.amberSoft
        }
    }

    private var statusLine: String {
        let status = model.status
        let synced = status.mode == model.mode
        switch model.mode {
        case .off:
            if !status.lastRestoreClean {
                return "正在收尾恢复 · 仍有 \(status.residualProcessCount) 个进程待恢复"
            }
            if status.lastUpdated == .distantPast {
                return "系统默认调度 · 未接管任何进程"
            }
            return "已恢复系统默认调度 · 0 残留进程"
        case .efficiency:
            guard synced else { return "正在接管进程…" }
            if status.isAudioGlobalPause { return "检测到音频播放 · 已暂缓降级" }
            if status.isAudioPaused {
                if status.managedProcessCount > 0 {
                    return "已接管 \(status.managedProcessCount) 个进程 · 音频/会议应用保持正常优先级"
                }
                return "正在播放音频 · 音频/会议应用保持正常优先级"
            }
            guard status.managedProcessCount > 0 else { return "正在接管进程…" }
            if model.metrics.hardware.strategy.supportsEfficiencyCluster {
                return "已接管 \(status.managedProcessCount) 个进程 · 全部运行在能效核心"
            }
            return "已接管 \(status.managedProcessCount) 个进程 · 已降为后台 QoS"
        case .extreme:
            guard synced else { return "正在接管进程…" }
            if status.isAudioGlobalPause { return "检测到音频播放 · 已暂缓降级、冻结与限速" }
            if status.isAudioPaused {
                if status.frozenGroupCount > 0 {
                    return "已冻结 \(status.frozenGroupCount) 个后台应用 · 音频/会议前台不限速"
                }
                return "音频/会议前台不限速 · 后台暂无冻结对象"
            }
            if status.frozenGroupCount > 0 {
                return "已冻结 \(status.frozenGroupCount) 个后台应用 · 前台限速至单核"
            }
            return "前台限速只对单核生效 · 暂无后台应用需要冻结"
        }
    }

    // MARK: - Hero

    private var heroSection: some View {
        let battery = model.metrics.battery
        return HStack(alignment: .center, spacing: 18) {
            if battery.isAvailable {
                BatteryRing(
                    percentage: battery.percentage,
                    tint: ringTint,
                    symbol: batterySymbol
                )
                .frame(width: 118, height: 118)
            } else {
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.08), lineWidth: 10)
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 34, weight: .medium))
                        .foregroundStyle(EcoTheme.glow(for: model.mode))
                }
                .frame(width: 118, height: 118)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("无内置电池")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(heroCaption)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(heroValue)
                    .font(.system(size: 27, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.66)
                    .contentTransition(.numericText())
                Text(heroSubtitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: heroValue)
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: heroCaption)

            Spacer(minLength: 0)
        }
    }

    private var ringTint: Color {
        let battery = model.metrics.battery
        if !battery.isAvailable { return EcoTheme.glow(for: model.mode) }
        if battery.isCharging { return EcoTheme.brandSoft }
        if battery.percentage <= 20 { return EcoTheme.amberSoft }
        return EcoTheme.glow(for: model.mode)
    }

    private var batterySymbol: String {
        let battery = model.metrics.battery
        if battery.timestamp == .distantPast { return "desktopcomputer" }
        if battery.isExternalPower {
            return battery.isCharging ? "bolt.fill" : "plug.fill"
        }
        switch battery.percentage {
        case 88...: return "battery.100"
        case 63..<88: return "battery.75"
        case 38..<63: return "battery.50"
        case 13..<38: return "battery.25"
        default: return "battery.0"
        }
    }

    private var heroCaption: String {
        let battery = model.metrics.battery
        if !battery.isAvailable { return "本机状态" }
        if battery.isExternalPower {
            if battery.isCharging { return "充电中" }
            return battery.isFullyCharged ? "已充满" : "电源适配器"
        }
        return "预计可用"
    }

    private var heroValue: String {
        let battery = model.metrics.battery
        if !battery.isAvailable { return "外接供电" }
        if battery.isExternalPower {
            if battery.isCharging {
                if let minutes = battery.minutesToFull { return formatDuration(minutes) }
                return "充电中"
            }
            return "外接供电"
        }
        if let minutes = battery.remainingMinutes { return formatDuration(minutes) }
        return "估算中"
    }

    private var heroSubtitle: String {
        let battery = model.metrics.battery
        if !battery.isAvailable {
            let hw = model.metrics.hardware
            return "无内置电池 · \(hw.memorySummary) 内存 · \(hw.physicalCores) 核"
        }
        var parts: [String] = []
        if let health = battery.health {
            parts.append(String(format: "电池健康 %.0f%%", health * 100))
        }
        if let cycles = battery.cycleCount {
            parts.append("\(cycles) 次循环")
        }
        if parts.isEmpty { return "电池信息不可用" }
        return parts.joined(separator: " · ")
    }

    private func formatDuration(_ minutes: Int) -> String {
        let total = max(0, minutes)
        let hours = total / 60
        let mins = total % 60
        if hours > 0 {
            return mins == 0 ? "\(hours) 小时" : "\(hours) 小时 \(mins) 分"
        }
        return "\(mins) 分钟"
    }

    // MARK: - Cores

    private var coresSection: some View {
        let hw = model.metrics.hardware
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text("计算核心")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(coreSummaryText(hw))
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            CoreBarsView(cores: model.metrics.cores, mode: model.mode)
        }
    }

    private func coreSummaryText(_ hw: HardwareProfile) -> String {
        if hw.efficiencyCores > 0 {
            return "\(hw.performanceCores)P + \(hw.efficiencyCores)E · \(hw.totalCores) 核"
        }
        if hw.totalCores > hw.physicalCores {
            return "\(hw.physicalCores) 核 · \(hw.totalCores) 线程"
        }
        return "\(hw.totalCores) 核 · 无独立能效簇"
    }

    // MARK: - Metrics

    private var metricsRow: some View {
        let pressure = model.metrics.cpuPressure
        let memory = model.metrics.memory
        let usedGB = Double(memory.usedBytes) / Double(1_073_741_824)
        let totalGB = Double(memory.totalBytes) / Double(1_073_741_824)
        let memoryDetail: String
        if memory.pressureLevel >= 4 {
            memoryDetail = String(format: "共 %.0f GB · 紧张", totalGB)
        } else if memory.pressureLevel >= 2 {
            memoryDetail = String(format: "共 %.0f GB · 偏高", totalGB)
        } else {
            memoryDetail = String(format: "共 %.0f GB", totalGB)
        }

        let power = model.metrics.battery.powerWatts
        let powerValue = power.map { String(format: "%.1f", $0) } ?? "—"
        let powerDetail: String
        if !model.metrics.battery.isAvailable {
            powerDetail = "整机功耗"
        } else if model.metrics.battery.isExternalPower {
            powerDetail = "适配器输入"
        } else {
            powerDetail = "电池放电"
        }
        let maxPower = max(12.0, (model.powerHistory.max() ?? 12) * 1.18)
        let modeTint: Color = model.mode == .off ? EcoTheme.slate : EcoTheme.glow(for: model.mode)
        let pressureTint: Color = pressure > 0.78 ? EcoTheme.amberSoft : modeTint

        return HStack(alignment: .center, spacing: 12) {
            MetricCell(
                label: "CPU 压力",
                value: String(format: "%.0f", pressure * 100),
                unit: "%",
                detail: String(format: "负载 %.1f", model.metrics.loadAverage),
                history: model.cpuHistory,
                range: 0...1,
                tint: pressureTint
            )

            VerticalHairline().frame(height: 64)

            MetricCell(
                label: "内存",
                value: String(format: "%.1f", usedGB),
                unit: "GB",
                detail: memoryDetail,
                history: model.memoryHistory,
                range: 0...1,
                tint: EcoTheme.memory
            )

            VerticalHairline().frame(height: 64)

            MetricCell(
                label: "功耗",
                value: powerValue,
                unit: "W",
                detail: powerDetail,
                history: model.powerHistory,
                range: 0...maxPower,
                tint: modeTint
            )
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            Text("保留 ProMotion 与屏幕亮度 · 完全本地")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.tertiary)
            Spacer()
            Text("v\(EcoTheme.version)")
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
    }
}