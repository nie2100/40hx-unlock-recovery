# CMP 40HX 一键解锁

> **2027-01-01 更新（重要）**：音频输出默认开启（`AUDIO.CFG=1`），不再在勾选菜单里勾选；`-Audio no` 可关闭。显示输出默认改为**随包零售 ASUS RTX 2070 EVO V2 Option ROM（222744，`files\RTX2070-222744.optrom`，328,192 字节，SHA256 `a8285770…`）+ 显示 RM 键**；安装器新增 `RTX2070DisplayKeys` 模式（写 16 个显示 RM 键、`EnableGpuFirmware=0`/`RmDisableGspLoad=1`、删除 `DevicesConnected`，旧 `RTX2070VBIOSOnly` 仅兼容旧备份）。Windows 官方驱动 1F07 + 621.47 实测 P8 空闲即 Gen3（P0 CUDA H2D 12.45 / D2H 13.11 GB/s）、J5 4K60 出图、NVIDIA HDA 有声；1F0B 魔改驱动路线也可用同一零售 profile（安装器 `-display-enable` 放行，Windows 尚未实测，保留 V19 回退）。旧版 V19（`standard`/`dpplus`）仍可用 `显示补丁迁移.ps1 -Profile standard|dpplus` 回退，旧 state 的 `displayProfile=standard` 仍按 V19 识别；新部署/新 state 写 `rtx2070`。**2027-01-02** 新增旧版 V20 J1 DP++ 显示 profile（`-Profile v20` / 切换DP接口菜单第 4 项：V19 + DCB[4] TMDS 双模 + Conn[0].dp=2，同样不自动 Gen3；默认仍为零售 222744）。PCIe 改用上游新机制：Gen3 由 EFI 每次启动解锁，Windows 侧**不再写 `RMPcieLinkSpeed=0x5`、不再创建 Gen3 登录任务、不再有 `-gen3-enable`（`-gen2-enable` 仅用于 Gen2 兼容特殊模式）**；自动升速依赖随包零售 RTX 2070 显示 profile（未启用显示输出时只能登录后手动请求 Gen3）。**Gen2 兼容特殊模式保留**（`GEN2.CFG` + Gen2 登录任务 `-gen2-only` + `Gen2Win Rebind` 重训任务，由 `-gen2-enable/-gen2-disable` 管理）。EFI 与安装器均为本仓库自建（EFI sha256 `89165a83…`，安装器 sha256 `05fbad71…`）。


**一个入口：算力、光追、开核、PCIe Gen3/Gen2、ReBAR、显示输出。**

## ⬇️ 下载

**[下载最新版 40hx-oneclick.zip](https://github.com/nie2100/40hx-unlock-recovery/releases/latest/download/40hx-oneclick.zip)**  
Windows · UEFI · 约 2.8 MB

国内镜像（已实测，sha256 与官方一致）：
- [ghproxy.net](https://ghproxy.net/https://github.com/nie2100/40hx-unlock-recovery/releases/latest/download/40hx-oneclick.zip)
- [gh-proxy.org](https://gh-proxy.org/https://github.com/nie2100/40hx-unlock-recovery/releases/latest/download/40hx-oneclick.zip)
- [gh-proxy.com](https://gh-proxy.com/https://github.com/nie2100/40hx-unlock-recovery/releases/latest/download/40hx-oneclick.zip)

> 下载后解压，先看 [使用说明.txt](oneclick/使用说明.txt)，再运行 `一键解锁40HX.bat`。

## 先设置 BIOS

| 设置 | 要求 |
|---|---|
| **Secure Boot** | **关闭** |
| **Above 4G Decoding**（个别主板显示为 `Above 4G memory/Crypto Currency mining`） | **开启** |
| **Re-Size BAR Support / Resize BAR** | 要用 ReBAR 时**开启** |
| **CSM** | **关闭** |
| **Fast Boot** | 建议**关闭** |
| **PCIe x16 速率** | **Auto** |

系统盘需 UEFI + GPT；BitLocker 关闭或暂停；入口会自动请求管理员权限。MBR 系统盘先用 `维护工具\MBR转GPT.cmd`。

## 4 步开始

1. 解压后双击 `一键解锁40HX.bat`。首次部署先选路线，再按终端提示勾选项目。
2. **完全关机再开机**（不是重启），然后按提示装好对应驱动。
3. 再次运行**同一个入口**，脚本自动收尾。
4. 再完全关机开机，双击 `解锁状态检查.bat` 看结果。

首次部署不要求先装 NVIDIA 驱动；驱动装好后再收尾。

## 选哪条路线

| 路线 | 适合谁 | 需要 |
|---|---|---|
| **原生（1F0B 魔改）** | 想保持 1F0B，不换型号 | 1F0B 魔改驱动 |
| **官方（DEVID 换 ID）** | 想用官方 NVIDIA 驱动 | 显示器先接核显/备用输出；官方驱动 621.01+ |

已有部署会沿用路线。换路线先运行 `维护工具\一键卸载.cmd`，完全关机后再选。  
官方路线首次部署时，如果 40HX 仍是 `1F0B`，脚本会自动卸载旧 NVIDIA 显示驱动（不重启）。
换新包想保留当前设置：解压新包后运行 `维护工具\升级解锁脚本.cmd`（运行后输入 `UPGRADE` 确认；同路线；不卸载 NVIDIA 驱动/EFI/服务；旧包已删时会自动识别当前系统已部署的设置）。开始前显示器接核显或备用输出（不要接 40HX），收尾后再接回；完成后完全关机再开机，再运行 `一键解锁40HX.bat` 收尾。换路线仍先 `一键卸载`。

## 它能做什么

| 功能 | 说明 |
|---|---|
| 算力 / 光追 / 开核 | 解锁计算能力和 RT；健康芯片 36 SM / 2304 CUDA，缺陷芯片保持 34 SM |
| PCIe | Gen3 新机制（自动升速依赖随包零售 RTX 2070 显示 profile；部分平台会掉卡/蓝屏）或 Gen2 兼容特殊模式（开机预埋 + Windows 重训，较慢） |
| ReBAR | 可选 8 GiB 显存窗口，按体检建议开启 |
| 显示输出 | 可选，默认关闭；支持 J1 DP（含 J1 DP++）、J5 DVI；默认随包零售 222744 Option ROM + 显示 RM 键，同时负责 Gen2/Gen3 自动升速；旧版 V19/V20 保留回退 |
| 音频输出 | 默认开启（HDMI/DP 音频；HDMI/DP 出声还需显示输出已启用） |
| 官方驱动 / DEVID | 可选把设备 ID 改为 1F07 / 1F06，使用官方 NVIDIA 驱动 |

## 注意

- **Gen3 有风险**：部分平台会 `0x40` 掉卡/蓝屏；遇到时改用 Gen2-only，别反复尝试 Gen3。部分客户反馈十一代inetel及以上的CPU需要BIOS中指定PCIe速率为3.0才可以正常解锁。
- Gen2 兼容模式会加载旧 WinRing0/inpout，可能被杀软/ACE 拦截；Gen3 模式不加载。
- 安全软件拦截时，把包目录、`payload\gen3`、`C:\ProgramData\CMP40HXGen3` 加进信任区。

## 遇到问题

- 先双击 `解锁状态检查.bat`。
- 收集日志：运行 `维护工具\收集EFI日志.cmd`。
- **Gen3 蓝屏/掉卡**：开机选标准 `Windows Boot Manager` 进入系统，运行 `维护工具\切换PCIe模式为GEN2.cmd`，然后完全关机再开机。
- 常见问题、退出码和完整排查：[排查指引.md](oneclick/排查指引.md)
- 详细设置和旧版迁移：[详细说明.md](oneclick/详细说明.md)
- 维护工具清单：[维护工具/使用说明.txt](oneclick/维护工具/使用说明.txt)

## 相关工具

显示输出解锁后如果闪屏，或者想调功耗、频率、风扇、查看显示接口，使用独立的 [40HX Control Panel](https://github.com/nie2100/40hx-control-panel)（不随一键包分发）。它不是解锁工具；切换 DEVID、重跑一键包或升级驱动前，先撤销面板补丁并重启。

## 更多

- [技术资料与完整说明（实测、原理、来源、FAQ）](TECHNICAL.md)
- [第三方来源与许可](THIRD_PARTY.md)
- [旧方案归档](archive/README.md)

> 解锁会修改引导链、ESP 和固件启动项，有变砖风险；详情见 [排查指引](oneclick/排查指引.md)。
