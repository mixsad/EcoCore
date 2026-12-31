import SwiftUI

/// A pocket field notebook. Only the visible illustration has a motion clock.
public struct DashboardView: View {
    @ObservedObject private var model: DashboardModel
    private let onQuit: () -> Void

    public init(model: DashboardModel, onQuit: @escaping () -> Void = {}) {
        self.model = model
        self.onQuit = onQuit
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            header
            HStack(spacing: 18) {
                BatterySketch(battery: model.metrics.battery, mode: model.mode, visible: model.panelVisible)
                VStack(alignment: .leading, spacing: 4) {
                    Text(heroCaption).foregroundStyle(EcoTheme.muted)
                    Text(heroValue).font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                    Text(heroSubtitle).foregroundStyle(EcoTheme.muted).lineLimit(2)
                }
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ModeSelector(selected: model.mode, onSelect: model.setMode)
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 7, height: 7)
                Text(statusLine).font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.78)
            }
            .help(model.status.lastError ?? model.mode.summary)
            impactSection
            metricsRow
            CoreSchedulingView(cores: model.metrics.cores)
            Hairline()
            footer
        }
        .foregroundStyle(EcoTheme.ink)
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 13)
        .frame(width: EcoTheme.panelWidth)
        .background(EcoBackdrop())
        .background(PanelVisibility(changed: model.panelVisibilityChanged))
        .onDisappear { model.panelVisibilityChanged(false) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "leaf.fill").font(.system(size: 20)).foregroundStyle(EcoTheme.accent)
                .rotationEffect(.degrees(-12))
            Text("EcoCore")
                .font(.custom("Noteworthy-Bold", size: 23))
                .rotationEffect(.degrees(-2))
                .background(alignment: .bottom) {
                    PencilRule().stroke(EcoTheme.mint, lineWidth: 6).frame(height: 6)
                }
            Spacer(minLength: 10)
            let hardware = model.metrics.hardware
            VStack(alignment: .trailing, spacing: 1) {
                Text(hardware.chipName).font(.system(size: 12, weight: .bold, design: .rounded))
                Text(hardware.localizedCoreSummary).font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(EcoTheme.muted)
            }
            .lineLimit(1).minimumScaleFactor(0.78).help(hardware.localizedStrategyName)
        }
    }

    private var statusColor: Color {
        let state = model.status
        if !state.lastRestoreClean || state.failedDemotionCount > 0 || state.lastError != nil { return EcoTheme.warning }
        return EcoTheme.tint(for: model.mode)
    }

    private var statusLine: String {
        let status = model.status
        let synced = status.mode == model.mode
        if status.lastError != nil { return L10n.t("status.error") }
        if !synced { return L10n.t("status.takingOver") }
        if status.failedDemotionCount > 0 {
            return L10n.format("status.failed", status.managedProcessCount, status.failedDemotionCount, status.frozenGroupCount)
        }
        switch model.mode {
        case .off:
            if !status.lastRestoreClean {
                return L10n.format("status.restoring", status.residualProcessCount)
            }
            if status.lastUpdated == .distantPast {
                return L10n.t("status.off.idle")
            }
            return L10n.t("status.off.restored")
        case .efficiency:
            if status.isAudioGlobalPause { return L10n.t("status.eff.audioGlobal") }
            if status.isAudioPaused {
                if status.managedProcessCount > 0 {
                    return L10n.format("status.eff.audioManaged", status.managedProcessCount)
                }
                return L10n.t("status.eff.audioPlaying")
            }
            guard status.managedProcessCount > 0 else { return L10n.t("status.empty") }
            if model.metrics.hardware.strategy.supportsEfficiencyCluster {
                return L10n.format("status.eff.managedE", status.managedProcessCount)
            }
            return L10n.format("status.eff.managedQoS", status.managedProcessCount)
        case .extreme:
            if status.isAudioGlobalPause { return L10n.t("status.ext.audioGlobal") }
            if status.isAudioPaused {
                if status.frozenGroupCount > 0 {
                    return L10n.format("status.ext.audioFrozen", status.frozenGroupCount)
                }
                return L10n.t("status.ext.audioNone")
            }
            if status.frozenGroupCount > 0 {
                return L10n.format("status.ext.frozen", status.frozenGroupCount)
            }
            return L10n.t("status.ext.none")
        }
    }

    private var heroCaption: String {
        let battery = model.metrics.battery
        if !battery.isAvailable { return L10n.t("hero.caption.local") }
        if battery.isExternalPower {
            if battery.isCharging { return L10n.t("hero.caption.charging") }
            return battery.isFullyCharged ? L10n.t("hero.caption.charged") : L10n.t("hero.caption.adapter")
        }
        return L10n.t("hero.caption.remaining")
    }

    private var heroValue: String {
        let battery = model.metrics.battery
        if !battery.isAvailable { return L10n.t("hero.value.external") }
        if battery.isExternalPower {
            if battery.isCharging {
                if let minutes = battery.minutesToFull { return formatDuration(minutes) }
                return L10n.t("hero.caption.charging")
            }
            return L10n.t("hero.value.external")
        }
        if let minutes = battery.remainingMinutes { return formatDuration(minutes) }
        return L10n.t("hero.value.estimating")
    }

    private var heroSubtitle: String {
        let battery = model.metrics.battery
        if !battery.isAvailable {
            let hw = model.metrics.hardware
            return L10n.format("hero.subtitle.desktop", hw.memorySummary, hw.physicalCores)
        }
        var parts: [String] = []
        if let health = battery.health {
            parts.append(L10n.format("hero.health", health * 100))
        }
        if let cycles = battery.cycleCount {
            parts.append(L10n.format("hero.cycles", cycles))
        }
        if parts.isEmpty { return L10n.t("hero.infoUnavailable") }
        return parts.joined(separator: " · ")
    }

    private func formatDuration(_ minutes: Int) -> String {
        let total = max(0, minutes)
        let hours = total / 60
        let mins = total % 60
        if hours > 0 {
            return mins == 0
                ? L10n.format("duration.hours", hours)
                : L10n.format("duration.hoursMinutes", hours, mins)
        }
        return L10n.format("duration.minutes", mins)
    }

    private var impactSection: some View {
        let comparison = model.comparison
        let average = comparison.average.map { String(format: "%.1f W", $0) } ?? "—"
        let delta = comparison.delta
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L10n.t("meter.average")).font(.system(size: 12, weight: .semibold))
                Text(average).font(.system(size: 18, weight: .bold, design: .rounded))
                Spacer(minLength: 0)
                if let delta {
                    Text(L10n.format("meter.delta", delta))
                        .foregroundStyle(abs(delta) < 0.05 ? EcoTheme.muted : (delta < 0 ? EcoTheme.accent : EcoTheme.warning))
                } else if comparison.average == nil && canMeasure && !comparison.stale {
                    Text(L10n.t("meter.sampling")).foregroundStyle(EcoTheme.muted)
                } else if let base = comparison.baseline, model.mode != .off {
                    Text(L10n.format("meter.base", base))
                }
            }
            .monospacedDigit().font(.system(size: 12, weight: .semibold, design: .rounded))
            Text(meterNote).font(.system(size: 10.8, weight: .medium)).foregroundStyle(EcoTheme.muted)
        }
        .lineLimit(1).minimumScaleFactor(0.77)
        .padding(.horizontal, 13).padding(.vertical, 9)
        .background(InkBox().fill(EcoTheme.mint.opacity(0.44)))
        .overlay(InkBox().stroke(EcoTheme.accent.opacity(0.7), lineWidth: 1.25))
        .accessibilityElement(children: .combine)
    }

    private var canMeasure: Bool {
        PowerComparison.canMeasure(model.metrics.battery, mode: model.mode, status: model.status)
    }

    private var meterNote: String {
        if model.comparison.stale { return L10n.t("meter.stale") }
        guard canMeasure else { return L10n.t("meter.paused") }
        if model.comparison.waitingForUpdate && model.comparison.average == nil {
            return L10n.t("meter.waiting")
        }
        if model.mode == .off {
            return L10n.t(model.comparison.baseline == nil ? "meter.collect" : "meter.ready")
        }
        if model.comparison.average == nil { return L10n.t("meter.active") }
        guard let base = model.comparison.baseline else { return L10n.t("meter.needBase") }
        return L10n.format("meter.note", base, model.comparison.samples.count)
    }

    // MARK: - Metrics

    private var metricsRow: some View {
        let pressure = model.metrics.cpuPressure
        let memory = model.metrics.memory
        let usedGB = Double(memory.usedBytes) / Double(1_073_741_824)
        let totalGB = Double(memory.totalBytes) / Double(1_073_741_824)
        let memoryDetail: String
        if memory.pressureLevel >= 4 {
            memoryDetail = L10n.format("metric.memoryTotalTight", totalGB)
        } else if memory.pressureLevel >= 2 {
            memoryDetail = L10n.format("metric.memoryTotalHigh", totalGB)
        } else {
            memoryDetail = L10n.format("metric.memoryTotal", totalGB)
        }

        let battery = model.metrics.battery
        let power = battery.powerWatts
        let powerValue = power.map { String(format: "%.1f", $0) } ?? "—"
        let powerDetail: String
        switch battery.meter {
        case .system: powerDetail = L10n.t("metric.powerSystem")
        case .adapter: powerDetail = L10n.t("metric.powerAdapter")
        case .discharge: powerDetail = L10n.t("metric.powerBattery")
        case .charge: powerDetail = L10n.t("metric.powerCharge")
        }
        let maxPower = max(12.0, (model.powerHistory.max() ?? 12) * 1.18)
        let modeTint: Color = EcoTheme.accent
        let pressureTint: Color = pressure > 0.78 ? EcoTheme.warning : EcoTheme.muted

        return HStack(alignment: .center, spacing: 20) {
            MetricCell(
                label: L10n.t("metric.cpu"),
                value: String(format: "%.0f", pressure * 100),
                unit: "%",
                detail: L10n.format("metric.cpuDetail", model.metrics.loadAverage),
                history: model.cpuHistory,
                range: 0...1,
                tint: pressureTint
            )

            MetricCell(
                label: L10n.t("metric.memory"),
                value: String(format: "%.1f", usedGB),
                unit: "GB",
                detail: memoryDetail,
                history: model.memoryHistory,
                range: 0...1,
                tint: EcoTheme.memory
            )

            MetricCell(
                label: L10n.t("metric.power"),
                value: powerValue,
                unit: "W",
                detail: model.comparison.stale || model.comparison.waitingForUpdate ? L10n.t("metric.lastReport") : powerDetail,
                history: model.comparison.stale ? [] : model.powerHistory,
                range: 0...maxPower,
                tint: modeTint
            )
        }
    }

    private var footer: some View {
        HStack(spacing: 7) {
            Text(L10n.format("footer.version", EcoTheme.version)).bold()
            Text(L10n.t("footer.local")).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Button(action: onQuit) {
                Label(L10n.t("quit.title"), systemImage: "power").font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10).frame(height: 25)
                    .overlay(InkBox().stroke(EcoTheme.muted, lineWidth: 1.1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(L10n.t("quit.help"))
            .accessibilityLabel(L10n.t("quit.label")).accessibilityHint(L10n.t("quit.help"))
        }
        .font(.system(size: 10.5, weight: .medium)).foregroundStyle(EcoTheme.muted)
    }
}
