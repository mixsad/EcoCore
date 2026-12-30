# EcoCore 设计文档

本文记录 EcoCore 1.2.2 的技术调研结论、硬件自适应策略、调度算法、恢复不变量、Liquid Glass UI 规格与测试/发布流程，供二次开发与 GitHub 贡献者参考。实测数据见 [`AUDIT-REPORT.md`](AUDIT-REPORT.md)。

## 1. 背景与目标

M1 Pro 的 10 核 CPU 由 8 个性能核（P）与 2 个能效核（E）组成。日常负载（浏览器、文档、即时通讯、后台同步）下，系统调度器出于延迟优先仍会频繁使用 P 核，导致离电续航明显短于硬件潜力。

EcoCore 的目标：

1. 不改变屏幕体验（ProMotion 刷新率、亮度、True Tone、键盘背光全部保留）；
2. 不依赖 root、kext、私有内核接口或注入；
3. 提供两档可选策略：**仅能效核心** 与 **极致省电 · 单核**；
4. 菜单栏面板实时展示电量、CPU 压力、内存、实时功耗与每核占用；
5. 随时可逆：关闭模式、退出 App、收到终止信号时彻底恢复默认调度，并主动回读核验；
6. 自动读取任何 Mac 的真实硬件拓扑并选择安全、合适的策略参数，而非写死 M1 Pro。

## 2. 前期调研结论（本机实测，M1 Pro / macOS 27.3.1）

| 项目 | 结果 |
| --- | --- |
| `setpriority(PRIO_DARWIN_PROCESS, pid, PRIO_DARWIN_BG)` | 对同用户任意进程生效，**无需 root** |
| 运行中降级 / 恢复 | `setpriority(..., 0)`，0.5 秒内生效；`pti_priority`：普通 31，后台 4 |
| 启动时带 `taskpolicy -b` 的进程 | 之后 `setpriority(0)` 无法恢复满速（20 秒内仍慢）→ 禁止对常驻进程预降级 |
| 吞吐对比 | 默认 ~1030 M ops/s → 后台带 250–320 M ops/s（慢 3.3–4.1 倍） |
| 单次操作延迟 | 默认 2.07 ns/op → 运行时降级 8.44–11.65 ns/op |
| 拓扑 | `IODeviceTree:/cpus` 的 `logical-cpu-id` 0、1 为 E 核，2–9 为 P 核；与 `host_processor_info` 索引一致；`hw.perflevel0/1.physicalcpu` 直接给出 P/E 数量 |
| 电池 | `CycleCount`、`BatteryData.AppleRawMaxCapacity=4728`、`DesignCapacity=6075`、`Voltage=12.55 V`、可用满充 ≈ 59.33 Wh（设计 76.24 Wh，健康 77.8%） |
| 满充哨兵 | `AvgTimeToFull` / `TimeRemaining` 可能为 `65535`，必须过滤 |
| 音频活动 | CoreAudio 缓存输出/输入设备列表（`kAudioHardwarePropertyDevices` + 属性监听失效），`DeviceIsRunningSomewhere` 判断是否有输出或麦克风 IO；macOS 14.4+ `ProcessObjectList` 的 `IsRunningOutput` / `IsRunningInput` 精确列出正在发声或采集音频的 pid |
| 进程归属 | `responsibility_get_pid_responsible_for_pid` 可用，`dlsym` 动态解析；WebKit / Electron helper 可归到宿主 App |
| 功耗（macOS 27） | 未授权进程的 `PowerTelemetryData` 计数冻结 5–6 秒不变；IOReport Energy Model 需 entitlement；AppleSMC `PSTR` key 可无 root 实时读取整机瓦数（`flt `，0.5 s 更新） |
| 先例 | App Tamer 2.7 的 “Run this app on the CPU's efficiency cores” 即基于 `setpriority`；BerryStat 展示了按 `.app` bundle 分组、responsibility API、心跳与 `SIGSTOP` 节拍 |

## 3. 架构

```text
┌──────────────────────────── EcoCore.app (LSUIElement) ────────────────────────────┐
│  EcoCoreApp (@main MenuBarExtra .window)   AppDelegate (SIGTERM/SIGINT, terminate) │
│         │                                         │                                │
│         ▼                                         ▼                                │
│  DashboardModel (@MainActor, @Published) ──► EcoLifecycle.shared (退出恢复钩子)    │
│     │  ▲           │                                                               │
│     │  │ 1s poll   │ setMode / shutdown                                           │
│     │  │           ▼                                                               │
│  MetricsSampler   ModeController ──► EngineRuntime (live or injected fake)         │
│     │              │                     ├─ ProcessScanner (libproc + responsibility)│
│     │              │                     ├─ setpriority / PROC_PIDTASKINFO         │
│     │              │                     ├─ kill(SIGSTOP/SIGCONT)                  │
│     │              │                     ├─ AudioActivity (CoreAudio HAL)           │
│     │              │                     ├─ FrontmostTracker (main-thread snapshot) │
│     │              │                     └─ eco_task_cpu_time (Mach timebase 换算)  │
│     ▼              ▼                                                               │
│  DashboardView (SwiftUI + Liquid Glass) ← Theme / Components / GlassCompat         │
└───────────────────────────────────────────────────────────────────────────────────┘
```

### 模块职责

- **EcoCoreKit/Core**：纯逻辑，不依赖 SwiftUI；除 `FrontmostTracker` 只在主线程更新快照外，引擎全部在自己的串行队列运行。
- **EcoCoreKit/UI**：`DashboardModel` 每秒在专用串行队列采样 `MetricsSampler`，回到主线程发布；`DashboardView` 只读模型并驱动 SwiftUI 动效。
- **CProc**：薄 C shim，封装 `proc_listpids`、`proc_pidinfo`、`proc_pidpath`、`kill(pid, 0)`、`dlsym(responsibility_get_pid_responsible_for_pid)`、`ec_pid_priority`（`PROC_PIDTASKINFO.pti_priority`）、`ec_task_cpu_time`（`mach_timebase_info` 换算为纳秒）、`ec_smc_read_float`（AppleSMC `PSTR` 等 4 字符 key）。
- **EcoBench**：独立可执行文件 `eco-bench`，提供可复现的 A/B 交错功耗基准，用于验证模式切换对整机功率的实际影响。

## 4. 硬件自适应

### 4.1 `CoreTopology`

- P 核数：`hw.perflevel0.physicalcpu`；E 核数：`hw.perflevel1.physicalcpu`（Apple Silicon 必填；Intel 回退 0）。
- E 核逻辑索引：解析 `IODeviceTree:/cpus` 每个节点 `cluster-type` 为 `E` 的 `logical-cpu-id`；与 `host_processor_info` 返回的每核序号一一对应，界面按真实拓扑渲染，而不是写死「8 性能核 + 2 能效核」。
- 芯片名：`machdep.cpu.brand_string`。

### 4.2 `HardwareProfile` 与 `StrategyProfile`

`HardwareProfile.classify(chipName:efficiencyCores:)` 用正则与关键字识别 M 系列代数（正则 `M[0-9]+` 支持任意代数，测试覆盖 M1、M2、M3、M4、M5、M7）和档位（基础款 / Pro / Max / Ultra），以及 Intel 与未知；`StrategyProfile.make(performanceCores:efficiencyCores:tier:totalMemoryBytes:)` 只看**真实 E 核数量**生成策略，因此未来新芯片无需改表即可获得合理默认值：

| E 核数 | 策略名 | 心跳周期 / 脉冲 | 扫描间隔 | 极致预算 |
| --- | --- | --- | --- | --- |
| ≥ 6 | 宽能效簇策略 | 1.6 s / 0.16 s | 总核 ≥ 12 ? 1.5 s : 2.0 s | 1.0 核，债务上限 800 ms |
| 4–5 | 四核能效簇策略 | 1.4 s / 0.15 s | 同上 | 同上 |
| 2–3 | 双核能效簇策略 | 1.2 s / 0.15 s | 同上 | 同上 |
| 1 | 单能效簇策略 | 1.0 s / 0.14 s | 同上 | 同上 |
| 0（Intel / 未知） | 后台 QoS 策略 / 通用后台策略 | 1.0 s / 0.12 s | 同上 | 同上 |

`HardwareProfile` 还携带 `chipName / family / tier / performanceCores / efficiencyCores / totalCores / memoryBytes / osVersion / strategy`，由 `DashboardModel` 在启动时读取并传给 `ModeController(strategy:)`。面板标题实时显示 `芯片 · P+E · 策略名`。

## 5. 模式控制器

所有可变状态都限制在私有串行队列 `app.ecocore.engine` 上；外部读取 `status` 通过 `NSLock` 保护的快照完成。

### 5.1 状态机与同步恢复

```text
            setMode(.efficiency)                 setMode(.extreme)
   .off ───────────────────────► applyEfficiency  ───────────────────────► applyExtreme
     ▲                                │                                       │
     │ setMode(.off) / shutdown()     │                                       │
     └────────────────────────────────┴───────────────────────────────────────┘
            （transition 入口先 restoreEverythingLocked()，再进入新模式）
```

- 默认 tick 间隔 `0.1 s`；扫描间隔由策略给出（1.5 s / 2.0 s）。
- **`setMode(.off)` 同步执行**（`queue.sync`）：返回时冻结/限速已解除、`setpriority(…, 0)` 已发出并回读核验；UI 立刻显示 `已恢复系统默认调度 · 0 残留进程` 或待恢复数量。
- **前台跟踪不死锁**：`FrontmostTracker` 在主线程维护 `NSWorkspace.frontmostApplication` 快照，引擎在锁内读取快照，不再从引擎队列 `DispatchQueue.main.sync`；因此同步关闭不会与进行中的 tick 互等。
- **原始后台进程不碰**：`clampAllManageableLocked` 先读 `priority`，若进程本来 `pri ≤ 4` 则记入 `originalBackgroundPids` 并跳过，恢复时不会把它错误提升到普通优先级。
- **恢复核验与重试**：`restoreEverythingLocked()` 先 `SIGCONT` 全部冻结组与限速 pid，再逐个 `setpriority(..., 0)`，把仍存活的被触碰 pid 放入 `pendingRestoreCheck`；`verifyRestoreLocked()` 回读 `pti_priority`，仍 ≤ 4 则重试并保留在集合中，直到清零或进程退出。关闭状态期间轻量定时器继续核验（`refreshNow()` 也可触发）。
- **`shutdown()`**：停定时器 → 全量恢复 → 最多 3 次 10 ms 重试核验 → 置 `.off`；由 `DashboardModel.shutdown()`、`applicationShouldTerminate`、`willTerminate`、`SIGTERM`/`SIGINT` 处理器与 `deinit` 调用。

### 5.2 进程筛选与保护规则（`ProcessScanner`）

只扫描 `uid == getuid()` 的进程，并排除：

- `pid <= 1`；
- `bundlePath` 非 `/Applications/` 且位于 `/System/`、`/Library/Apple/` 的 App（Finder、Dock、CoreServices 等）；
- 可执行文件位于 `/System/`、`/usr/`、`/sbin/`、`/bin/`、`/Library/Apple/`、`/Library/Developer/` 的进程；
- EcoCore 自身、`responsible == 自身` 的进程、`bundlePath == 自身 bundle` 的进程。

`/Applications/` 下的 Apple 应用（包括 cryptex 挂载的 Safari）与第三方 App 可管理。`.app` 内的 helper 若自身不在 `.app` 包内，会通过 `responsibility_get_pid_responsible_for_pid` 回溯宿主 bundle，归入同一个 `AppGroup`。应用分组 ID 优先使用 `bundleIdentifier`，没有时退化到 bundle 路径。

### 5.3 模式 1：仅能效核心

定时器周期不再固定 10 Hz：极致模式需要 100 ms 限速粒度，仍保持 `tickInterval`；能效核心模式按 `max(tickInterval, min(strategy.scanInterval, 1.0))` 运行（M1 Pro 上约 1 Hz，扫描仍每 2 s 一次），首次切换在 `transitionLocked` 内同步执行，不延迟生效。能效模式不做 `SIGSTOP`。

每个 tick：

1. 先做音频检测（输出与麦克风输入）：无音频时保护集为空；有精确归因时保护集由下述规则计算（含 `neverDemoteBundleIDs` 与输入法）；有音频但无法归因时全局暂缓降级（并释放已有降级），直接返回；
2. 降级保护规则 `protectedFromDemotionLocked`：
   - `neverDemoteBundleIDs` 整组不降级；
   - 输入法（`/Library/Input Methods/`、`~/Library/Input Methods/`）不降级，避免输入延迟；
   - 无 E 核（Intel / 虚拟机）：正在发声的 App 组 + 会议/通话类 App 保持正常优先级，避免 `PRIO_DARWIN_BG` 压低实时音频线程导致爆音；
   - 有 E 核（Apple Silicon）：后台媒体/音频 App 照常降级到能效核；只有**正在通话/使用麦克风的会议 App**（`callBundleIDs` 且音频/麦克风活跃，含后台）和**前台正在播放音视频的 App** 保持正常优先级，保证通话、共享屏幕与视频播放流畅；空闲的微信/QQ 等聊天窗口正常降级；
3. 对保护集中此前已被降级的 pid 立即 `setpriority(…, 0)` 恢复优先级；
4. 遍历其余可管理进程：对尚未降级且原本不是后台优先级的 pid 调用 `setpriority(PRIO_DARWIN_PROCESS, pid, PRIO_DARWIN_BG)`，成功则记入 `clampedPids`；
5. 发布 `managedProcessCount` 与音频状态。

### 5.4 模式 2：极致单核

每个 tick 按顺序执行：

1. **前台解析**：`FrontmostTracker` 快照 → 匹配 `cachedGroups`；若前台是 EcoCore 自身面板，沿用上一次的非 EcoCore 前台 App，避免点开面板的瞬间把原 App 冻结；
2. **音频精确归因**（macOS 14.4+ HAL process objects）：
   - `audioActive && !audioPids.isEmpty`：正在输出或采集音频的 App 组不被冻结；前台若属于该组则不受单核限速；降级保护按 5.3 的机型规则（Apple Silicon 只有活跃通话的会议 App 与前台音视频保持正常优先级）；其他后台 App 继续冻结，维持省电；
   - `audioActive && audioPids.isEmpty`（无法归因，旧系统或无 HAL 进程列表）：回退为全局暂缓降级、冻结与限速（并释放已有降级 / 冻结 / 限速），`isAudioGlobalPause = true`，状态行提示「检测到音频播放 · 已暂缓降级、冻结与限速」；
   - 没有音频时正常执行冻结与限速。
3. **能效带**：与模式 1 相同的全量降级（新出现的进程也在此补齐），使用同一份降级保护集（`neverDemoteBundleIDs`、输入法、Intel 音频/会议 App、Apple Silicon 活跃通话与前台音视频）；保护集中的进程此前已被降级时，本 tick 立即恢复优先级，哪怕音频/通话是在模式开启后才开始的；
4. **立即解冻前台组**；
5. **前台切换时清零**令牌桶状态与限速挂起集合；
6. **后台冻结**：对所有 `isApplication == true` 且非前台、非豁免、非音频产生者的组发送 `SIGSTOP`；已冻结的组按策略心跳脉冲运行（`pulseEvery = heartbeatPeriod / tick`，`pulseTicks = heartbeatPulse / tick`）；新出现的 pid 按当前脉冲状态追加 `SIGSTOP` 或 `SIGCONT`；
7. **释放**：已消失、变为豁免、变为前台或开始发声的组立即 `SIGCONT` 并移出冻结表；
8. **前台单核限速**：
   - 读取前台组内所有 pid 的 `ec_task_cpu_time`（`task_info` CPU 时间，经 Mach timebase 换算成纳秒），计算与上一 tick 的增量 `ΔCPU`；
   - `CoreThrottleModel.tick(cpuDeltaMs: ΔCPU, elapsedMs: Δwall)`：
     - `budget = elapsedMs × 1.0`（来自策略 `foregroundBudgetCores`，恒为 1.0）
     - `debt = clamp(debt + ΔCPU − budget, 0, 800 ms)`
     - 返回 `debt > 0.05 ms` 时对前台组内未挂起的 pid 发送 `SIGSTOP` 并记入 `throttleStoppedPids`；否则对全部 `throttleStoppedPids` 发送 `SIGCONT` 并清空；
   - 债务上限 800 ms 避免长时间饥饿；进程被挂起后 ΔCPU = 0，预算会逐步还清债务并恢复运行；正在输出/采集音频的前台直接清空债务并解除限速；空闲的会议窗口不再因此免限速。

冻结豁免：`freezeWhitelistBundleIDs`、`EcoConfig.terminalBundleIDs / terminalNameHints`、输入法路径、以及动态检测到的音频/麦克风活跃 App 组。`callBundleIDs` 不再静态豁免冻结：会议 App 空闲时照常冻结，通话（输出或麦克风活跃）时由音频归因动态保护。

### 5.5 清理与恢复优先级

- `pruneDeadLocked()` 每轮扫描后移除已退出 pid，避免无效信号；
- `restoreEverythingLocked()` 是唯一恢复入口：`releaseAllFrozenLocked()` → `releaseThrottleStopsLocked()` → 对 `clampedPids` 调 `setBackground(pid, false)` → 构造 `pendingRestoreCheck` → `verifyRestoreLocked()`；
- `deinit` 同样调用恢复（兜底）；
- `EcoLifecycle` 由 `DashboardModel` 注册关闭钩子，把 `controller.shutdown()` 与 `UserDefaults.ecocore.mode = off` 绑定；`AppDelegate` 在 `SIGTERM` / `SIGINT` 与 `applicationShouldTerminate` / `applicationWillTerminate` 时调用 `EcoLifecycle.shared.shutdown()`。

### 5.6 审计中发现并修复的关键缺陷

1. **Mach absolute time 单位错误（严重）**：`ec_task_cpu_time` 原先把 `pti_total_user/system`（Apple Silicon 上 24 MHz Mach absolute time）直接当纳秒，CPU 时间被低估 41.67 倍，导致真机极致单核的前台限速实际上永不触发。已用 `mach_timebase_info` 换算（`raw * numer / denom`），1 秒 spin 实测回报约 817 ms。
2. **macOS 27 功耗遥测冻结**：`AppleSmartBattery.PowerTelemetryData` 对未授权进程 5–6 秒不更新；新增 `ec_smc_read_float("PSTR")` 从 AppleSMC 读取实时整机瓦数（无 root），`BatteryReader` 优先使用，失败回退 IOKit 遥测。
3. **关闭/退出死锁风险**：旧实现可能在引擎队列同步等待主线程；改为 `FrontmostTracker` 主线程快照后引擎只读锁内缓存，`setMode(.off)` 与 `shutdown()` 可安全同步执行。
4. **恢复残留**：fork/exec 竞争或 `setpriority` 与进程状态变化竞争可能留下后台优先级；新增 `pendingRestoreCheck` + 回读核验重试 + 已后台进程不碰。
5. **音频保护过宽**：旧实现一旦检测到音频就全局暂停冻结与限速；改为精确归因到真正发声的 App 组，旧系统才回退全局暂缓。
6. **UI 状态竞态**：快速连点（能效→极致→关闭）时旧的异步状态回填可能覆盖新选择；`DashboardModel` 用单调 `switchGeneration` 丢弃过期回调。
7. **Intel Mac 开启后播放音乐出现杂音**：Intel 没有能效核，`PRIO_DARWIN_BG` 直接把实时音频线程压到最低优先级，音频回调错过截止时间产生爆音/杂音；同时原先的音频检测只看默认输出设备，切到非默认设备会漏判。现已让 Intel 上正在发声的 App 组（含 helper）与会议/通话类 App 不降级、不冻结、不限速；音频检测覆盖全部有输出/输入流的设备；无法归因音频时全局暂缓降级、冻结与限速。
8. **省电不明显（豁免过宽 + 巡检开销）**：1.2.1 的音频/会议“不降级”豁免是全局且静态的，Apple Silicon 上后台音乐、视频、以及全天开着的微信/QQ（静态 `callBundleIDs`）都留在 P 核；同时能效模式以 10 Hz 空转、每次 tick 查询 CoreAudio 设备耗时约 1.4 ms。1.2.2 将降级豁免收窄为 Apple Silicon 的“活跃通话”与“前台音视频”，会议 App 空闲时恢复冻结与降级，并在 Apple Silicon 让后台媒体回到能效核；输入法加入不降级保护；能效模式改为约 1 Hz 巡检；CoreAudio 设备列表缓存 + 变更监听，单次检测从 1.41 ms 降到 0.16 ms；整体轮询开销从约 1.9% 单核降到约 0.5%（能效）/ 0.7%（极致）。

## 6. 传感器与指标

| 数据 | 来源 | 说明 |
| --- | --- | --- |
| 电量、健康、循环、充放时间 | `AppleSmartBattery`（IOKit） | `CurrentCapacity` > 100 时按 ×100 归一；`65535` 视为无效；无效剩余时间由 `Wh / W` 估算 |
| 实时功耗 | AppleSMC `PSTR` → 回退 `PowerTelemetryData`（AC `SystemPowerIn` / 电池 `BatteryPower`）→ 回退 `V × I` | `PSTR` 为整机瓦数（`flt `），0.5 s 刷新；适配器输入含少量转换损耗，略保守 |
| 内存 | `host_statistics64(HOST_VM_INFO64)` + `sysctl kern.memorystatus_*` + `vm.swapusage` | used = app + wired + compressed；压力 0–1 由已用占比、内核压力等级、swap 占比合成 |
| 每核占用 | `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` | 两次采样差分；E 核索引来自 `CoreTopology` |
| CPU 压力 | 每次采样计算 `overall`、`loadNorm = min(1, load1 / ncpu)`，取 `max(overall, 0.65 × overall + 0.35 × loadNorm)`，裁剪到 0–1 | 见 `MetricsSampler.swift` |
| 音频活动 | CoreAudio 缓存全部输出/输入设备（属性监听自动失效），`DeviceIsRunningSomewhere` 检测输出与麦克风 IO（含非默认设备，失败回退默认设备）；macOS 14.4+ HAL `ProcessObjectList` 同时识别 `IsRunningOutput` 与 `IsRunningInput` | 无需权限 |

## 7. UI 规格（Liquid Glass）

遵循 Apple Human Interface Guidelines 2026 的 Liquid Glass 章节、App Icons 与 Motion 规范：

- **面板**：原生 `MenuBarExtra(.window)`，宽度 `400 pt`、高度 `473 pt`；背景 `EcoBackdrop` 在 macOS 26+ 为 `Color.clear`（由系统提供 Liquid Glass 面板材质），开启「降低透明度」时改为不透明 `windowBackgroundColor`，macOS 14–15 回退 `NSVisualEffectView(.popover)`。
- **玻璃只用于功能层**：模式选择胶囊、退出圆形按钮使用 `.glassEffect(.regular.interactive(), in:)` / `.regular.tint(tint).interactive()`；三者由 `GlassEffectContainer(spacing: 8)` 组织；没有自定义渐变底、没有卡片边框、没有玻璃堆叠。数据区是平面内容，用字重、行距与 0.5 pt 细分隔线建立层级。
- **模式色彩**：关闭灰蓝 `#7F92A6`、能效核心翡翠绿、极致单核琥珀橙，浅/深色分别取 `Color(light:dark:)` 语义值；文字与背景对比度满足正文 ≥ 4.5:1。
- **字体**：系统字体；数字使用 `.rounded` + `monospacedDigit()` + `contentTransition(.numericText())`，避免每秒刷新时宽度抖动。
- **动效**：
  - 模式胶囊的选择态与 tint 使用 `.smooth(duration: 0.35)` / `.snappy(duration: 0.3)` 弹簧过渡；
  - 头部图标 `contentTransition(.symbolEffect(.replace))`；
  - 电池环 `AngularGradient` 三段渐变 + 2.5 pt 圆角描边，电量变化用 `.smooth`；
  - 状态行 `.contentTransition(.opacity)`；
  - 所有动效在 `accessibilityReduceMotion` 开启时禁用。
- **核心柱状图**：按 `HardwareProfile` 动态分行（性能核 / 能效核），行高统一、按该行核心数均分宽度；能效核用主题色高亮，性能核在非关闭模式下略降不透明度。
- **可访问性**：模式按钮、退出按钮、状态行均带标签与帮助提示；应用图标与菜单栏图标不使用仅靠颜色传达的信息。
- **应用图标**（`Resources/AppIcon.icon`）：
  - `icon.json`：`fill.automatic-gradient = extended-srgb:0.07,0.63,0.46,1.0`，一个 `Foreground` 组，包含 `leaf.svg` 单层（白色叶片 + 圆形核心镂空 + 圆头叶柄，even-odd 规则）；
  - 不画自定义高光、投影、发光、倒角；由 Icon Composer 的 `ictool` 渲染系统 Liquid Glass 遮罩/高光到 1024 px PNG，再 `sips` + `iconutil` 生成 `.icns`；
  - 旧系统/CI 没有 `ictool` 时直接使用仓库中已提交的 `AppIcon-1024.png`（同样由 `ictool` 生成）。
- **菜单栏图标**：SF Symbol（`leaf` / `leaf.fill` / `bolt.fill`）+ 电量百分比，随模式切换符号；宽度自适应菜单栏。

## 8. 测试与审计

### 8.1 测试策略

- `swift test`：**77 个 XCTest**，全部通过：
  - `BatteryReaderTests`（7 个）：AC / 放电 / 充电解析、`65535` 哨兵、`CurrentCapacity` mAh 回退、无电池机型 `isAvailable`、真实 IOKit 合理性；
  - `CoreThrottleModelTests`（7 个）；`EcoConfigTests`（3 个）；
  - `SensorTests`（7 个）：P/E 索引、多性能簇拆分（含第三能效簇 / Intel 布局）、本机内存总量与 `physicalMemory` 一致、M1 Pro 硬件断言、每核采样、`MetricsSampler` 一致性、内存读取；
  - `ProcessScannerTests`（5 个）：嵌套 `.app` 提取、helper 归组、受保护进程过滤、系统 XPC helper 保护规则、真实扫描包含自身；`CProcTests`（1 个）：`ec_list_pids` 返回 PID 数量而非字节数，扫描覆盖全部进程；
  - `ModeControllerTests`（15 个，假运行时）：同步 off、已 BG 进程跳过、残留重试、快速切 off、极致冻结/限速/音频精确豁免/会议前台不限速/`neverDemote`、极致单核预算；空闲会议 App 照常降级冻结、活跃通话/麦克风保护、Apple Silicon 后台媒体降级而前台音视频保持正常优先级、Intel 音频产生者与会议 App 不降级、输入法不冻结也不降级、音频切换时释放已有降级、无归因音频全局暂缓并释放优先级、helper 归组的音频保护；
  - `HardwareProfileTests`（8 个）：芯片分级（M1 base/Pro/Max/Ultra、M2 Pro、M3 Max、M4 Pro、M5 base/Max、M7 Ultra、Intel、未知）、各 E 核档位策略、8 GB–128 GB 内存显示、Intel 超线程物理核/逻辑线程区分、单核预算恒为 1、本机 profile 与拓扑一致；
  - `CrashRestoreTests`（8 个）与 `InheritedBackgroundTests`（13 个）：强杀恢复记录（pid + 启动时间）、继承后台状态的子进程识别与恢复、第三方输入法冻结保护、自行进入后台的残留边界；
  - `LiveRestoreTests`：启动真实子进程并调用真实 `setpriority` / `kill` / `proc_pidinfo` 的集成测试：能效模式全部 `pri 31→4`、极致模式后台进程 `T` 且前台收到 `SIGSTOP`、关闭后全部恢复 `pri 31` 且 0 残留、`shutdown()` 后同样全恢复。为避免机器繁忙时 BG worker 被饿死导致测试不稳定，CPU 时间使用真实读数 + 确定性增量叠加，但所有真实系统调用保留。
- 真机恢复审计（详见 `AUDIT-REPORT.md`）：点击关闭、电源按钮退出、`SIGTERM`、极致冻结 53 个后台应用后关闭，用独立探针进程核对 `pti_priority` 与 `ps` 状态。

### 8.2 `eco-bench` 功耗基准

- 独立可执行文件 `eco-bench`，按 `default / efficiency / extreme` 交错测量 6 个后台 + 4 个前台 CPU 燃烧子进程的整机功率（`BatteryReader` → SMC `PSTR`，2 Hz）、worker 核数、E/P 簇占用与恢复洁净度；
- 只通过 `ModeController` 的注入接口作用于 bench 子进程，不触碰机器上其他应用；
- 轻载续航按 `59.33 Wh / (P₀ + Δ)` 做模型外推，结果与假设见 `AUDIT-REPORT.md`。

## 9. 构建与发布

- `scripts/build_app.sh [debug|release]`：`swift build --arch arm64 --arch x86_64` 生成通用二进制 → 从 `Resources/Info.plist` 读取版本 → 组装 `.app`（`Info.plist`、`AppIcon.icns`）→ `codesign --force --deep --sign -` → 校验签名 → 打包 `dist/EcoCore-<版本>/`（`EcoCore.app` + `安装说明.txt`）为 `dist/EcoCore-<版本>.zip`。当前版本 **1.2.2 (122)**，产物 `dist/EcoCore-1.2.2.zip`。
- `scripts/make-icon.sh`：检测 Xcode 27 的 `ictool` 重渲染 `AppIcon-1024.png`（失败或不存在时保留已提交 PNG）→ 生成 16–1024 全尺寸 iconset → `iconutil -c icns`。
- `.github/workflows/build.yml`：`macos-latest` runner 上 `swift test` → `./scripts/build_app.sh release` → `codesign --verify` / plist / 通用架构 / 压缩包布局校验（App + 安装说明）→ 上传 `dist/EcoCore-*.zip` artifact。
- `.gitignore` 排除 `.build/`、`EcoCore.app/`、`dist/`、`.swiftpm/` 等构建产物；提交源码、`AppIcon.icon`、图标 PNG/ICNS、真机截图与文档。
- 截图流程：真机启动 App → `screencapture` 截取面板区域（`400×473 pt` 按 2× 裁剪为 `800×946`）→ 存入 `docs/screenshot-*.png`。由于 `ImageRenderer` 无法渲染 macOS 26 的 Liquid Glass 控件，已移除离屏截图工具，所有 `docs/` 截图均为真机运行结果。

## 10. 已知边界与后续方向

- macOS 无公开的硬 CPU 亲和 API，极致单核是「后台冻结 + 前台 1 核 CPU 时间令牌桶」，不是把进程永久固定到某个物理核。
- `SIGKILL` 无法被捕获，恢复依赖下次启动时读取 `restore-record.json`、按 pid + 启动时间核验后先恢复再重新接管；正常退出、点击关闭与 `SIGTERM`/`SIGINT` 均同步恢复并写回 `off`。
- 音频精确归因依赖 macOS 14.4+ HAL process object list；更老系统回退全局暂缓降级、冻结与限速。Apple Silicon 上只有活跃通话（音频/麦克风）与前台音视频保持正常优先级，后台媒体照常进入能效核；Intel 上音频产生者与会议 App 不降级，避免实时音频爆音。
- 分发签名：当前使用本地 ad-hoc 签名，没有 Apple Developer ID，无法做 Apple 公证；从浏览器下载的 App 会带 quarantine 标记。发布包内 `安装说明.txt` 指引用户在首次打开前执行 `xattr -dr com.apple.quarantine /Applications/EcoCore.app` 移除隔离标记，从而避免“Apple 无法验证”弹窗；要彻底免除此步骤，需要 Developer ID Application 证书 + `notarytool` 公证。
- 续航数字为轻载场景模型外推（非实测），已明确标注；实际续航会随负载强度、屏幕亮度与电池状态变化。
- 后续可扩展：按 App 粒度的独立策略编辑器、面板内 60 秒功耗曲线、`SMAppService` 登录项、Developer ID 签名与公证流水线。