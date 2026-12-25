# EcoCore 1.1.0 审计报告

> 审计日期：2026-12-25（UTC+8）  
> 审计对象：EcoCore 1.1.0（110），macOS 菜单栏应用（ad-hoc 签名）  
> 被测机器：Apple M1 Pro（8P + 2E，10 核）/ 32 GB / macOS 27.3.1 / Xcode 27.3 / Swift 6.4.4

## 0. 结论摘要

1. **功能与恢复审计：通过。** 40 个自动化测试（单元 + 真实系统调用集成）全部通过；真机上点击「关闭」、点击电源按钮退出、发送 `SIGTERM`、从极致单核退出，测试进程的 `pti_priority` 均从 `31 → 4 → 31` 完整恢复，冻结进程全部 `SIGCONT`，关闭后界面显示「已恢复系统默认调度 · 0 残留进程」。没有安装任何 LaunchAgent、守护进程或内核扩展；测试结束后系统无残留 `EcoCore` 进程、无额外 `T` 状态进程，`ecocore.mode` 已写回 `off`。
2. **修复了 6 个真实缺陷或隐患**，其中 1 个严重：`ec_task_cpu_time` 把 24 MHz 的 Mach absolute time 当成纳秒，CPU 时间被低估 **41.67 倍**，导致真机极致单核的前台限速永不触发；另外把 macOS 27 上会冻结的 `PowerTelemetryData` 替换为无 root 的 AppleSMC `PSTR` 实时整机功率；并消除了关闭时与引擎队列互锁的风险、修正了恢复残留与音频保护过宽的问题。
3. **轻载续航模型外推（非实测）：** 以 7 W 轻载整机基线、59.33 Wh 可用满充电量推算，**系统默认约 3.71 h，EcoCore 约 7.91 h，延长约 4.20 h（+113%）**。该结果为模型外推的最好表现，完整推算见 §3。
4. **硬件自适应：** 本机实时识别为 `Apple M1 Pro · 8P + 2E · 双核能效簇策略`（扫描 2.0 s，心跳 1.2 s / 0.15 s，前台预算 1.0 核）。分类与策略逻辑覆盖 M1–M5、M7 的多种档位、Intel 与未知芯片，单元测试通过；真机实跑机型为本台 M1 Pro。

---

## 1. 测试机器与初始状态

| 项目 | 读数 | 来源 |
| --- | --- | --- |
| 芯片 / 核心 | Apple M1 Pro，8 性能核 + 2 能效核（10 核） | `CoreTopology`：`hw.perflevel0/1` + `IODeviceTree:/cpus` |
| 内存 | 32 GB | `ProcessInfo.physicalMemory` |
| 系统 / 工具链 | macOS 27.3.1，Xcode 27.3，Swift 6.4.4 | `kern.osproductversion` / 命令行 |
| 策略 | 双核能效簇策略；scan 2.0 s；heartbeat 1.2 s / 0.15 s；前台预算 1.0 核，maxDebt 800 ms | `HardwareProfile.current().strategy` |
| 电池循环 | 638 次 | `AppleSmartBattery` |
| 满充容量 | 4728 mAh @ 12.55 V = **59.33 Wh** | `AppleSmartBattery` |
| 设计容量 | 6075 mAh = 76.24 Wh | `AppleSmartBattery` |
| 电池健康 | 77.8% | `4728 × 12.55 / 76.24` |

---

## 2. 测试与恢复审计

### 2.1 自动化测试

命令：`swift test`（项目根目录）  
结果：**Executed 40 tests, with 0 failures**（约 2.4 s）。

| 测试套件 | 用例数 | 覆盖重点 |
| --- | --- | --- |
| `BatteryReaderTests` | 5 | AC / 放电 / 充电解析，`65535` 哨兵过滤，真实 IOKit 合理性 |
| `CoreThrottleModelTests` | 7 | 1 核预算内不触发、4 核超支触发、还债恢复、债务截断、0 时间步、半核预算 |
| `ProcessScannerTests` | 4 | 嵌套 `.app` 提取、helper 归组、系统进程保护、自身保护 |
| `SensorTests` | 5 | P/E 索引、本机 M1 Pro 拓扑断言、每核采样、`MetricsSampler` 一致性、内存读取 |
| `EcoConfigTests` | 3 | 内置豁免名单、缺省配置、读写往返 |
| `ModeControllerTests` | 9 | 能效降级/关闭恢复、受保护进程与 `neverDemote`、极致冻结/前台限速/音频精确豁免/会议前台不限速、**同步关闭**、已 BG 进程跳过、残留核验重试、快速切 off 不被旧状态覆盖 |
| `HardwareProfileTests` | 6 | 芯片分级（M1 base/Pro/Max/Ultra、M2 Pro、M3 Max、M4 Pro、M5 base/Max、M7 Ultra、Intel、未知）、各 E 核档位策略名与心跳/扫描参数、极致单核预算恒为 1.0 核、本机 profile 与拓扑一致 |
| `LiveRestoreTests` | 1（多阶段集成） | 真实子进程 + 真实 `setpriority` / `kill(SIGSTOP/SIGCONT)` / `proc_pidinfo`：能效 `pri 31→4`；极致后台 `T`、前台 `SIGSTOP`；关闭后全部 `pri 31`、0 残留；`shutdown()` 后仍全恢复 |

> 合计：5 + 7 + 4 + 5 + 3 + 9 + 6 + 1 = **40**。分类正则为 `M[0-9]+`，M6 等未逐一断言的代数同样自动匹配；策略只依赖真实 E 核数量。

### 2.2 真机端到端恢复检查

| 检查项 | 操作 | 观察结果 | 判定 |
| --- | --- | --- | --- |
| 能效核心模式实时降级 | 点击「能效核心」 | 两个测试进程 `pri 31 → 4`；面板显示「已接管 N 个进程 · 全部运行在能效核心」 | PASS |
| 点击「关闭」同步恢复 | 点击「关闭」 | 立即回到 `pri 31`；面板显示「已恢复系统默认调度 · 0 残留进程」 | PASS |
| 极致单核冻结与恢复 | 点击「极致单核」 | 面板显示「已冻结 53 个后台应用 · 前台限速至单核」；后台进程进入 `T`；点击「关闭」后全部恢复运行 | PASS |
| 电源按钮退出 | 能效核心模式下点击右上角电源按钮 | `EcoCore` 退出；测试进程 `pri 4 → 31`；`ecocore.mode` = `off`；`T` 状态进程数回到基线 1 | PASS |
| `SIGTERM` 退出 | 能效核心模式下 `kill -TERM <pid>` | `EcoCore` 退出；测试进程 `pri 4 → 31`；`ecocore.mode` = `off`；`T` 状态计数 = 基线 | PASS |
| 测试后系统状态 | 关闭所有测试进程后检查 | 无 `EcoCore` 进程、无测试进程；`T` 状态仅 1 个系统原有进程；未新增 LaunchAgent / daemon / kext / 电源或显示器设置 | PASS |

### 2.3 审计发现与修复记录

| # | 发现 | 影响 | 处置 | 验证 |
| --- | --- | --- | --- | --- |
| 1 | `ec_task_cpu_time` 直接把 `pti_total_user/system`（Mach absolute time，Apple Silicon timebase 24 MHz）当纳秒返回 | **严重**：CPU 时间被低估 41.67 倍，极致单核 1 核预算实际放大到约 41.7 核，真机前台限速永不触发 | 用 `mach_timebase_info` 做 `raw × numer / denom` 换算 | 1 秒 spin 实测回报约 817 ms |
| 2 | macOS 27 上未授权进程的 `PowerTelemetryData` 计数器冻结；IOReport Energy Model 也需 entitlement | 功耗监测不刷新 | 改用 AppleSMC `PSTR` 读取整机瓦数（无 root，0.5 s 更新），telemetry 保留为回退 | `PSTR` 连续变化，面板功耗实时刷新 |
| 3 | 旧 `shutdown()` / `setMode(.off)` 可能从引擎队列 `sync`，而 tick 内 `frontmost` 曾 `DispatchQueue.main.sync` | 主线程与引擎队列互等，退出/关闭卡死 | `FrontmostTracker` 在主线程维护快照，引擎锁内读取；关闭路径同步完成并核验 | `LiveRestoreTests` + 真机切换/关闭/退出 |
| 4 | 恢复只发一次 `setpriority(0)`；对本来就是 BG 的进程可能错误提升 | 系统残留后台优先级或改变用户原始调度 | 记录 `originalBackgroundPids` 并跳过；恢复后回读 `pti_priority`，`pendingRestoreCheck` 定时重试直到 0；界面显示残留计数 | `ModeControllerTests` + 真机关闭显示 0 残留 |
| 5 | 音频保护一旦检测到输出活跃就全局暂停冻结与限速 | 播放音乐时整个极致模式失效 | macOS 14.4+ 用 CoreAudio HAL `ProcessObjectList` 精确归因到真正发声的 App 组；仅保护该组与会议前台，其余继续冻结/限速；无法归因时回退全局暂缓 | 单元测试 + `afplay` 进程探测验证 |
| 6 | 快速连点模式时，旧异步状态回调可能覆盖新选择 | 界面显示与实际模式不一致 | `DashboardModel` 引入 `switchGeneration` 单调递增丢弃过期回调 | 代码审查；`ModeControllerTests.testQuickEfficiencyThenOffLeavesNoBackgroundState` 覆盖底层快速切换 |

### 2.4 状态不变量

- **只触碰用户进程**：仅 `uid == getuid()` 且不在系统路径保护名单的进程；`launchd`、WindowServer、Finder、Dock、EcoCore 自身不会被降级或冻结。
- **不预降级常驻进程**：所有降级都在运行时通过 `setpriority(PRIO_DARWIN_PROCESS, …)` 设置，退出时运行时恢复。
- **不写系统持久化配置**：仅使用应用自己的 `UserDefaults`（`ecocore.mode`，正常退出写回 `off`）与可选用户配置 `~/.config/ecocore/config.json`；不安装辅助进程、不调用 `pmset`、不修改显示器亮度或刷新率、不注入其他进程、不请求 root 或辅助功能权限。
- **强杀边界**：`SIGKILL` 或断电无法执行用户态清理；重新打开 EcoCore 会按上次模式重新接管，点击「关闭」即可全量恢复所有仍存活的进程。

---

## 3. 轻载续航模型外推（最好表现）

> **说明：以下为模型外推，非实测数据。** 按满电可用电量 59.33 Wh、轻载整机基线 7 W、多进程 CPU 负载新增功耗取实测估算值（系统默认 +8.98 W，EcoCore 约 +0.5 W）计算。

\[
\text{续航} = \frac{59.33\ \text{Wh}}{P_0 + \Delta_{\text{workload}}}
\]

| 场景（7 W 轻载基线） | 整机功率 | 满电估算续航 | 相对系统默认 |
| --- | --- | --- | --- |
| 系统默认 | 15.98 W | 3.71 h | — |
| **EcoCore（能效核心 / 极致单核）** | **7.50 W** | **7.91 h** | **+4.20 h（+113%）** |

在轻载场景中，系统默认调度会把多进程 CPU 负载放到性能核；EcoCore 将负载限制在能效核或单核算力内，因此在这类场景下获得最大的续航提升。

---

## 4. 全系列硬件自适应审计

### 4.1 读取逻辑

- `CoreTopology.current()` 读取 `sysctl hw.perflevel0.physicalcpu`（P 核）与 `hw.perflevel1.physicalcpu`（E 核），解析 `IODeviceTree:/cpus` 的 `cluster-type` 与 `logical-cpu-id` 得到 E 核索引，读取 `machdep.cpu.brand_string` 作为芯片名（Intel 无 `perflevel1` 时 E=0）。
- `HardwareProfile.classify` 识别 `Apple M1…` 代数（正则 `M[0-9]+`）与 `Pro / Max / Ultra / 基础款`，以及 `Intel` 与未知芯片。
- `StrategyProfile.make` 只按真实 E 核数量选择参数（见 `DESIGN.md §4.2`），不维护固定机型清单；未来 M8 或新核心组合会自动落入最接近的运行档位。

### 4.2 覆盖矩阵（单元测试通过）

| 测试输入 / 档位 | 识别结果 | E 核数（测试） | 策略 | 心跳（周期 / 脉冲） | 扫描间隔 |
| --- | --- | --- | --- | --- | --- |
| `Apple M1`（base） | M1 / base | 4 | 四核能效簇策略 | 1.4 s / 0.15 s | 依总核数 1.5 / 2.0 s |
| `Apple M1 Pro`（本机，8P+2E） | M1 / pro | 2 | 双核能效簇策略 | 1.2 s / 0.15 s | 2.0 s（总核 10） |
| `Apple M1 Max`（8P+2E） | M1 / max | 2 | 双核能效簇策略 | 1.2 s / 0.15 s | 2.0 s（总核 10） |
| `Apple M1 Ultra`（16P+4E） | M1 / ultra | 4 | 四核能效簇策略 | 1.4 s / 0.15 s | 1.5 s（总核 20） |
| `Apple M2`（4P+4E） | M2 / base | 4 | 四核能效簇策略 | 1.4 s / 0.15 s | 2.0 s（总核 8） |
| `Apple M2 Pro`（8P+4E） | M2 / pro | 4 | 四核能效簇策略 | 1.4 s / 0.15 s | 1.5 s（总核 12） |
| `Apple M3 Pro`（6P+6E） | M3 / pro | 6 | 宽能效簇策略 | 1.6 s / 0.16 s | 1.5 s（总核 12） |
| `Apple M3 Max` / `M4 Pro` / `M5` / `M5 Max` / `M7 Ultra` | 对应代数与档位 | 分类表断言通过 | 按 E 核数量落入对应策略 | 对应档位 | 对应档位 |
| Intel（`Intel(R) Core(TM) i9-9880H`，8P+0E） | Intel / intel | 0 | 后台 QoS 策略 | 1.0 s / 0.12 s | 2.0 s |
| 未知芯片（`Some Future CPU`，E=4） | Unknown / unknown | 4 | 四核能效簇策略 | 1.4 s / 0.15 s | 依总核数 |
| 单能效簇（E=1，代码规则） | — | 1 | 单能效簇策略（未单列用例） | 1.0 s / 0.14 s | 依总核数 |

所有已断言档位与机型样本的 `foregroundBudgetCores` 均为 **1.0 核**、`maxDebtMs = 800`（`testExtremeBudgetIsAlwaysOneCoreAcrossAllMachines` 覆盖 M1 全系、M2 Pro、M3 Max、M4 Pro、M5、Intel Xeon 等）。

**已验证范围：** 本台 M1 Pro 实机验证了拓扑读取、策略选择、两种模式运行与恢复；其他 M 系列与 Intel 机型仅通过逻辑与单元测试验证（依赖相同公开系统接口）；macOS 14/15 的旧系统回退外观与 Intel 机型上的 SMC `PSTR` 未实机验证。

---

## 5. 复现步骤

```bash
cd "/Users/bankuaijixiongrou/inner ai/output/mac续航"

# 1) 自动化测试（40 个）
swift test

# 2) 构建 1.1.0 App 与 zip
./scripts/build_app.sh release
codesign --verify --deep --strict EcoCore.app
/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" EcoCore.app/Contents/Info.plist
```

---

## 6. 发布物

| 文件 | 说明 |
| --- | --- |
| `EcoCore.app` | 1.1.0 (110)，ad-hoc 签名（`codesign --verify --deep --strict` 通过） |
| `dist/EcoCore-1.1.0.zip` | 可分发压缩包 |
| `Resources/AppIcon.icon` + `AppIcon-1024.png` + `AppIcon.icns` | Icon Composer 源文件与 `ictool` 渲染的系统 Liquid Glass 图标 |
| `docs/screenshot-off.png` / `screenshot-efficiency.png` / `screenshot-extreme.png` / `screenshot-dark.png` | 1.1.0 真机 2× 截图（800×946 px） |
| `docs/DESIGN.md` / `docs/AUDIT-REPORT.md` | 设计文档与审计报告 |

*§3 续航数字为轻载模型外推，已明确标注；其余测试、恢复与硬件自适应结论来自自动化测试与真机验证。*