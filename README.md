# 让你的 Mac 续航再翻一倍 — EcoCore

<p align="right">
  简体中文 | <a href="README.en.md">English</a>
</p>

> [!WARNING]
> 请仅于非重载状态下使用 EcoCore，否则会严重破坏使用体验，重载时能效核心无法满足算力需求时，可能会导致系统卡顿及部分应用程序运行异常。

> 为 Apple Silicon Mac 打造的菜单栏续航工具：把用户进程压进能效核，必要时冻结后台并把前台限速到等效单核。**不碰刷新率、不碰屏幕亮度、不碰电源设置。**

**官网与国内直链下载**：[EcoCore 官网](https://37rxhdvp0lmnr3w6j0p.traesite.cn)　·　**最新版下载**：[EcoCore 1.2.2](https://github.com/mixsad/EcoCore/releases/latest)　·　[更新说明](CHANGELOG.md)

<p>
  <a href="https://github.com/mixsad/EcoCore/releases/latest"><img src="https://img.shields.io/github/v/release/mixsad/EcoCore?label=release" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-blue" alt="License: Apache 2.0"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-lightgrey" alt="macOS 14+">
  <img src="https://img.shields.io/badge/arch-arm64%20%7C%20x86__64-lightgrey" alt="Universal binary">
</p>

**让你的 Mac 续航再翻一倍。** MacBook Pro 的续航在移动工作站里相对偏短，但很多人的日常——浏览网页、写文档、看视频、开会、挂着一堆后台 App——其实并不需要那么长的持续性能。EcoCore 就是为这个场景设计的：不牺牲高刷新率、屏幕亮度和系统原有体验，把可管理的计算压进能效核，极致优化功耗，极致延长实际使用时间。

**v1.2.2 更新亮点**：[全部更新说明](CHANGELOG.md)

- 重新平衡省电与流畅度：Apple Silicon 上后台媒体/音频恢复进入能效核；只有正在通话/使用麦克风的会议 App 与前台正在播放音视频的 App 保持正常优先级；空闲的微信/QQ 等聊天窗口不再整组逃脱降级与冻结。
- 输入法永不冻结也不降级，避免输入延迟；新增麦克风输入活动检测，静音通话同样受保护。
- 能效核心模式巡检从 10 Hz 降到约 1 Hz，CoreAudio 设备检测单次从 1.41 ms 降到 0.16 ms，引擎自身开销降至约 0.5% 单核（原约 1.9%）。
- v1.2.1 内容：修复 Intel Mac 播放音乐杂音；音频设备检测覆盖全部输出设备。
- v1.2.0 内容：完整进程扫描、强杀恢复、系统 XPC helper 与输入法保护、多性能簇与无电池桌面 Mac 适配。

EcoCore 是一个原生 SwiftUI 菜单栏应用（`LSUIElement`）。它只使用 macOS 公开的用户态调度接口（`setpriority(PRIO_DARWIN_PROCESS, …, PRIO_DARWIN_BG)`）与进程信号，不需要 root、不需要辅助功能权限、不需要内核扩展。

<p align="center">
  <img src="docs/screenshot-efficiency.png" width="258" alt="能效核心模式">
  &nbsp;
  <img src="docs/screenshot-extreme.png" width="258" alt="极致单核模式">
  &nbsp;
  <img src="docs/screenshot-dark.png" width="258" alt="深色外观">
</p>

<p align="center">能效核心 · 极致单核 · 深色外观（界面截图来自真机运行）</p>

---

## 两种模式

| 模式 | 调度策略 | 适合场景 | 高刷 / 亮度 |
| --- | --- | --- | --- |
| **关闭** | 系统默认调度，不接管任何进程 | 插电、视频渲染、编译 | 原样保留 |
| **能效核心** | 所有可管理的用户进程 `setpriority(…, PRIO_DARWIN_BG)`，线程只被调度到能效核，P 核留给系统 | 浏览网页、写文档、看视频、开很多后台 App | 原样保留 |
| **极致单核** | 能效核心 + 后台 `.app` 冻结（心跳脉冲，定时长随能效核数量自适应） + 前台 App 令牌桶限速到 **1 核 CPU 当量** | 文字办公、阅读、长时间离电会议记录 | 原样保留 |

`能效核心` 模式不冻结、不暂停任何进程：所有 App 照常响应，只是它们的代码都跑在能效核上。

`极致单核` 模式在后台 App 空闲时将其 `SIGSTOP`，按策略周期（M1 Pro 为每 1.2 秒 0.15 秒）发送 `SIGCONT` 心跳，保证 Dock 点击、Spotlight 切换仍能把它激活；前台 App 按 100 ms 切片核算 CPU 时间，超过 1.0 核预算且欠债 > 0.8 秒时短暂挂起，债务还清后恢复。

音频保护是**精确归因**的（macOS 14.4+ CoreAudio HAL，输出与麦克风输入都计入）：正在发声的 App 组（含 helper）不会被冻结，前台正在播放音视频时不受单核限速。降级策略按机型区分：Intel Mac 没有能效核，`PRIO_DARWIN_BG` 会把实时音频线程压到最低优先级并导致爆音，因此音频产生者与会议 App 保持正常优先级；Apple Silicon 上后台媒体 App 照常进入能效核，只有**正在通话/使用麦克风的会议 App**（含后台）和**前台正在播放音视频的 App** 保持正常优先级，避免通话、共享屏幕与视频播放卡顿，空闲的微信/QQ 等聊天窗口会被正常降级与冻结。无法归因时（旧系统或没有 HAL 进程列表）回退为全局暂缓降级、冻结与限速。

---

## 界面、Liquid Glass 与图标

- **原生 Liquid Glass**：面板是 macOS 26+ 的原生 `MenuBarExtra(.window)` 玻璃面板，内容层不再画自定义渐变或卡片底色；模式选择胶囊与退出圆形按钮使用系统 `glassEffect(_:in:)`，并由 `GlassEffectContainer` 统一管理。macOS 14–15 自动回退到 `NSVisualEffectView` + `ultraThinMaterial`。
- **浅色 / 深色 / 降低透明度**：全部走系统语义色与材质，打开「降低透明度」时自动切换为不透明控件背景。
- **通栏信息层级**：没有卡片边框和成段文字堆砌，只用细分隔线、字重与留白分区。宽度 400 pt，高度 473 pt，数据每秒刷新一次。
- **菜单栏图标**：SF Symbol 随模式切换（叶子 / 实心叶 / 闪电）+ 电量百分比，`contentTransition(.symbolEffect(.replace))` 平滑过渡。
- **应用图标**：`Resources/AppIcon.icon` 是 Icon Composer 文档（翡翠自动渐变底 + 白色叶片 + 圆形核心镂空）。遵循 Apple HIG 2026：不手画高光、投影、倒角；由 Xcode 27 的 `ictool` 渲染系统 Liquid Glass 遮罩与高光，再生成 `.icns`。`docs/screenshot-*.png` 为 2× 真机截图。
- **动效**：模式切换的胶囊 tint、电池环、数值滚动 (`contentTransition(.numericText())`)、状态行淡入淡出、柱状图弹簧过渡；全部尊重「减弱动态效果」。

### 面板里有什么

- **三态胶囊切换**：关闭 / 能效核心 / 极致单核，强调色随模式在灰蓝、薄荷绿、琥珀橙之间平滑过渡
- **电池环**：大号电量百分比、充电 / 外接 / 电池图标、电池健康度与循环次数
- **预计可用时间 / 充满时间**：电池供电时显示系统剩余分钟数，充电时显示预计充满时间（自动过滤 `65535` 哨兵值）
- **每核占用**：按实际拓扑分行显示 P 核与 E 核（不是写死 8+2），能效核用主题色高亮
- **三列实时指标**：CPU 压力（带 96 秒趋势线与负载均值）、内存（已用 GB / 内存压力状态）、实时功耗（W，适配器输入或电池放电）
- **状态行**：已接管进程数 / 已冻结后台应用数 / 恢复核验结果（`0 残留进程`）
- **退出按钮**：退出前同步恢复全部被降级、被冻结、被限速的进程

---

## 全系列硬件自适应

启动时由 `CoreTopology`（`hw.perflevel0/1` + `IODeviceTree:/cpus` 的 `cluster-type`）与 `sysctl machdep.cpu.brand_string` 实时读取机器信息，**不写死机型**；`HardwareProfile` 再按真实 P/E 核数推导策略，所以 M1–M7 以及后续芯片的基础款、Pro、Max、Ultra 都直接受益。当前机器（M1 Pro，8P + 2E，32 GB）识别为 **双核能效簇策略**。

| 能效核数 | 策略名 | 极致模式心跳 | 典型机型 |
| --- | --- | --- | --- |
| ≥ 6 | 宽能效簇策略 | 1.6 s / 0.16 s | M 系列 Max / Ultra（6–8 个 E 核） |
| 4–5 | 四核能效簇策略 | 1.4 s / 0.15 s | 多数 Pro 与部分 Max |
| 2–3 | 双核能效簇策略 | 1.2 s / 0.15 s | M1 Pro / M1 Max（8P+2E）等 |
| 1 | 单能效簇策略 | 1.0 s / 0.14 s | 仅 1 个 E 核的机型 |
| 0（Intel / 未知） | 后台 QoS 策略 | 1.0 s / 0.12 s | Intel Mac：无 P/E 迁移收益，仍可用后台 QoS、冻结与单核限速 |

- 总核数 ≥ 12 时进程扫描间隔 1.5 s，否则 2.0 s；前台单核限速预算恒为 1.0 核，最大债务 800 ms。
- 面板标题会直接显示识别结果与所选策略，例如 `Apple M1 Pro · 8P + 2E · 双核能效簇策略`。
- 单元测试覆盖 M1（base/Pro/Max/Ultra）、M2 Pro、M3 Max、M4 Pro、M5（base/Max）、M7 Ultra、Intel 与未知芯片的识别；分类使用正则 `M[0-9]+`，因此未在测试中逐个列出的代数与档位（如 M6）也会自动归类。
- **多性能簇与桌面机型**：读取 `hw.nperflevels` 拆分所有性能层级（第 0 层为性能核，其余层均计入能效核）；Intel 超线程按 `hw.physicalcpu` 区分物理核与逻辑线程。无内置电池的 Mac（Mac mini / Studio / Pro / iMac）自动隐藏菜单栏电量、切换为「本机状态」卡片，内存总量 / 占用与 AppleSMC `PSTR` 整机功耗照常实时读取。

---

## 干净恢复：不留隐藏状态

EcoCore 只通过三种系统调用影响其他进程：`setpriority(PRIO_DARWIN_PROCESS, …)`、`kill(SIGSTOP/SIGCONT)` 和读取 `task_info` CPU 时间；**不安装 LaunchAgent / 守护进程 / 内核扩展，不改电源计划、刷新率或亮度，不注入进程**。

- **记录原始状态**：扫描时如果某个进程本来就是后台优先级（`pri ≤ 4`，例如用户自己用 `taskpolicy -b` 启动的进程），EcoCore 不碰它，恢复时也不会把它错误提升到普通优先级。被降级的进程 fork 出的子进程会继承后台状态，EcoCore 按父子关系与启动时间识别它们，关闭时一并恢复；恢复前后都会补扫，并在关闭后约 1 秒内继续补扫（退出时为同步补扫），覆盖两次扫描之间新生的子进程，以及恰好在恢复瞬间 fork / exec 的进程。
- **同步关闭**：点击「关闭」时 `ModeController.setMode(.off)` 是同步的——返回前已向全部冻结/限速进程发 `SIGCONT` 并对全部被降级 pid 调 `setpriority(…, 0)`。
- **恢复核验与重试**：关闭后会逐个回读优先级；若某个进程仍在后台优先级，轻量定时器会有限次重试（最多 20 次）。全部恢复时状态行显示 `已恢复系统默认调度 · 0 残留进程`；达到上限仍未恢复的进程会继续计入残留数，不会报成 0。
- **多条退出路径**：面板右上角电源按钮、`⌘Q` / `NSApp.terminate`、`SIGTERM`、`SIGINT`、`deinit` 都会调用同一个恢复入口；正常退出会把 `ecocore.mode` 写回 `off`。
- **极端情况**：如果 App 被 `SIGKILL` / 强制退出，恢复钩子没有机会运行，被降级或冻结的进程会暂时停在原状态。为此 EcoCore 在降级或暂停任何进程**之前**，先把它的 pid 与启动时间写入 `~/Library/Application Support/EcoCore/restore-record.json`（写入失败就不碰该进程）；下次启动时先对仍存活且身份匹配的进程执行 `SIGCONT` 与 `setpriority(…, 0)`，再按上次保存的模式重新接管。干净恢复后该文件会被删除。

---

## 轻载续航模型外推

完整测试与推算说明见 **[`docs/AUDIT-REPORT.md`](docs/AUDIT-REPORT.md)**。

测试机：M1 Pro 10 核（8P+2E）/ 32 GB / macOS 27.3.1，电池健康 77.8%，可用满充能量 59.33 Wh。**以下为轻载场景模型外推（非实测）**：以 7 W 轻载整机基线、多进程 CPU 负载的保守功耗增量估算：

| 场景（7 W 轻载基线） | 整机功率 | 满电估算续航 | 相对系统默认 |
| --- | --- | --- | --- |
| 系统默认 | 15.98 W | 3.71 h | — |
| **EcoCore（能效核心 / 极致单核）** | **7.50 W** | **7.91 h** | **+4.20 h（+113%）** |

轻载时系统默认调度会把多进程 CPU 负载放到性能核；EcoCore 将负载限制在能效核或单核算力内，从而获得最大的续航提升。

---

## 安装与构建

**系统要求**：macOS 14 Sonoma 或更高；通用二进制（Apple Silicon 与 Intel 均可）。Liquid Glass 外观需要 macOS 26 或更高。

### 直接使用已构建的 App

Release 下载的 `EcoCore-<版本>.zip` 解压后是 `EcoCore-<版本>/` 文件夹，里面只有两样东西：

- `EcoCore.app` — 应用本体（ad-hoc 签名，通用二进制）
- `安装说明.txt` — 首次安装步骤与常见问题

按 `安装说明.txt` 操作即可。核心只有一步：**先把 App 拖进「应用程序」，再移除下载隔离标记，最后打开**，这样不会弹出“Apple 无法验证”：

```bash
# 1. 把 EcoCore.app 拖进 /Applications
# 2. 在「终端」执行：
xattr -dr com.apple.quarantine /Applications/EcoCore.app
open /Applications/EcoCore.app
```

> 为什么需要这一步：EcoCore 目前没有 Apple Developer ID 签名与公证，macOS 会给所有浏览器下载的未公证 App 加上隔离标记。`xattr` 只移除 `EcoCore.app` 本身的下载隔离属性，不修改任何系统设置。如果已经看到提示，也可以到「系统设置 → 隐私与安全性 → 仍要打开」放行；要彻底省去这一步，需要 Developer ID 签名并完成 Apple 公证。

首次启动后菜单栏会出现叶子图标和电量百分比；若菜单栏空间已满，macOS 会把它折叠进 `»` 溢出条，点开溢出条即可看到。

### 从源码构建

需要 Xcode 命令行工具（Swift 5.9+；重新渲染 `.icon` 需要 Xcode 27+ 的 Icon Composer）：

```bash
make app        # 编译 release（arm64 + x86_64 通用二进制）、组装 EcoCore.app、生成含 App + 安装说明的 dist/EcoCore-<版本>.zip
make open       # 构建并打开 App
make test       # 运行全部测试（77 个用例）
make icon       # 从 Resources/AppIcon.icon 重渲染图标并生成 AppIcon.icns（无 ictool 时回退到已提交 PNG）
make clean      # 清理 .build、EcoCore.app、dist
```

也可以只用 SwiftPM：

```bash
swift run EcoCore              # 直接运行（无 app bundle）
swift test
swift run eco-bench --help     # 功耗审计基准工具
```

---

## 使用

1. 启动后点击菜单栏的叶子 + 电量图标，打开 Liquid Glass 面板；
2. 点击 **能效核心** 或 **极致单核**，模式立即生效；
3. 点击 **关闭** 恢复所有进程的默认调度；直接退出 App（电源按钮 / `⌘Q` / `SIGTERM` / `SIGINT`）也会同步恢复；
4. 右上角 **电源按钮** 退出 EcoCore 并恢复全部进程。

模式会记在 `UserDefaults`（`app.ecocore.EcoCore` 的 `ecocore.mode`），用于崩溃后重新接管；正常退出会写回 `off`。

### 配置（可选）

创建 `~/.config/ecocore/config.json`：

```json
{
  "freezeWhitelistBundleIDs": ["com.example.keep-running"],
  "neverDemoteBundleIDs": ["com.example.low-latency-game"]
}
```

- `freezeWhitelistBundleIDs`：极致模式下永不冻结的 App（仍会被压到能效核）；
- `neverDemoteBundleIDs`：两种模式下都不降级到能效核的 App（如实时音频 / 竞技游戏）。

修改后重启 EcoCore 生效。终端类 App（Terminal、iTerm、Warp、kitty、Ghostty、WezTerm 等）和会议 / IM 类 App（Zoom、Teams、FaceTime、微信、QQ、飞书等）在内置名单中默认豁免冻结；安装在 `/Library/Input Methods/` 与 `~/Library/Input Methods/` 下的第三方输入法按路径豁免冻结。

---

## 工程结构

```text
EcoCore/
├── Package.swift                  # SwiftPM 清单（macOS 14+，EcoCore / eco-bench / EcoCoreKit）
├── Makefile                       # build / test / icon / app / open / dist / clean
├── Sources/
│   ├── CProc/                     # C shim：libproc、proc_pidpath、responsibility API、AppleSMC PSTR、Mach timebase 换算
│   ├── EcoCoreKit/
│   │   ├── Core/                  # 无 UI 依赖的核心引擎
│   │   │   ├── HardwareProfile.swift  # 机型/芯片分级 + 按真实 P/E 核数推导策略
│   │   │   ├── CoreTopology.swift     # sysctl + IODeviceTree 读取 P/E 核拓扑
│   │   │   ├── BatteryReader.swift    # AppleSmartBattery + SMC PSTR 实时整机功耗
│   │   │   ├── MemoryReader.swift     # host_statistics64 + 内存压力 / swap
│   │   │   ├── CPULoadReader.swift    # host_processor_info 每核占用
│   │   │   ├── MetricsSampler.swift   # 聚合 SystemMetrics
│   │   │   ├── ProcessScanner.swift   # 进程枚举、.app 分组、保护与去重规则
│   │   │   ├── AudioActivity.swift    # CoreAudio HAL 输出/麦克风活动 + 进程级归因（设备列表缓存）
│   │   │   ├── Mode.swift / EcoConfig.swift / ThrottleModel.swift
│   │   │   ├── ModeController.swift   # 状态机、tick、精确音频保护、恢复核验
│   │   │   ├── RestoreRecord.swift    # 强杀恢复记录（pid + 启动时间）
│   │   │   ├── EcoLifecycle.swift     # 信号 / 退出恢复钩子
│   │   │   └── Sysctl.swift
│   │   └── UI/                    # SwiftUI 菜单栏面板（Liquid Glass + 旧系统回退）
│   │       ├── GlassCompat.swift, Theme.swift, Components.swift
│   │       ├── DashboardView.swift, DashboardModel.swift
│   ├── EcoCoreApp/                # @main MenuBarExtra + AppDelegate（退出与信号处理）
│   └── EcoBench/                  # eco-bench：A/B 交错功耗基准工具
├── Tests/EcoCoreKitTests/         # 77 个测试（单元 + 真实系统调用集成测试）
├── Resources/                     # Info.plist、安装说明.txt、AppIcon.icon（Icon Composer）、AppIcon.icns、AppIcon-1024.png
├── docs/                          # 真机截图、DESIGN.md、AUDIT-REPORT.md
├── scripts/                       # build_app.sh、make-icon.sh
└── .github/workflows/build.yml    # CI：swift test → 构建 App → 校验签名与布局 → 上传 zip
```

### 测试

`swift test` 共 **77** 个用例，全部通过：

- **电池与功耗**：AC 供电、放电、充电、`65535` 哨兵回退、`CurrentCapacity` 以 mAh 上报时的回退、无电池机型识别（`isAvailable`）、真实 IOKit 读取合理性、SMC PSTR 回退逻辑；
- **拓扑与传感器**：P/E 索引完整性、多性能簇拆分（含第三能效簇与 Intel 无性能簇布局）、本机内存总量与 `physicalMemory` 一致性、M1 Pro 硬件断言、`host_processor_info` 每核采样、`MetricsSampler` 一致性；
- **进程扫描**：嵌套 `.app` 提取、helper 归组、受保护进程过滤、自身进程保护、已后台进程识别、归属到用户 App 的系统 XPC helper 保护；
- **C 中间层（`CProcTests`）**：`proc_listallpids` 返回值是 PID 数量而非字节数，扫描必须覆盖全部进程；
- **单核限速模型**：1 核预算内不触发、4 核超支触发、还债恢复、最大债务截断、0 时间步；
- **硬件自适应**：芯片分级（M1 base/Pro/Max/Ultra、M2 Pro、M3 Max、M4 Pro、M5 base/Max、M7 Ultra、Intel、未知）；已测 E 核档位（2 / 4 / 6 个 E 核）的策略名、心跳与扫描参数；8 GB–128 GB 各内存配置的显示格式；Intel 超线程物理核与逻辑线程区分；极致单核预算恒为 1 核；本机 profile 与拓扑一致；
- **模式控制器（注入假运行时）**：同步关闭与残留重试、已 BG 进程跳过、快速切 off 不被旧状态覆盖、极致冻结/限速/音频精确豁免、会议前台不限速、`neverDemote` 配置；空闲会议 App 照常降级冻结、活跃通话/麦克风的会议 App 保持正常优先级、前台音视频保持正常优先级、Intel 音频产生者与会议 App 不降级、输入法不冻结也不降级、音频切换时释放已降级进程、无归因音频全局暂缓并释放优先级、helper 归组的音频保护；
- **真实系统调用集成测试（`LiveRestoreTests`）**：启动真实子进程并用真实 `setpriority` / `SIGSTOP` / `SIGCONT` / `proc_pidinfo` 验证：能效模式 `pri 31→4`；极致模式后台进程 `T`、前台收到 `SIGSTOP`；关闭后立即全部恢复 `pri 31`、`SIGCONT`、0 残留；`shutdown()` 后同样全恢复；
- **强杀恢复（`CrashRestoreTests`）**：两个先后创建的控制器共用临时记录文件模拟强杀；先落盘后降级、集合不变不写盘、pid 复用、记录损坏、无法写盘；
- **后台状态继承（`InheritedBackgroundTests`）**：真实父子进程的继承与恢复、关闭瞬间持续 fork / exec、自行进入后台的子进程、归因边界。

模式控制器的单元测试使用 `EngineRuntime` 注入假世界，不触碰真实用户进程；集成测试只作用于自己启动的临时子进程。

---

## 设计取舍与已知限制

- **单核不是硬亲和**：macOS 无公开的硬 CPU 亲和 API，极致模式是「后台冻结 + 前台 1 核 CPU 时间令牌桶」，前台 App 会被切片挂起而非固定绑在某一个核；对交互响应的影响小于对吞吐的限制。
- **能效模式不暂停任何东西**：如果某个 App 同时多开大量线程，它们仍会在 E 核上排队执行，只是总吞吐被限制在 E 核级别。
- **后台冻结依赖心跳**：极致模式下后台 App 按策略周期短暂醒来；如果 App 依赖严格的墙钟定时器（如自建长连接心跳、本地端口服务），请把它加入 `freezeWhitelistBundleIDs`。终端、会议 App 与第三方输入法已内置豁免。
- **音频精确保护**：macOS 14.4+ 精确到正在输出或采集音频的 App 组（含 helper）；Apple Silicon 上后台媒体进能效核，只有活跃通话的会议 App 与前台音视频保持正常优先级，Intel 上音频产生者与会议 App 不降级。旧系统或 CoreAudio 无法列出进程时回退为全局暂缓降级、冻结与限速。音频检测覆盖全部有输出/输入流的设备（含非默认设备，设备列表缓存并由 CoreAudio 监听失效），而非只看默认输出设备。
- **系统保护进程不在范围内**：`launchd`、WindowServer、Finder、Dock 等由系统路径规则保护，永远不被降级或冻结；通过 responsibility API 归属到用户 App 的系统 XPC helper（如 `SafariPlatformSupport.Helper`）同样保护。
- **不是 Mac App Store 应用**：需要跨进程操作（`setpriority` / `kill`），不能启用 App Sandbox；ad-hoc 签名，适合自建与 GitHub 分发。若需 Developer ID 签名与公证，替换 `scripts/build_app.sh` 中的 `codesign` 参数即可。
- **状态恢复是尽力而为**：`SIGTERM`、`SIGINT`、正常退出、点击关闭都有同步恢复与回读核验；如果 App 被 `SIGKILL` 或强杀，之前被降级或冻结的进程会保持原状，直到重新打开 EcoCore 时自动恢复。
- **自行进入后台的进程无法从外部恢复**：在被降级的进程里用 `taskpolicy -b` 等方式启动的子进程，其后台标志属于进程自身，外部 `setpriority(…, 0)` 清除不了；关闭后它会一直计入残留数，直到该进程退出（每 5 秒检查一次）。
- **其他用户的进程无法恢复**：被降级的终端启动的 root 进程（新标签页的 `login`、`sudo` 命令）同样会继承后台状态，但 EcoCore 没有 root 权限，既不能恢复也不能核验它们，因此不计入残留数；它们会保持后台优先级直到退出。经由 `login` 启动的用户 shell 可以正常恢复。
- **父进程已退出的子进程可能无法归因**：如果子进程在被扫描到之前父进程就已退出（ppid 变为 1），EcoCore 无法判断其后台状态是否来自自己，会按「原本就在后台」处理，不恢复也不计入残留。归因依赖系统时钟比较启动时间，若模式运行期间系统时间被回拨，期间新生的子进程也可能被这样处理。
- **Intel Mac**：`CoreTopology` 会识别为对称核心（无 E 核）；「能效核心」模式仍会施加后台 QoS，但不会带来 P/E 核迁移收益。由于 `PRIO_DARWIN_BG` 在 Intel 上会压低实时音频线程，正在发声的 App 与会议 App 会保持正常优先级，不被降级。
- **功耗来源**：macOS 27 上未授权进程的 `PowerTelemetryData` 会冻结，EcoCore 改用无 root 的 AppleSMC `PSTR` 实时整机瓦数；不可用时回退到 IOKit 遥测。Intel 或未来 macOS 的 PSTR 可用性未实机验证。
- **续航口径**：README 与审计报告中的续航数字为轻载场景模型外推（非实测），已明确标注；实际续航会随负载强度、屏幕亮度与电池状态变化。

---

## 参考与致谢

- Apple — [Tuning your code's performance for Apple silicon](https://developer.apple.com/documentation/apple-silicon/tuning-your-code-s-performance-for-apple-silicon)、[Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/)
- Howard Oakley — [In the background: putting threads to work](https://eclecticlight.co/2026/02/17/in-the-background-putting-threads-to-work/)
- St. Clair Software — [App Tamer: Running apps on M1 efficiency cores](https://www.stclairsoft.com/blog/2022/01/21/app-tamer-experimentation-running-apps-on-m1-efficiency-cores/)、[App Tamer 2.7b1](https://www.stclairsoft.com/blog/2022/02/17/app-tamer-2-7b1-advanced-support-for-apple-silicon-processors/)
- Michael Tsai — [Running Background Apps on Efficiency Cores](https://mjtsai.com/blog/2022/03/01/running-background-apps-on-efficiency-cores/)
- BerryStat 作者 — [How my Mac menu bar app slows busy background apps without root](https://dev.to/morsechimwai/how-my-mac-menu-bar-app-slows-busy-background-apps-without-root-cga)
- 更多原理、架构细节与测试结论见 [`docs/DESIGN.md`](docs/DESIGN.md) 与 [`docs/AUDIT-REPORT.md`](docs/AUDIT-REPORT.md)

## License

[Apache License 2.0](LICENSE) © 2026 EcoCore Contributors