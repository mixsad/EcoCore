# 更新说明 · Changelog

## v1.2.0 — 2026-12-26

### 新增与改进

- **完整进程扫描**：修复 `ec_list_pids` 把 `proc_listallpids` 返回的 PID 数量误当字节数的问题，能效核心 / 极致单核现在覆盖全部可管理的用户进程。
- **强杀恢复**：App 被 `SIGKILL` / 强制退出后，重新打开会先恢复上次降级或冻结的进程，再按保存的模式接管；正常退出与点击关闭仍会写回 `off` 并清除恢复记录。
- **更广的硬件适配**：读取多性能簇拓扑，适配更多 Pro / Max；无内置电池的桌面 Mac 显示「本机状态」并读取整机功耗；补充 8 GB–128 GB 内存显示与 Intel 物理核 / 逻辑线程区分。
- **电池读取回退**：`CurrentCapacity` 以 mAh 上报时按容量比例换算电量。

### 修复

- 保护通过 responsibility API 归属到用户 App 的系统 XPC helper（如 `SafariPlatformSupport.Helper`），不再降级或写入恢复记录，避免退出后残留。
- 继承后台状态的子进程恢复：关闭后继续补扫新 fork / exec 的子进程，并正确恢复它们。
- 第三方输入法（`/Library/Input Methods/`、`~/Library/Input Methods/`）不再被极致单核模式冻结。
- 继承子进程落盘失败时，不再提前把它计入已接管。
- 测试扩充至 **70 个 XCTest**，覆盖强杀恢复、继承后台状态、多性能簇、电池回退与进程扫描保护规则。

### 兼容性与安装

- macOS 14 Sonoma 或更新；通用二进制（Apple Silicon + Intel）；Liquid Glass 外观需要 macOS 26+。
- 下载 `EcoCore-1.2.0.zip`，解压后按包内 `安装说明.txt` 操作；包含 `EcoCore.app` 与 `安装说明.txt`。
- SHA-256：`8e296b8eeb0578d7043dc50cdc2d0d21d8222dc837f730ad83d7f3f0def5c0a0`

## v1.1.0 — 2026-12-25

- 首个公开版本：原生 SwiftUI 菜单栏应用，Liquid Glass 面板，能效核心 / 极致单核两种模式。
- 按真实 P/E 核数自适应策略；提供功耗、CPU 压力、内存监测与电池预估。
- 轻载续航模型外推（非实测）：满电约 7.91 h，相对系统默认 +4.20 h（+113%）。
- 采用 Apache License 2.0。
