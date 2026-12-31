import Foundation

/// Languages supported by the app UI and model display strings.
/// Adding a language only needs a new case plus a table in `L10n`.
public enum EcoLanguage: String, CaseIterable, Sendable {
    case zhHans = "zh-Hans"
    case en = "en"

    public var localeIdentifier: String {
        switch self {
        case .zhHans: return "zh_CN"
        case .en: return "en_US"
        }
    }
}

/// Lightweight in-app localization.
///
/// Strings live in Swift tables so the custom `build_app.sh` packaging does not depend on a
/// resource bundle. The app follows the system's primary preferred language: Chinese variants
/// get Simplified Chinese, every other language gets English. `ecocore.language` in
/// UserDefaults or the `ECOCORE_LANG` environment variable can force a language (used by tests
/// and useful for debugging).
public enum L10n {
    public static let overrideDefaultsKey = "ecocore.language"

    public static var language: EcoLanguage {
        if let raw = ProcessInfo.processInfo.environment["ECOCORE_LANG"],
           let forced = language(for: raw) {
            return forced
        }
        if let raw = UserDefaults.standard.string(forKey: overrideDefaultsKey),
           let forced = language(for: raw) {
            return forced
        }
        let primary = Locale.preferredLanguages.first ?? "en"
        return primary.lowercased().hasPrefix("zh") ? .zhHans : .en
    }

    public static func language(for identifier: String) -> EcoLanguage? {
        let lower = identifier.lowercased()
        if lower.hasPrefix("zh") { return .zhHans }
        if lower.hasPrefix("en") { return .en }
        return nil
    }

    public static func t(_ key: String) -> String {
        string(key, language: language)
    }

    public static func format(_ key: String, _ args: CVarArg...) -> String {
        render(key, language: language, args: args)
    }

    public static func string(_ key: String, language: EcoLanguage) -> String {
        tables[language.rawValue]?[key] ?? tables[EcoLanguage.en.rawValue]?[key] ?? key
    }

    public static func format(_ key: String, language: EcoLanguage, _ args: CVarArg...) -> String {
        render(key, language: language, args: args)
    }

    /// Keys available for every supported language (used by tests to catch missing translations).
    static var allKeys: [String] {
        Array(Set(tables.values.flatMap { $0.keys })).sorted()
    }

    static func hasKey(_ key: String, language: EcoLanguage) -> Bool {
        tables[language.rawValue]?[key] != nil
    }

    private static func render(_ key: String, language: EcoLanguage, args: [CVarArg]) -> String {
        let template = string(key, language: language)
        guard !args.isEmpty else { return template }
        return String(format: template, locale: Locale(identifier: language.localeIdentifier), arguments: args)
    }

    private static let tables: [String: [String: String]] = [
        EcoLanguage.zhHans.rawValue: zhHans,
        EcoLanguage.en.rawValue: en
    ]

    private static let zhHans: [String: String] = [
        "metric.powerCharge": "电池充电功率",
        "status.error": "无法保存恢复记录 · 已跳过未记录的进程",
        "status.empty": "当前没有可降级的进程",
        "status.failed": "已降级 %d 个进程，%d 个未生效 · 冻结 %d 个应用",
        "meter.average": "平均功耗",
        "meter.delta": "较关闭 %+.1f W",
        "meter.base": "关闭时 %.1f W",
        "meter.note": "关闭时 %.1f W · 最近 %d 次读数，负载变化也会影响结果",
        "meter.sampling": "采集中…",
        "meter.active": "已在后台记录功耗，可以收起面板。",
        "meter.collect": "正在后台记录关闭时的功耗，可以收起面板。",
        "meter.ready": "已记录关闭时的功耗，切换模式后会自动对比。",
        "meter.needBase": "暂无对照数据。下次切到「关闭」时会自动记录。",
        "meter.waiting": "系统尚未更新功耗，收起面板后会继续采集。",
        "metric.lastReport": "上次读数",
        "meter.stale": "功耗读数更新过慢，暂不计算差值。",
        "meter.paused": "暂无可比较的功耗数据",

        // Modes
        "mode.off.short": "关闭",
        "mode.efficiency.short": "能效核心",
        "mode.extreme.short": "极致单核",
        "mode.off.title": "关闭",
        "mode.efficiency.title": "能效核心优先",
        "mode.extreme.title": "极致省电 · 单核",
        "mode.off.summary": "系统默认调度，未接管任何进程",
        "mode.efficiency.summary": "降低可管理进程的调度优先级，由系统分配核心",
        "mode.extreme.summary": "间歇暂停后台应用，限制前台 CPU 用量。下载和同步可能延迟",
        "mode.selector": "工作模式",
        "mode.selector.a11y": "选择工作模式",

        // Strategies
        "strategy.wide": "宽能效簇策略",
        "strategy.quad": "四核能效簇策略",
        "strategy.dual": "双核能效簇策略",
        "strategy.single": "单能效簇策略",
        "strategy.intelQoS": "后台 QoS 策略",
        "strategy.generic": "通用后台策略",

        // Hardware
        "hardware.cores": "%d 核",
        "hardware.coresThreads": "%d 核 · %d 线程",
        "hardware.coresNoCluster": "%d 核 · 无独立能效簇",
        "hardware.peSummary": "%dP + %dE · %d 核",
        "hardware.memoryUnknown": "内存未知",

        // Menu bar
        "menubar.help": "EcoCore · %@",
        "menubar.a11y": "EcoCore，%@，电量 %d%%",
        "menubar.a11yNoBattery": "EcoCore，%@",

        // Status lines
        "status.restoring": "正在收尾恢复 · 仍有 %d 个进程待恢复",
        "status.off.idle": "系统默认调度 · 未接管任何进程",
        "status.off.restored": "已恢复系统默认调度 · 0 残留进程",
        "status.takingOver": "正在接管进程…",
        "status.eff.audioGlobal": "检测到音频播放 · 已暂缓降级",
        "status.eff.audioManaged": "已降低 %d 个进程的优先级 · 音频保护中",
        "status.eff.audioPlaying": "正在播放音频 · 音频/会议应用保持正常优先级",
        "status.eff.managedE": "已降低 %d 个进程的优先级 · 优先使用能效核",
        "status.eff.managedQoS": "已接管 %d 个进程 · 已降为后台 QoS",
        "status.ext.audioGlobal": "检测到音频播放 · 已暂缓降级、冻结与限速",
        "status.ext.audioFrozen": "已冻结 %d 个后台应用 · 音频/会议前台不限速",
        "status.ext.audioNone": "音频/会议前台不限速 · 后台暂无冻结对象",
        "status.ext.frozen": "已间歇冻结 %d 个后台应用 · 前台预算 1 核",
        "status.ext.none": "前台预算 1 核 · 暂无后台应用需要冻结",

        // Hero / battery
        "hero.noBattery": "无内置电池",
        "hero.caption.local": "本机状态",
        "hero.caption.charging": "充电中",
        "hero.caption.charged": "已充满",
        "hero.caption.adapter": "电源适配器",
        "hero.caption.remaining": "预计可用",
        "hero.value.external": "外接供电",
        "hero.value.estimating": "估算中",
        "hero.subtitle.desktop": "无内置电池 · %@ 内存 · %d 核",
        "hero.health": "电池健康 %.0f%%",
        "hero.cycles": "%d 次循环",
        "hero.infoUnavailable": "电池信息不可用",
        "duration.hours": "%d 小时",
        "duration.hoursMinutes": "%d 小时 %d 分",
        "duration.minutes": "%d 分钟",
        "battery.level": "电池电量",

        // Impact / savings
        "impact.title": "优化效果",
        "impact.estimateTag": "保守估算",
        "impact.savedLabel": "预计节省",
        "impact.savedOff": "未开启优化",
        "impact.savedOffDetail": "系统默认调度",
        "impact.runtimeGain": "约 +%d 分钟续航",
        "impact.runtimePct": "+%.0f%% 续航",
        "impact.batteryOnly": "使用电池时显示续航估算",
        "impact.noCluster": "无独立能效核：收益来自冻结与限速",
        "impact.paused": "音频播放中，暂缓降级",
        "impact.managed": "%d 个进程已接管",
        "impact.frozen": "%d 个应用已冻结",
        "impact.throttled": "前台限速中",
        "impact.unthrottled": "前台未限速",
        "impact.audioPauseTag": "音频时暂缓",
        "impact.note": "仅估算能效核调度，不含屏幕与冻结应用",

        // Scheduling visualisation
        "sched.title": "核调度",
        "sched.p": "P 核",
        "sched.e": "E 核",
        "sched.cores": "核心",
        "sched.pHintActive": "前台与系统",
        "sched.pHintOff": "系统默认调度",
        "sched.pHintNoCluster": "全部逻辑核心",
        "sched.eHintActive": "已接管的后台与用户进程",
        "sched.eHintOff": "系统默认调度",
        "sched.rowA11y": "%@ %d 个",

        // Metrics
        "metric.cpu": "CPU 压力",
        "metric.cpuDetail": "负载 %.1f",
        "metric.memory": "内存",
        "metric.memoryTotal": "共 %.0f GB",
        "metric.memoryTotalHigh": "共 %.0f GB · 偏高",
        "metric.memoryTotalTight": "共 %.0f GB · 紧张",
        "metric.power": "功耗",
        "metric.powerSystem": "整机功耗",
        "metric.powerAdapter": "适配器输入",
        "metric.powerBattery": "电池放电",

        // Footer / quit
        "footer.local": "本地运行 · 屏幕亮度与刷新率不变",
        "footer.version": "v%@",
        "quit.title": "退出",
        "quit.label": "退出 EcoCore",
        "quit.help": "退出 EcoCore 并恢复全部进程"
    ]

    private static let en: [String: String] = [
        "metric.powerCharge": "Battery charging",
        "status.error": "Recovery log unavailable · unrecorded processes skipped",
        "status.empty": "No eligible processes",
        "status.failed": "%d lowered · %d failed · %d apps paused",
        "meter.average": "Mean draw",
        "meter.delta": "vs Off %+.1f W",
        "meter.base": "Off %.1f W",
        "meter.note": "Off %.1f W · Last %d readings. Other workloads affect draw.",
        "meter.sampling": "Sampling…",
        "meter.active": "Sampling continues in the background.",
        "meter.collect": "Recording the Off baseline in the background.",
        "meter.ready": "Baseline ready. Switch modes for an automatic comparison.",
        "meter.needBase": "A baseline will be recorded next time you select Off.",
        "meter.waiting": "Waiting for a fresh reading. Sampling continues in the background.",
        "metric.lastReport": "Last reported",
        "meter.stale": "Power readings are updating too slowly to compare.",
        "meter.paused": "Power comparison unavailable",

        // Modes
        "mode.off.short": "Off",
        "mode.efficiency.short": "Efficiency",
        "mode.extreme.short": "Extreme",
        "mode.off.title": "Off",
        "mode.efficiency.title": "Efficiency priority",
        "mode.extreme.title": "Maximum savings · Single core",
        "mode.off.summary": "System default scheduling; no processes managed",
        "mode.efficiency.summary": "Lower process priority and let macOS choose the cores",
        "mode.extreme.summary": "Pause background apps and limit foreground CPU. Downloads and sync may be delayed.",
        "mode.selector": "Mode",
        "mode.selector.a11y": "Choose a mode",

        // Strategies
        "strategy.wide": "Wide efficiency-cluster strategy",
        "strategy.quad": "Quad efficiency-cluster strategy",
        "strategy.dual": "Dual efficiency-cluster strategy",
        "strategy.single": "Single efficiency-cluster strategy",
        "strategy.intelQoS": "Background QoS strategy",
        "strategy.generic": "Generic background strategy",

        // Hardware
        "hardware.cores": "%d cores",
        "hardware.coresThreads": "%d cores · %d threads",
        "hardware.coresNoCluster": "%d cores · no separate efficiency cluster",
        "hardware.peSummary": "%dP + %dE · %d cores",
        "hardware.memoryUnknown": "Memory unknown",

        // Menu bar
        "menubar.help": "EcoCore · %@",
        "menubar.a11y": "EcoCore, %@, %d%% battery",
        "menubar.a11yNoBattery": "EcoCore, %@",

        // Status lines
        "status.restoring": "Finishing restore · %d processes remaining",
        "status.off.idle": "System default scheduling · no processes managed",
        "status.off.restored": "System default scheduling restored · 0 residual processes",
        "status.takingOver": "Taking over processes…",
        "status.eff.audioGlobal": "Audio playing · demotion paused",
        "status.eff.audioManaged": "%d processes at lower priority · audio protected",
        "status.eff.audioPlaying": "Audio playing · audio/call apps keep normal priority",
        "status.eff.managedE": "%d processes at lower priority · efficiency preferred",
        "status.eff.managedQoS": "%d processes managed · background QoS applied",
        "status.ext.audioGlobal": "Audio playing · demotion, freeze and throttle paused",
        "status.ext.audioFrozen": "%d background apps frozen · audio/call foreground unthrottled",
        "status.ext.audioNone": "Audio/call foreground unthrottled · no background apps to freeze",
        "status.ext.frozen": "%d apps paused between pulses · 1-core budget",
        "status.ext.none": "1-core budget · no background apps to pause",

        // Hero / battery
        "hero.noBattery": "No internal battery",
        "hero.caption.local": "This Mac",
        "hero.caption.charging": "Charging",
        "hero.caption.charged": "Charged",
        "hero.caption.adapter": "Power adapter",
        "hero.caption.remaining": "Time remaining",
        "hero.value.external": "Plugged in",
        "hero.value.estimating": "Estimating",
        "hero.subtitle.desktop": "No internal battery · %@ memory · %d cores",
        "hero.health": "Battery health %.0f%%",
        "hero.cycles": "%d cycles",
        "hero.infoUnavailable": "Battery info unavailable",
        "duration.hours": "%d hr",
        "duration.hoursMinutes": "%d hr %d min",
        "duration.minutes": "%d min",
        "battery.level": "Battery level",

        // Impact / savings
        "impact.title": "Impact",
        "impact.estimateTag": "Conservative estimate",
        "impact.savedLabel": "Estimated saved",
        "impact.savedOff": "Optimization off",
        "impact.savedOffDetail": "System default scheduling",
        "impact.runtimeGain": "≈ +%d min runtime",
        "impact.runtimePct": "+%.0f%% runtime",
        "impact.batteryOnly": "Runtime estimate appears on battery",
        "impact.noCluster": "No efficiency cluster: savings come from freezing and throttling",
        "impact.paused": "Audio playing; demotion paused",
        "impact.managed": "%d processes managed",
        "impact.frozen": "%d apps frozen",
        "impact.throttled": "Foreground throttled",
        "impact.unthrottled": "Foreground unthrottled",
        "impact.audioPauseTag": "Paused for audio",
        "impact.note": "Efficiency-core scheduling only; excludes display and frozen apps",

        // Scheduling visualisation
        "sched.title": "Core scheduling",
        "sched.p": "P cores",
        "sched.e": "E cores",
        "sched.cores": "Cores",
        "sched.pHintActive": "Foreground & system",
        "sched.pHintOff": "System default",
        "sched.pHintNoCluster": "All logical CPUs",
        "sched.eHintActive": "Managed background & user work",
        "sched.eHintOff": "System default",
        "sched.rowA11y": "%@ %d",

        // Metrics
        "metric.cpu": "CPU pressure",
        "metric.cpuDetail": "Load %.1f",
        "metric.memory": "Memory",
        "metric.memoryTotal": "%.0f GB total",
        "metric.memoryTotalHigh": "%.0f GB total · high",
        "metric.memoryTotalTight": "%.0f GB total · tight",
        "metric.power": "Power",
        "metric.powerSystem": "System power",
        "metric.powerAdapter": "Adapter input",
        "metric.powerBattery": "Battery discharge",

        // Footer / quit
        "footer.local": "Local only · Display settings unchanged",
        "footer.version": "v%@",
        "quit.title": "Quit",
        "quit.label": "Quit EcoCore",
        "quit.help": "Quit EcoCore and restore every process"
    ]
}
