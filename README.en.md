<p align="center">
  <a href="README.md">简体中文</a>　·　<a href="README.en.md">English</a>
</p>

<h1 align="center">EcoCore</h1>

<p align="center">
  <strong>Give background apps less CPU time while you read, write or browse on your Mac.</strong><br>
  A native macOS menu bar app that leaves screen brightness, refresh rate and system power settings alone.
</p>

<p align="center">
  <a href="https://github.com/mixsad/EcoCore/releases/download/v1.4.1/EcoCore-1.4.1.zip"><strong>Download EcoCore 1.4.1 ↓</strong></a>　·　
  <a href="https://github.com/mixsad/EcoCore/releases/tag/v1.4.1">Release notes and checksum</a>　·　
  <a href="https://37rxhdvp0lmnr3w6j0p.traesite.cn">Website</a>　·　
  <a href="CHANGELOG.md">Changelog</a>
</p>

<p align="center">
  <img src="docs/en/notebook-modes.gif" width="620" alt="The cat waves in Off, wears a swaying sprout in Efficiency and naps in Extreme">
  <br><sub>macOS 14+　·　Apple Silicon and Intel　·　English / 简体中文　·　Apache 2.0</sub>
</p>

**Could battery life double under light use?** An [earlier M1 Pro model](docs/AUDIT-REPORT.md) projected **3.71 to 7.91 hours, a 113% increase**, under favorable assumptions. This is a projection from the 1.1.0 audit. It has not been validated by a full battery rundown with 1.4.1. The new dashboard lets you compare average power draw on your own Mac.

## Choose a mode

| What you're doing | Mode | What changes |
| --- | --- | --- |
| Compiling, editing video, gaming or joining a latency-sensitive call | **Off** | Releases restrictions and checks recovery. Battery and power readings remain available. |
| Browsing or writing with several apps open | **Efficiency** | Lowers scheduling priority for eligible processes without pausing them. Try this first. |
| Reading or taking notes away from an outlet, with sync free to wait | **Extreme** | Adds periodic pauses for eligible background apps and a CPU time budget of about one core for the eligible foreground app. |

macOS decides which physical cores run each thread. Intel Macs have no dedicated efficiency cores, but priority changes and Extreme's CPU limits still apply.

> [!IMPORTANT]
> Extreme can delay messages, downloads, sync and local services. Switch to Off if apps feel sluggish or before starting demanding work. EcoCore protects identified audio and microphone activity. An idle chat window can still be paused.

## The 1.4.1 notebook

<p align="center">
  <img src="docs/en/notebook-efficiency.png" width="355" alt="Efficiency in light mode with battery, remaining time, average draw and per-core activity">
  <img src="docs/en/notebook-extreme.png" width="355" alt="Extreme in dark mode showing paused apps and the difference in power draw compared with Off">
  <br><sub>SwiftUI previews with sample data. <a href="docs/en/notebook-off.png">View Off</a></sub>
</p>

- **Close the panel right away.** Power sampling continues in the background. Reopen the panel to see the readings already collected.
- **Recognize the mode at a glance.** The cat waves, wears a sprout or curls up asleep. Animation stops when the panel closes or Reduce Motion is on.
- **Check what took effect.** The status line reports priority changes that failed, paused apps, audio protection and recovery. The dashboard also shows CPU pressure, per-core activity, memory and available battery health data.

### Compare power draw on your Mac

1. Select Off, close the panel and work normally for a while. EcoCore records a baseline in the background.
2. Keep the power source, brightness and workload similar. Choose Efficiency or Extreme and continue working. **The panel can stay closed.**
3. Reopen the panel and look at Mean draw. In the preview, “vs Off −2.2 W” means the readings averaged 2.2 watts lower. A positive value means higher draw. The display, GPU and other workloads affect the difference too.

<details>
<summary>Why do I see “Last reported” or no comparison?</summary>

- While open, the panel samples all its metrics every two seconds. When closed, it reads only battery and power. For about 20 seconds after launch or switching modes, it checks every two seconds, then every 30 seconds.
- The mean appears after three distinct valid values and uses up to ten recent samples. When the system provides a counter, repeated reports with the same counter and wattage count only once. Slow updates are labeled “Last reported.”
- The Off baseline lasts five minutes. Changing the power source, charging status or meter invalidates it. You can still see the current mean without a baseline.
- EcoCore distinguishes whole-system draw, adapter input and battery discharge. It suspends comparison when only charging power is available, audio protection pauses all intervention or the selected policy has no effect on any process.

</details>

### Where does the doubling estimate come from?

[Section 3 of the EcoCore 1.1.0 audit](docs/AUDIT-REPORT.md) models an M1 Pro with eight performance cores, two efficiency cores and **59.33 Wh** of usable energy. It assumes a **7 W** base load and varies the extra power attributed to a multi-process CPU workload.

| Scenario | Base + incremental power | Usable energy ÷ average draw |
| --- | ---: | ---: |
| Default scheduling | 7 + 8.98 = 15.98 W | 3.71 hours |
| Favorable EcoCore scenario | 7 + 0.50 = 7.50 W | 7.91 hours |

The model projects **about 4.20 extra hours, or 2.13 times the original runtime**. Savings may be much smaller when background apps are already idle or the display and GPU account for most of the load. Throttling can also make a fixed amount of work take longer.

## Install, upgrade and quit

1. Download [EcoCore-1.4.1.zip](https://github.com/mixsad/EcoCore/releases/download/v1.4.1/EcoCore-1.4.1.zip). If upgrading, select Off in the old version, check recovery and quit normally.
2. Unzip, drag `EcoCore.app` into Applications and open it. Click the leaf in the menu bar. The interface follows your preferred system language.
3. Select Off to keep monitoring or click Quit at the bottom of the panel to exit. Quit normally before moving the app to the Trash.

This build is ad hoc signed and has not been notarized by Apple. Verify the SHA-256 digest on the [release page](https://github.com/mixsad/EcoCore/releases/tag/v1.4.1) or build from source. EcoCore runs without root, Accessibility permissions or kernel extensions.

<details>
<summary>What if I had to force quit?</summary>

A normal shutdown resumes paused processes and checks their priorities. A forced quit can interrupt recovery. Reopen EcoCore so it can check process IDs and start times against the local recovery record. Then choose Off and check the remaining process count. If an app still hangs, save your work and restart the affected app.

The record lives at `~/Library/Application Support/EcoCore/restore-record.json`. Processes owned by other users and children whose origin can no longer be determined may fall outside recovery checks. See the [design notes](docs/DESIGN.md).

</details>

<details>
<summary>How do I keep a specific app running in the background?</summary>

Use real bundle identifiers in `~/.config/ecocore/config.json`. Keep both arrays and restart EcoCore.

```json
{
  "freezeWhitelistBundleIDs": ["com.example.sync"],
  "neverDemoteBundleIDs": ["com.example.sync"]
}
```

The first list exempts apps from background pauses. The second exempts them from priority changes. Neither removes Extreme's foreground CPU budget.

</details>

## Build from source

Use a Mac with Swift 5.9 or later, the macOS SDK and Python 3.

```bash
git clone --branch v1.4.1 https://github.com/mixsad/EcoCore.git
cd EcoCore
swift test
make app
```

The build produces `EcoCore.app` and `dist/EcoCore-1.4.1.zip`. Some integration tests require permission to change the scheduling priority of child processes. To regenerate the English previews, run `ECOCORE_LANG=en ECOCORE_PREVIEW_DIR="$PWD/docs/en" swift test --filter NotebookTests` from the project root.

[Scheduling](Sources/EcoCoreKit/Core/ModeController.swift) · [Power comparison](Sources/EcoCoreKit/Core/PowerComparison.swift) · [Animation](Sources/EcoCoreKit/UI/BatterySketch.swift) · [Design](docs/DESIGN.md) · [Report an issue](https://github.com/mixsad/EcoCore/issues)

<details>
<summary>References and acknowledgements</summary>

- Apple — [Tuning your code's performance for Apple silicon](https://developer.apple.com/documentation/apple-silicon/tuning-your-code-s-performance-for-apple-silicon), [Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/)
- Howard Oakley — [In the background: putting threads to work](https://eclecticlight.co/2026/02/17/in-the-background-putting-threads-to-work/)
- St. Clair Software — [App Tamer: Running apps on M1 efficiency cores](https://www.stclairsoft.com/blog/2022/01/21/app-tamer-experimentation-running-apps-on-m1-efficiency-cores/), [App Tamer 2.7b1](https://www.stclairsoft.com/blog/2022/02/17/app-tamer-2-7b1-advanced-support-for-apple-silicon-processors/)
- Michael Tsai — [Running Background Apps on Efficiency Cores](https://mjtsai.com/blog/2022/03/01/running-background-apps-on-efficiency-cores/)
- BerryStat author — [How my Mac menu bar app slows busy background apps without root](https://dev.to/morsechimwai/how-my-mac-menu-bar-app-slows-busy-background-apps-without-root-cga)

</details>

[Apache License 2.0](LICENSE) © 2026 EcoCore Contributors
