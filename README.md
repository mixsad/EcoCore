<p align="center">
  <a href="README.md">简体中文</a>　·　<a href="README.en.md">English</a>
</p>

<h1 align="center">EcoCore</h1>

<p align="center">
  <strong>用 Mac 读书、写作、查资料时，让后台应用少占一点 CPU。</strong><br>
  原生 macOS 菜单栏省电工具，保留屏幕亮度、刷新率和系统电源设置。
</p>

<p align="center">
  <a href="https://github.com/mixsad/EcoCore/releases/download/v1.4.1/EcoCore-1.4.1.zip"><strong>下载 EcoCore 1.4.1 ↓</strong></a>　·　
  <a href="https://github.com/mixsad/EcoCore/releases/tag/v1.4.1">发布说明与校验值</a>　·　
  <a href="https://37rxhdvp0lmnr3w6j0p.traesite.cn">项目主页</a>　·　
  <a href="CHANGELOG.md">更新记录</a>
</p>

<p align="center">
  <img src="docs/notebook-modes.gif" width="620" alt="关闭时小猫招手，能效核心模式下嫩芽摇摆，极致单核模式下小猫蜷起入睡">
  <br><sub>macOS 14+　·　Apple Silicon 与 Intel 通用版　·　简体中文 / English　·　Apache 2.0</sub>
</p>

**轻载续航有机会翻倍吗？** 在 M1 Pro 的一组轻载模型假设下，满电续航从 **3.71 小时推算至 7.91 小时，约增加 113%**。这是[早期审计报告](docs/AUDIT-REPORT.md)中的理想场景外推，未经 1.4.1 整机放电实测验证。新版可以直接对比你这台 Mac 切换模式前后的平均功耗。

## 先选一档试试

| 你在做什么 | 推荐模式 | EcoCore 会做什么 |
| --- | --- | --- |
| 编译、剪视频、玩游戏，或需要低延迟通话 | **关闭** | 解除 EcoCore 施加的限制，核验恢复状态。仍可查看电量与功耗。 |
| 浏览网页、写文档，后台开着许多应用 | **能效核心** | 降低可管理进程的调度优先级，不暂停应用。适合日常先试。 |
| 离电读长文、整理笔记，可以稍后再同步 | **极致单核** | 在降优先级的基础上间歇暂停部分后台应用，并给可管理的前台应用约一个核心的 CPU 时间预算。 |

具体在哪个核心上执行由 macOS 决定。Intel Mac 没有独立能效核，仍可使用优先级调整和极致模式的限速功能。

> [!IMPORTANT]
> 极致单核可能让消息、下载、同步和本地服务延迟。遇到卡顿或要开始重负载任务时，先切回「关闭」。应用会保护识别到的活动音频和麦克风进程，空闲的聊天窗口仍可能被暂停。

## 1.4.1 手绘版

<p align="center">
  <img src="docs/notebook-efficiency.png" width="355" alt="浅色能效面板，显示电量、预计可用时间、平均功耗和逐核占用">
  <img src="docs/notebook-extreme.png" width="355" alt="深色极致面板，显示后台暂停状态与相对关闭模式的功耗差值">
  <br><sub>SwiftUI 渲染的浅色与深色界面，使用演示数据。<a href="docs/notebook-off.png">查看关闭状态</a></sub>
</p>

- **切换完就能收起。** 功耗记录保留在后台，再次点开菜单栏就能看到已采集的数据。
- **小猫跟着模式变。** 招手、顶着嫩芽和蜷睡分别对应三档。收起面板或开启系统「减少动态效果」后，动画停止。
- **看见实际执行结果。** 状态行会报告进程降级失败、后台暂停、音频保护和恢复情况。面板还显示 CPU 压力、逐核占用、内存以及可用的电池健康信息。

### 在自己的 Mac 上看省电效果

1. 选择「关闭」，收起面板，按平常的方式工作一会儿。EcoCore 会在后台记录对照功耗。
2. 保持同样的供电方式、亮度和工作内容，切换到任一省电模式，继续工作。**不需要让弹窗一直开着。**
3. 再次打开面板查看「平均功耗」。图中的「较关闭 −2.2 W」表示这段时间平均少用了 2.2 W。正值则表示功耗上升。屏幕、GPU 和其他任务也会影响差值。

<details>
<summary>为什么有时只显示「上次读数」，或者没有差值？</summary>

- 面板可见时每 2 秒采集完整指标。收起后只读电量和功耗，启动或切换模式后的前约 20 秒每 2 秒采集一次，随后降至每 30 秒一次。
- 至少获得 3 个不同的有效功耗值才显示均值，最多取最近 10 次。系统计数器和瓦数都未变化时，同一条缓存记录只计一次。传感器更新慢时会标明「上次读数」。
- 对照值来自最近 5 分钟的「关闭」模式。切换供电方式、充电状态或功耗来源后需要重新建立对照。无有效对照时仍可查看当前均值。
- 面板会区分整机功耗、适配器输入和电池放电。仅有充电功率、全局音频保护生效或省电策略没有实际作用到进程时，暂停对比。

</details>

### “续航翻倍”是怎么算的？

[EcoCore 1.1.0 审计报告第 3 节](docs/AUDIT-REPORT.md)以一台 M1 Pro（8 个性能核、2 个能效核）的 **59.33 Wh** 可用电量为例，假定轻载基础功耗为 **7 W**。两种情形只改变多进程 CPU 负载带来的额外功耗。

| 模型情形 | 基础功耗 + 额外功耗 | 满电续航 ≈ 可用电量 ÷ 平均功耗 |
| --- | ---: | ---: |
| 系统默认调度 | 7 + 8.98 = 15.98 W | 3.71 小时 |
| EcoCore 理想情形 | 7 + 0.50 = 7.50 W | 7.91 小时 |

模型给出的差距是 **约 4.20 小时，约为原续航的 2.13 倍**。如果后台本来就很空闲，或者主要耗电来自屏幕和 GPU，可节省的比例会小得多。需要完成固定计算量的任务还可能因限速而耗时更长。

## 安装、升级与退出

1. 下载 [EcoCore-1.4.1.zip](https://github.com/mixsad/EcoCore/releases/download/v1.4.1/EcoCore-1.4.1.zip)。升级前先将旧版切到「关闭」，检查恢复状态后正常退出。
2. 解压，将 `EcoCore.app` 拖到「应用程序」并打开。它常驻菜单栏，点击叶子图标即可使用。界面语言跟随系统。
3. 用完可选择「关闭」保留监测，或点面板底部「退出」结束应用。卸载前先正常退出，再将应用移至废纸篓。

本版本采用本地签名，未经 Apple 公证。请核对[发布页](https://github.com/mixsad/EcoCore/releases/tag/v1.4.1)上的 SHA-256，或从源码构建。运行时无需 root、辅助功能权限或内核扩展。

<details>
<summary>应用被强制退出后，怎样恢复？</summary>

正常关闭或退出时，EcoCore 会恢复被暂停的进程并检查优先级。强制退出可能中断这个过程。重新打开 EcoCore，让它按本地恢复记录核对进程编号与启动时间，再选「关闭」并查看残留数。若仍有应用无响应，请保存工作后重新启动受影响的应用。

恢复记录位于 `~/Library/Application Support/EcoCore/restore-record.json`。其他用户的进程、无法追溯来源的子进程可能超出核验范围。详见[恢复机制与限制](docs/DESIGN.md)。

</details>

<details>
<summary>如何让指定应用继续在后台工作？</summary>

在 `~/.config/ecocore/config.json` 中填入实际的应用 Bundle ID，保留两个数组并重启 EcoCore。

```json
{
  "freezeWhitelistBundleIDs": ["com.example.sync"],
  "neverDemoteBundleIDs": ["com.example.sync"]
}
```

第一个列表豁免后台暂停，第二个列表豁免优先级下调。两个列表相互独立，都不取消极致模式的前台 CPU 时间预算。

</details>

## 从源码构建

在装有 Swift 5.9 或更高版本、macOS SDK 和 Python 3 的 Mac 上运行以下命令。

```bash
git clone --branch v1.4.1 https://github.com/mixsad/EcoCore.git
cd EcoCore
swift test
make app
```

产物为 `EcoCore.app` 和 `dist/EcoCore-1.4.1.zip`。部分集成测试需要系统允许更改测试子进程的优先级。可在项目根目录运行 `ECOCORE_LANG=zh ECOCORE_PREVIEW_DIR="$PWD/docs" swift test --filter NotebookTests` 重新生成面板预览。

[调度逻辑](Sources/EcoCoreKit/Core/ModeController.swift) · [功耗对比](Sources/EcoCoreKit/Core/PowerComparison.swift) · [手绘动画](Sources/EcoCoreKit/UI/BatterySketch.swift) · [技术设计](docs/DESIGN.md) · [提交反馈](https://github.com/mixsad/EcoCore/issues)

<details>
<summary>参考与致谢</summary>

- Apple — [Tuning your code's performance for Apple silicon](https://developer.apple.com/documentation/apple-silicon/tuning-your-code-s-performance-for-apple-silicon)、[Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/)
- Howard Oakley — [In the background: putting threads to work](https://eclecticlight.co/2026/02/17/in-the-background-putting-threads-to-work/)
- St. Clair Software — [App Tamer: Running apps on M1 efficiency cores](https://www.stclairsoft.com/blog/2022/01/21/app-tamer-experimentation-running-apps-on-m1-efficiency-cores/)、[App Tamer 2.7b1](https://www.stclairsoft.com/blog/2022/02/17/app-tamer-2-7b1-advanced-support-for-apple-silicon-processors/)
- Michael Tsai — [Running Background Apps on Efficiency Cores](https://mjtsai.com/blog/2022/03/01/running-background-apps-on-efficiency-cores/)
- BerryStat 作者 — [How my Mac menu bar app slows busy background apps without root](https://dev.to/morsechimwai/how-my-mac-menu-bar-app-slows-busy-background-apps-without-root-cga)

</details>

[Apache License 2.0](LICENSE) © 2026 EcoCore Contributors
