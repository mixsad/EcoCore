# Double Your Mac's Battery Life — EcoCore

<p align="right">
  <a href="README.md">简体中文</a> | English
</p>

> [!WARNING]
> Use EcoCore only under non-heavy workloads. Otherwise it will seriously degrade the experience: when efficiency cores cannot meet compute demand during heavy workloads, the system may stutter and some apps may run abnormally.

> A menu-bar battery saver built for Apple Silicon Macs: push user processes onto the efficiency cores, freeze background apps when needed, and throttle the frontmost app to the equivalent of a single core. **Display refresh rate, screen brightness and power settings are never touched.**

**Official website & direct download**: [EcoCore website](https://37rxhdvp0lmnr3w6j0p.traesite.cn)　·　**Latest release**: [EcoCore 1.2.2](https://github.com/mixsad/EcoCore/releases/latest)　·　[Changelog](CHANGELOG.md)

<p>
  <a href="https://github.com/mixsad/EcoCore/releases/latest"><img src="https://img.shields.io/github/v/release/mixsad/EcoCore?label=release" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-blue" alt="License: Apache 2.0"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-lightgrey" alt="macOS 14+">
  <img src="https://img.shields.io/badge/arch-arm64%20%7C%20x86__64-lightgrey" alt="Universal binary">
</p>

**Double your Mac's battery life.** A MacBook Pro's battery life is relatively short among mobile workstations, yet most daily work — browsing, writing, watching video, joining calls, keeping a pile of background apps open — does not need that much sustained performance. EcoCore is designed for exactly this: without sacrificing ProMotion, screen brightness or the native macOS experience, it pushes manageable compute onto the efficiency cores to optimize power draw and stretch real-world battery life as far as possible.

**What's new in v1.2.2** · [full changelog](CHANGELOG.md)

- Rebalanced power saving and smoothness: background media apps return to the efficiency cores on Apple Silicon; only call/meeting apps actively using audio or microphone IO and a frontmost app playing audio/video keep normal priority, while idle chat apps such as WeChat/QQ are managed normally again.
- Input methods are never frozen or demoted, preventing typing lag; microphone input is now detected so muted calls are protected too.
- Efficiency-mode polling drops from 10 Hz to about 1 Hz, a CoreAudio device query drops from 1.41 ms to 0.16 ms, and engine overhead falls to roughly 0.5% of one core (from about 1.9%).
- From v1.2.1: fixed distorted audio on Intel Macs and covered every output-capable device.
- From v1.2.0: full process scanning, automatic recovery after a force-kill, protection for system XPC helpers and input methods, and broader multi-level CPU and battery-less desktop support.

EcoCore is a native SwiftUI menu-bar app (`LSUIElement`). It uses only public, user-space macOS scheduling interfaces (`setpriority(PRIO_DARWIN_PROCESS, …, PRIO_DARWIN_BG)`) and process signals. No root, no accessibility permissions, no kernel extension.

<p align="center">
  <img src="docs/screenshot-efficiency.png" width="258" alt="Efficiency-cores mode">
  &nbsp;
  <img src="docs/screenshot-extreme.png" width="258" alt="Extreme single-core mode">
  &nbsp;
  <img src="docs/screenshot-dark.png" width="258" alt="Dark appearance">
</p>

<p align="center">Efficiency cores · Extreme single core · Dark appearance (screenshots from a real device)</p>

---

## Three states

| Mode | Scheduling policy | Best for | ProMotion / brightness |
| --- | --- | --- | --- |
| **Off** | System default scheduling; EcoCore manages nothing | Plugged in, video rendering, compiling | Untouched |
| **Efficiency cores** | Every manageable user process gets `setpriority(…, PRIO_DARWIN_BG)`; threads are only scheduled on efficiency cores, P cores stay with the system | Browsing, writing, video, many background apps | Untouched |
| **Extreme single core** | Efficiency cores + background `.app` freeze (heartbeat pulse, period adapts to the efficiency-core count) + token-bucket throttle on the frontmost app down to **1 CPU core equivalent** | Text work, reading, long battery-powered meetings | Untouched |

`Efficiency cores` never freezes or pauses anything: every app keeps responding, its code simply runs on the efficiency cores.

`Extreme single core` sends `SIGSTOP` to idle background apps and wakes them with a `SIGCONT` heartbeat on a strategy-dependent period (1.2 s period / 0.15 s pulse on M1 Pro), so clicking in the Dock or switching with Spotlight can still activate them. The frontmost app's CPU time is accounted in 100 ms slices; when it exceeds the 1.0-core budget and its debt passes 0.8 s, it is briefly suspended and resumed once the debt is repaid.

Audio protection uses **precise attribution** (macOS 14.4+ CoreAudio HAL, covering both output and microphone input): app groups actually producing audio (helpers included) are never frozen, and frontmost audio/video playback is exempt from the single-core throttle. Demotion depends on the machine: Intel Macs have no efficiency cores, and `PRIO_DARWIN_BG` there drops realtime audio threads to the lowest priority and causes crackle, so audio producers and meeting apps keep normal priority; on Apple Silicon background media apps return to the efficiency cores, while only call/meeting apps actively using audio or microphone IO (even in the background) and a frontmost app playing audio/video keep normal priority so calls, screen sharing and video playback stay smooth — idle chat apps such as WeChat/QQ are demoted and frozen normally. Only when attribution is unavailable (older systems or no HAL process list) does EcoCore fall back to pausing demotion, freeze and throttle globally while audio plays.

---

## Interface, Liquid Glass and icons

- **Native Liquid Glass**: on macOS 26+ the panel is a native `MenuBarExtra(.window)` glass panel. The content layer paints no custom gradients or card fills; the mode capsules and the circular quit button use the system `glassEffect(_:in:)` API, grouped by `GlassEffectContainer`. macOS 14–15 falls back to `NSVisualEffectView` + `ultraThinMaterial`.
- **Light / dark / Reduce Transparency**: everything uses system semantic colors and materials. With Reduce Transparency enabled, controls switch to opaque backgrounds automatically.
- **Full-width hierarchy**: no card borders or walls of text — only hairline dividers, weight and spacing. 400 pt wide, 473 pt tall, refreshed once per second.
- **Menu-bar icon**: an SF Symbol that follows the mode (leaf / filled leaf / bolt) plus battery percentage, with a smooth `contentTransition(.symbolEffect(.replace))`.
- **App icon**: `Resources/AppIcon.icon` is an Icon Composer document (emerald automatic gradient, white leaf, circular cut-out core). It follows Apple HIG 2026: no hand-drawn highlights, shadows or bevels; Xcode 27's `ictool` renders the system Liquid Glass mask and highlights, then generates the `.icns`. `docs/screenshot-*.png` are 2× screenshots from a real device.
- **Motion**: mode-capsule tint, battery ring, numeric roll (`contentTransition(.numericText())`), status-line cross-fade and spring bars — all respecting Reduce Motion.

### What is inside the panel

- **Three-state capsule switcher**: Off / Efficiency cores / Extreme single core, with the accent transitioning smoothly between slate blue, mint green and amber
- **Battery ring**: large percentage, charging / plugged-in / battery icon, battery health and cycle count
- **Time remaining / time to full**: system minutes remaining on battery, estimated time to full while charging (the `65535` sentinel is filtered out)
- **Per-core usage**: separate P-core and E-core rows from the real topology (never hard-coded 8+2), with efficiency cores highlighted in the mode color
- **Three live metrics**: CPU pressure (96-second trend line and load average), memory (used GB / pressure state), real-time power (W, adapter input or battery discharge)
- **Status line**: managed process count / frozen background app count / restore verification result (`0 residual processes`)
- **Quit button**: restores every demoted, frozen or throttled process before exiting

---

## Hardware adaptation across the lineup

At launch, `CoreTopology` (`hw.perflevel0/1` + `cluster-type` in `IODeviceTree:/cpus`) and `sysctl machdep.cpu.brand_string` read the live machine — **no hard-coded model list**. `HardwareProfile` then derives a strategy from the real P/E core counts, so M1–M7 and future base, Pro, Max and Ultra chips all benefit directly. The current test machine (M1 Pro, 8P + 2E, 32 GB) is identified as the **dual efficiency-cluster strategy**.

| Efficiency cores | Strategy | Extreme-mode heartbeat | Typical machines |
| --- | --- | --- | --- |
| ≥ 6 | Wide efficiency cluster | 1.6 s / 0.16 s | M-series Max / Ultra (6–8 E cores) |
| 4–5 | Quad efficiency cluster | 1.4 s / 0.15 s | Most Pro and some Max chips |
| 2–3 | Dual efficiency cluster | 1.2 s / 0.15 s | M1 Pro / M1 Max (8P+2E), etc. |
| 1 | Single efficiency cluster | 1.0 s / 0.14 s | Machines with a single E core |
| 0 (Intel / unknown) | Background QoS | 1.0 s / 0.12 s | Intel Macs: no P/E migration gain, but background QoS, freeze and single-core throttle still work |

- Process scan interval is 1.5 s on 12+ total cores, otherwise 2.0 s; the foreground single-core budget is always 1.0 core with 800 ms maximum debt.
- The panel header shows the detected chip and selected strategy, e.g. `Apple M1 Pro · 8P + 2E · 双核能效簇策略`.
- Unit tests cover M1 (base/Pro/Max/Ultra), M2 Pro, M3 Max, M4 Pro, M5 (base/Max), M7 Ultra, Intel and unknown chips. Classification uses the regex `M[0-9]+`, so generations and tiers not listed individually (such as M6) are classified automatically.
- **Multiple performance levels and desktop Macs**: `hw.nperflevels` is read so every performance level is split correctly (level 0 is performance; any further levels count as efficiency). On hyper-threaded Intel Macs, `hw.physicalcpu` separates physical cores from logical threads. Desktops without an internal battery (Mac mini / Studio / Pro / iMac) hide the menu-bar percentage, switch the hero to a "this Mac" card, and keep reading memory size, memory usage and AppleSMC `PSTR` system power in real time.

---

## Clean restore: no hidden state

EcoCore affects other processes through only three system calls: `setpriority(PRIO_DARWIN_PROCESS, …)`, `kill(SIGSTOP/SIGCONT)` and reading `task_info` CPU time. **No LaunchAgent, daemon or kernel extension is installed; power plans, refresh rate and brightness are never modified; nothing is injected.**

- **Original state is recorded**: if a process is already at background priority (`pri ≤ 4`, e.g. started by the user with `taskpolicy -b`), EcoCore leaves it alone and never mistakenly promotes it back to normal priority on restore. Children forked by a demoted process inherit its background state; EcoCore identifies them by parentage and start time and restores them too, rescanning before and after the restore, and for about a second after switching off (synchronously when quitting), to cover children born between two scans and processes that fork or exec at the very moment of the restore.
- **Synchronous off**: `ModeController.setMode(.off)` is synchronous — before it returns, it has sent `SIGCONT` to every frozen/throttled process and called `setpriority(…, 0)` on every demoted pid.
- **Restore verification and retry**: after switching off, the priority of every pid is read back. If a process is still at background priority, a lightweight timer retries a limited number of times (20 at most). When everything is restored the status line shows `已恢复系统默认调度 · 0 残留进程`; a process that could not be restored stays in the residual count and is never reported as 0.
- **Multiple exit paths**: the power button in the panel, `⌘Q` / `NSApp.terminate`, `SIGTERM`, `SIGINT` and `deinit` all call the same restore entry point; a normal exit writes `ecocore.mode` back to `off`.
- **Extreme case**: if the app is `SIGKILL`ed or force-quit, the restore hook cannot run, so demoted or frozen processes stay that way for the time being. EcoCore therefore writes the pid and start time of every process to `~/Library/Application Support/EcoCore/restore-record.json` **before** demoting or stopping it (if that write fails, the process is left alone). The next launch first sends `SIGCONT` and `setpriority(…, 0)` to recorded processes that are still alive and match that identity, then re-applies the last saved mode. The file is deleted after a clean restore.

---

## Light-load battery-life model extrapolation

Full tests and derivation are in **[`docs/AUDIT-REPORT.md`](docs/AUDIT-REPORT.md)**.

Test machine: M1 Pro 10-core (8P+2E) / 32 GB / macOS 27.3.1, battery health 77.8%, usable full-charge energy 59.33 Wh. **The numbers below are a light-load model extrapolation (not measured)** based on a 7 W light-load system baseline and conservative power increments for multi-process CPU load:

| Scenario (7 W light-load baseline) | System power | Estimated full-charge runtime | vs. system default |
| --- | --- | --- | --- |
| System default | 15.98 W | 3.71 h | — |
| **EcoCore (Efficiency cores / Extreme single core)** | **7.50 W** | **7.91 h** | **+4.20 h (+113%)** |

Under light load the default scheduler puts multi-process CPU work on performance cores; EcoCore confines it to the efficiency cores or a single core's worth of compute, which yields the largest battery-life gain in this scenario.

---

## Install and build

**Requirements**: macOS 14 Sonoma or later; universal binary (Apple Silicon and Intel). The Liquid Glass appearance requires macOS 26 or later.

### Use the prebuilt app

The Release zip `EcoCore-<version>.zip` extracts to an `EcoCore-<version>/` folder containing two items:

- `EcoCore.app` — the app itself (ad-hoc signed, universal binary)
- `安装说明.txt` — first-install steps and troubleshooting (Chinese)

Follow `安装说明.txt`. The key step: **drag the app into Applications, remove the download quarantine attribute, then open it** — so macOS does not show "Apple cannot verify":

```bash
# 1. Drag EcoCore.app into /Applications
# 2. In Terminal:
xattr -dr com.apple.quarantine /Applications/EcoCore.app
open /Applications/EcoCore.app
```

> Why this is needed: EcoCore is not signed with an Apple Developer ID or notarized. macOS adds a quarantine attribute to apps downloaded from browsers, so an un-notarized app triggers the "Apple cannot verify" prompt. `xattr` only removes the download quarantine attribute from `EcoCore.app` itself and changes no system settings. If you already saw the prompt, you can also allow it via System Settings → Privacy & Security → Open Anyway. Removing this step entirely requires Developer ID signing and Apple notarization.

After the first launch, a leaf icon and battery percentage appear in the menu bar. If the menu bar is full, macOS folds it into the `»` overflow area — click the overflow to find it.

### Build from source

Requires Xcode Command Line Tools (Swift 5.9+; re-rendering `.icon` requires Icon Composer from Xcode 27+):

```bash
make app        # release build (arm64 + x86_64 universal), assemble EcoCore.app, produce dist/EcoCore-<version>.zip with the app + install guide
make open       # build and open the app
make test       # run all tests (77 cases)
make icon       # re-render the icon from Resources/AppIcon.icon into AppIcon.icns (falls back to the committed PNG without ictool)
make clean      # clean .build, EcoCore.app and dist
```

Or with SwiftPM only:

```bash
swift run EcoCore              # run directly (without an app bundle)
swift test
swift run eco-bench --help     # power-audit benchmark tool
```

---

## Usage

1. Click the leaf + battery icon in the menu bar to open the Liquid Glass panel;
2. Click **Efficiency cores** or **Extreme single core** — the mode takes effect immediately;
3. Click **Off** to restore default scheduling for every process; quitting the app (power button / `⌘Q` / `SIGTERM` / `SIGINT`) also restores synchronously;
4. The **power button** in the top-right corner quits EcoCore and restores every process.

The mode is stored in `UserDefaults` (`ecocore.mode` in `app.ecocore.EcoCore`) so EcoCore can re-apply it after a crash; a normal exit writes it back to `off`.

### Configuration (optional)

Create `~/.config/ecocore/config.json`:

```json
{
  "freezeWhitelistBundleIDs": ["com.example.keep-running"],
  "neverDemoteBundleIDs": ["com.example.low-latency-game"]
}
```

- `freezeWhitelistBundleIDs`: apps that are never frozen in extreme mode (they are still pushed to efficiency cores);
- `neverDemoteBundleIDs`: apps that are never demoted to efficiency cores in either mode (for example real-time audio or competitive games).

Restart EcoCore after editing. Terminal apps (Terminal, iTerm, Warp, kitty, Ghostty, WezTerm, etc.) and meeting/IM apps (Zoom, Teams, FaceTime, WeChat, QQ, Feishu, etc.) are built-in exempt from freezing; third-party input methods installed in `/Library/Input Methods/` or `~/Library/Input Methods/` are exempt by path.

---

## Project layout

```text
EcoCore/
├── Package.swift                  # SwiftPM manifest (macOS 14+, EcoCore / eco-bench / EcoCoreKit)
├── Makefile                       # build / test / icon / app / open / dist / clean
├── Sources/
│   ├── CProc/                     # C shim: libproc, proc_pidpath, responsibility API, AppleSMC PSTR, Mach timebase conversion
│   ├── EcoCoreKit/
│   │   ├── Core/                  # UI-free core engine
│   │   │   ├── HardwareProfile.swift  # chip tiering + strategy derived from real P/E counts
│   │   │   ├── CoreTopology.swift     # P/E topology via sysctl + IODeviceTree
│   │   │   ├── BatteryReader.swift    # AppleSmartBattery + SMC PSTR real-time system power
│   │   │   ├── MemoryReader.swift     # host_statistics64 + memory pressure / swap
│   │   │   ├── CPULoadReader.swift    # per-core usage via host_processor_info
│   │   │   ├── MetricsSampler.swift   # aggregates SystemMetrics
│   │   │   ├── ProcessScanner.swift   # process enumeration, .app grouping, protection and dedup rules
│   │   │   ├── AudioActivity.swift    # CoreAudio HAL output/microphone activity + per-process attribution (cached device list)
│   │   │   ├── Mode.swift / EcoConfig.swift / ThrottleModel.swift
│   │   │   ├── ModeController.swift   # state machine, tick, precise audio protection, restore verification
│   │   │   ├── RestoreRecord.swift    # SIGKILL recovery record (pid + start time)
│   │   │   ├── EcoLifecycle.swift     # signal / quit restore hooks
│   │   │   └── Sysctl.swift
│   │   └── UI/                    # SwiftUI menu-bar panel (Liquid Glass + legacy fallbacks)
│   │       ├── GlassCompat.swift, Theme.swift, Components.swift
│   │       ├── DashboardView.swift, DashboardModel.swift
│   ├── EcoCoreApp/                # @main MenuBarExtra + AppDelegate (quit and signal handling)
│   └── EcoBench/                  # eco-bench: interleaved A/B power benchmark tool
├── Tests/EcoCoreKitTests/         # 77 tests (unit + real syscall integration)
├── Resources/                     # Info.plist, 安装说明.txt, AppIcon.icon (Icon Composer), AppIcon.icns, AppIcon-1024.png
├── docs/                          # real screenshots, DESIGN.md, AUDIT-REPORT.md
├── scripts/                       # build_app.sh, make-icon.sh
└── .github/workflows/build.yml    # CI: swift test → build app → verify signature & layout → upload zip
```

### Tests

`swift test` runs **77** cases, all passing:

- **Battery and power**: AC, discharging, charging, `65535` sentinel fallback, `CurrentCapacity` reported in mAh fallback, battery-less model detection (`isAvailable`), plausible live IOKit readings, SMC PSTR fallback logic;
- **Topology and sensors**: complete P/E index partition, multi-perf-level splitting (including a third efficiency level and Intel layouts without perf levels), installed RAM matches `physicalMemory`, M1 Pro hardware assertion, `host_processor_info` per-core sampling, `MetricsSampler` consistency;
- **Process scanning**: nested `.app` extraction, helper grouping, protected-process filtering, self protection, already-background detection, protection for system XPC helpers attributed to user apps;
- **C shim (`CProcTests`)**: `proc_listallpids` returns a PID count (not bytes), and a scan must cover every process;
- **Single-core throttle model**: no trigger within a 1-core budget, trigger at 4 cores of demand, recovery after repaying debt, maximum debt clamp, zero time step;
- **Hardware adaptation**: chip tiering (M1 base/Pro/Max/Ultra, M2 Pro, M3 Max, M4 Pro, M5 base/Max, M7 Ultra, Intel, unknown); strategy name, heartbeat and scan parameters for tested E-core tiers (2 / 4 / 6 E cores); memory display formatting for 8 GB–128 GB configurations; physical vs. logical cores on hyper-threaded Intel Macs; extreme budget always 1 core; local profile matches topology;
- **Mode controller (injected fake runtime)**: synchronous off and residual retry, already-background processes skipped, rapid off not overwritten by stale state, extreme freeze/throttle/audio precise exemption, meeting foreground not throttled, `neverDemote` config; idle meeting apps are managed normally while active-call apps keep normal priority, frontmost audio/video stays normal priority, input methods are never frozen or demoted, Intel audio producers and meeting apps stay normal priority, already-demoted apps are released when protection starts, unattributed audio pauses demotion and releases priorities, audio protection covers whole app groups including helpers;
- **Real syscall integration tests (`LiveRestoreTests`)**: spawn real child processes and verify with real `setpriority` / `SIGSTOP` / `SIGCONT` / `proc_pidinfo`: efficiency mode `pri 31→4`; extreme mode background process `T`, foreground receives `SIGSTOP`; after off everything is restored to `pri 31`, `SIGCONT`, 0 residual; `shutdown()` restores everything the same way;
- **Recovery after SIGKILL (`CrashRestoreTests`)**: two consecutive controllers sharing a temporary record file simulate the kill; record written before demotion, no rewrite while the set is unchanged, pid reuse, damaged record, unwritable record;
- **Inherited background state (`InheritedBackgroundTests`)**: inheritance and restore with real parent/child processes, continuous fork / exec while switching off, children that background themselves, attribution boundaries.

Mode-controller unit tests inject a fake world through `EngineRuntime` and never touch real user processes; integration tests only act on temporary child processes they spawn themselves.

---

## Design trade-offs and known limits

- **Single core is not hard affinity**: macOS exposes no public hard CPU-affinity API. Extreme mode is "freeze background + one-core CPU-time token bucket on the foreground": the frontmost app is suspended in slices rather than pinned to a specific core. The impact on interactivity is smaller than the impact on throughput.
- **Efficiency mode pauses nothing**: if an app spawns many threads at once, they still queue on the E cores, just limited to E-core throughput overall.
- **Background freeze relies on the heartbeat**: in extreme mode background apps wake briefly on the strategy period. If an app relies on strict wall-clock timers (custom keep-alive, local port services), add it to `freezeWhitelistBundleIDs`. Terminal apps, meeting apps and third-party input methods are exempt by default.
- **Precise audio protection**: macOS 14.4+ attributes output and microphone input to app groups (helpers included); on Apple Silicon background media goes to E cores, only active calls and frontmost audio/video keep normal priority, while Intel keeps audio producers and meeting apps at normal priority. Older systems or CoreAudio attribution failures fall back to pausing demotion, freeze and throttle globally. Audio detection covers every device with output/input streams (device list cached and invalidated via a CoreAudio listener), not only the default output.
- **System processes are out of scope**: `launchd`, WindowServer, Finder, Dock and similar are protected by system-path rules and never demoted or frozen; system XPC helpers attributed to a user app via the responsibility API (for example `SafariPlatformSupport.Helper`) are protected too.
- **Not a Mac App Store app**: cross-process operations (`setpriority` / `kill`) forbid App Sandbox; ad-hoc signed, suited to self-builds and GitHub distribution. For Developer ID signing and notarization, replace the `codesign` arguments in `scripts/build_app.sh`.
- **State restoration is best-effort**: `SIGTERM`, `SIGINT`, normal quit and clicking Off all restore synchronously with read-back verification; if the app is `SIGKILL`ed or force-quit, demoted or frozen processes stay that way until EcoCore is reopened, which restores them automatically.
- **Processes that put themselves in the background cannot be restored from outside**: a child started with, say, `taskpolicy -b` from a demoted process owns its background flag, and an external `setpriority(…, 0)` cannot clear it. After switching off it stays in the residual count until it exits (checked every 5 seconds).
- **Other users' processes cannot be restored**: root processes started from a demoted terminal (`login` in a new tab, `sudo` commands) inherit the background state too, but without root EcoCore can neither restore nor verify them, so they are not part of the residual count; they stay at background priority until they exit. User shells started through `login` are restored normally.
- **Children whose parent has exited may not be attributable**: if the parent exits (ppid becomes 1) before a scan has seen the child, EcoCore cannot tell whether the background state came from itself. It treats the child as originally background: not restored and not counted as residual. Attribution compares start times on the system clock, so children born while a mode is on may be treated the same way if the clock is set back.
- **Intel Macs**: `CoreTopology` identifies a symmetric CPU (no E cores); Efficiency cores still applies background QoS but brings no P/E migration gain. Because `PRIO_DARWIN_BG` lowers realtime audio threads on Intel, audio-producing apps and meeting apps keep normal priority and are not demoted; idle tasks on Apple Silicon do not get this exemption.
- **Power source**: on macOS 27, `PowerTelemetryData` freezes for unentitled processes, so EcoCore reads whole-system watts in real time from the root-free AppleSMC `PSTR` key and falls back to IOKit telemetry. Availability on Intel or future macOS versions has not been verified on device.
- **Battery-life numbers**: the battery-life figures in this README and the audit report are light-load model extrapolations (not measured), clearly labeled as such; real battery life varies with workload, screen brightness and battery state.

---

## References and acknowledgements

- Apple — [Tuning your code's performance for Apple silicon](https://developer.apple.com/documentation/apple-silicon/tuning-your-code-s-performance-for-apple-silicon), [Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/)
- Howard Oakley — [In the background: putting threads to work](https://eclecticlight.co/2026/02/17/in-the-background-putting-threads-to-work/)
- St. Clair Software — [App Tamer: Running apps on M1 efficiency cores](https://www.stclairsoft.com/blog/2022/01/21/app-tamer-experimentation-running-apps-on-m1-efficiency-cores/), [App Tamer 2.7b1](https://www.stclairsoft.com/blog/2022/02/17/app-tamer-2-7b1-advanced-support-for-apple-silicon-processors/)
- Michael Tsai — [Running Background Apps on Efficiency Cores](https://mjtsai.com/blog/2022/03/01/running-background-apps-on-efficiency-cores/)
- BerryStat author — [How my Mac menu bar app slows busy background apps without root](https://dev.to/morsechimwai/how-my-mac-menu-bar-app-slows-busy-background-apps-without-root-cga)
- More architecture details and test conclusions: [`docs/DESIGN.md`](docs/DESIGN.md) and [`docs/AUDIT-REPORT.md`](docs/AUDIT-REPORT.md)

## License

[Apache License 2.0](LICENSE) © 2026 EcoCore Contributors
