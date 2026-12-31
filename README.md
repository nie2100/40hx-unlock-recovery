# CMP 40HX 一键解锁

**一个入口：算力、光追、开核、PCIe Gen3/Gen2、ReBAR、显示输出。**

## ⬇️ 下载

**[下载最新版 40hx-oneclick.zip](https://github.com/nie2100/40hx-unlock-recovery/releases/latest/download/40hx-oneclick.zip)**  
Windows · UEFI · 约 2.6 MB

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

## 它能做什么

| 功能 | 说明 |
|---|---|
| 算力 / 光追 / 开核 | 解锁计算能力和 RT；健康芯片 36 SM / 2304 CUDA，缺陷芯片保持 34 SM |
| PCIe | Gen3（更快，部分平台会掉卡/蓝屏）或 Gen2-only（更稳） |
| ReBAR | 可选 8 GiB 显存窗口，按体检建议开启 |
| 显示输出 | 可选，默认关闭；支持 J1 DP、J5 DVI |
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
