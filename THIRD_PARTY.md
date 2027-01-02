# 第三方来源与许可（THIRD_PARTY）

本包（`40hx-oneclick`）不是从零写的：**它建立在下面这些开源项目之上**。这里逐项写清来源、用到了什么、许可是什么。

## 0. 当前 PCIe 双模式方案：CMP40HX-Windows v3.2.1 内置 EFI

| 项 | 内容 |
|---|---|
| 发布包 | `CMP40HX-Windows-v3.2.1`（EFI/参考文件来源；安装器按上游 v3.2.1 之后的 main 源码重建，见“本地修复”） |
| 上游 | https://github.com/Cyridd/cmpunlocker （MIT；`FORK_CHANGES.md` 说明该 Windows/UEFI 树源自 PZH1gdmu/CMP40HX-Unlock，并加入 Rust FULL EFI、Gen3 fuse shadow、RT/TTU、+2 SM、DEVID 等改动） |
| 许可 | **MIT**（Cyridd/cmpunlocker 及上游 PZH1gdmu/CMP40HX-Unlock 的 MIT 声明；本包保留其 `README.md`（已加本包裁剪说明）、`FORK_CHANGES.md`、`SHA256SUMS.txt` 及 v3.2.1 发布附带文件） |
| 本包使用方式 | **运行** `40HXInstaller.exe`（上游 main 源码 + CLI-only 精简重建 + 本地 Gen2 兼容逻辑）安装/升级 EFI、PCIe/DEVID 策略与登录任务；卸载用 `40HXInstaller.exe -uninstall`；自检用本包 `解锁状态检查.bat`。`40HXInstaller.exe` 基于上游 main 源码（v3.2.1 之后）在本地重建（说明见下）；`files\40HXUNLK.EFI` 为在上游 **v3.2.1 EFI 源码**上增加 Gen2 兼容预埋后的本仓库构建件；`40HXCheck.exe` / `40HXUninstaller.exe` 已从本包移除。安装/修复时显式传 `-efi payload\gen3\files\40HXUNLK.EFI`。 |
| Gen2 兼容 EFI | `payload\gen3\files\40HXUNLK.EFI`（sha256 `89165a832916118e43758329003d4b18975b46ed537c983f7bb74a278e88779b`，585,728 B）：基于上游 main（`5318e787`）EFI 源码（含 HDA 音频 `AUDIO.CFG`），保留统一 Fuse 阶段（Gen3 + RT/TTU + +2 SM + DEVID）、ReBAR、`FUSE_SHADOWS`/`FUSE_DISPLAY`，并新增 `GEN2.CFG` 分支；Gen2 分支不写 Gen3 策略、保留原始 Gen3 disable fuse，写入旧生产 Gen2 预埋值（XVE_OVR=6、LINK_CONFIG_0=0x80085800、PRIV_MISC_1=0x20342d00、CYA_0=0x068731B3、双端 TLS=2）；另修复上游端口父桥发现（放宽 subordinate 总线范围、严格发现失败时回退到唯一父桥），并在 `port_tls=false` 或严格父桥发现报错时输出 `CMPUNLOCKER-FUSE: PORT_DIAG` 诊断行；父桥播种修复待 Gen3 反馈机器实机验证。 |
| 包内文件与冻结 sha256 | `40HXInstaller.exe` `05fbad710982b0d22c809aa2b02384b1d64cc1362ec6e8bd4f96a68adeb84bdb`；`files\40HXUNLK.EFI` `89165a832916118e43758329003d4b18975b46ed537c983f7bb74a278e88779b`；`files\RTX2070-222744.optrom` `a8285770f7596da6aa0aa517580e2ed4a563fa44024852f6d24dbe468741ca8a`（328,192 B，零售 ROM 见 0d 节）；显示参考脚本 `display\*` 与其余文件见 `payload\gen3\SHA256SUMS.txt` |
| 本地修复 | `40HXInstaller.exe` 不是上游原样发布文件：本仓库按上游 main 源码（提交 `5318e787156b2e2404bbddfcc698de1bba5e6f4e`；含 HDA 音频、新 PCIe 模式、RTX 2070 VBIOS profile）在本地重建，并改为 CLI-only（nogui）构建；本地保留 Gen2 兼容特殊模式（`GEN2.CFG` + `-gen2-enable/-gen2-disable`），并新增 `RTX2070DisplayKeys` 显示模式（写随包零售 Option ROM + 16 个显示 RM 键，旧 `RTX2070VBIOSOnly` 保持兼容）；上游 v3.2.1 原版安装器 sha256 `ce027cf04153b1026930a8f3a6b84af4845220919a1d4210e725c2cb2904bdf9`，本包重建 sha256 `05fbad710982b0d22c809aa2b02384b1d64cc1362ec6e8bd4f96a68adeb84bdb`。初版本地中文用户名解析补丁已被上游 `0c58050db` 吸收（[Cyridd/cmpunlocker#64](https://github.com/Cyridd/cmpunlocker/issues/64)）。源码/构建脚本见仓库 `installer/`（Go 1.26.5）；`files\40HXUNLK.EFI` 基于上游 main EFI 源码加入 Gen2 兼容预埋（含 HDA 音频），不是上游原样。 |
| 与旧 Gen2 的关系 | 2026-12-22 起主入口调用 v3 方案。Gen2-only 兼容模式会通过 `GEN2.CFG` 使用基于 v3.2.1 的 Gen2 预埋，并安装旧 Windows 重训任务（WinRing0/inpout）；Gen3 模式不加载这些驱动。旧 OnlyEFI 和旧 ReBAR 固件仍只保存在仓库归档，当前安装/回滚不替换成旧 OnlyEFI。 |
| PCIe 原理 | v3 Rust FULL EFI 在开机 Fuse 阶段处理 RT、SM、DEVID、ReBAR、可选显示输出与 HDA 音频。新版默认 Gen3 模式由 EFI 每次启动解锁 Gen3 能力，Windows 侧不写 `RMPcieLinkSpeed=0x5`、不建登录任务；自动升速依赖随包零售 RTX 2070 显示 profile 的 `LPWR_PCIE` 表 `byte8`（零售 222744 原生 `0xF8`；P8 Gen1/P5 Gen2/P3/P0 Gen3）。旧版 V19/V20 的 `0xFB→0xF8` 补丁在 Windows 621.47 下实测不足以触发自动升速（P8 空闲仍 Gen1、max Gen2），仅作回退。Gen2 兼容特殊模式保留 Gen3 disable fuse 原值，EFI 写 Gen2 策略/TLS，登录后 `Gen2Win Rebind` 任务用旧 WinRing0/inpout 重训工具恢复策略并重训（会加载第三方内核驱动）。 |
| ReBAR | v3.2.1 EFI 内置 ReBAR/8 GiB BAR1 策略，通过 `\EFI\40HX\REBAR.CFG` 开关；ps1 的 `-Choice 1/3` 用 `-rebar` 启用，`-Choice 2/4` 用 `-norebar`；旧链/手动合并部署和旧链回滚支持均已移除 |
| 官方驱动 + DEVID | v3.2.1 按有效 SM 数写 DEVID：36 SM→`1F07`（RTX 2070），34 SM→`1F06`（RTX 2060 SUPER）；#47 修复换 ID 后的 Gen3/端口发现问题。上游验证官方 621.01，本机历史版本验证 621.14 + 1F07；2026-12-26 用 v3.2.0 #51 + 官方 621.47 + 1F07 复验 Gen3/显示/算力通过（本轮沿用 1F07，未重走完整 1F0B→1F07 换 ID）；2026-12-27 客户实机在 v3.2.1 上单独请求 Gen3 会 0x40 掉驱动（已增加 Gen2-only 选项/降级脚本） |
| 显示输出（opt-in） | 上游 v3.2.1 的显示输出由 `DISPLAY.CFG` 与 `-display-enable`/`-display-enable-swap` 启用，会关闭 GSP；`display\*.py` 为上游参考脚本（MIT）的本地扩展（加入 V20 支持，生成器输出指向本仓库 installer/src），随包附带。本包默认使用随包零售 ASUS RTX 2070 EVO V2 Option ROM（222744，328,192 B，SHA256 `a8285770…`；见 0d 节）+ 16 个显示 RM 键（安装器 `RTX2070DisplayKeys` 模式），`scripts\显示补丁迁移.ps1 -Profile rtx2070` 不再生成 V19；旧版 V19/V20（`standard`/`dpplus`/`v20`）保留回退，回退时才通过 NvAPI/原版 VBIOS 交给 `scripts\生成显示VBIOS.ps1`（见 0b 节）生成 V19。Windows 官方驱动 1F07 + 621.47 实测零售 profile 自动 Gen3（P8 空闲即 Gen3；P0 CUDA H2D 12.45 / D2H 13.11 GB/s）、J5 4K60 出图（Windows tech=4 DVI）、NVIDIA HDA 有声；J1 DP（含热插拔）与 J5 DVI 输出已在 2026-12-26 用 v3.2.0 #51 复验（热插拔/J5 为现场确认）；客户实测 J5 物理 DVI 口实际输出 HDMI 2.0b 信号，直插 DVI 显示器无图属预期，J1 是原生 DP；上游 main 新增 J1 DP++（`-display-enable-dpplus`/`-display-enable-dpplus-gsp`）与可选 GSP，零售 Option ROM 原生含 J1 DP++ TMDS，本包一键流程默认写零售 profile（`-display-enable`/`-display-enable-swap`，GSP 关闭），旧版 V19/DP++/V20 仍可回退；`display\*.py` 参考脚本已同步到上游 main（含 `generate_v19.py`） |

> 因此“本包完全不调用厂商安装器”只适用于旧 Gen2 主线；本包入口会调用本包内由上游 main 源码重建的安装器。PCIe 解锁依赖 v3 EFI，无法继续用旧 OnlyEFI 实现。

## 0b. 显示 VBIOS 生成（PowerShell 移植，2026-12-25 新增）

| 项 | 内容 |
|---|---|
| 上游 | https://github.com/cat3399/cmp40hx-display-unlock/blob/main/poc/vbios/patch_vbios.py |
| 许可 | **MIT**；Copyright (c) 2026 cat3399 and contributors；许可全文在 `payload\vbios\LICENSE`（同时保留在 `LICENSE` 的上游 MIT 段） |
| 本包文件 | `scripts\生成显示VBIOS.ps1`（PowerShell 移植，Copyright (c) 2026 nie2100，MIT）；`维护工具\生成显示VBIOS.cmd` 是入口包装 |
| 用法 | 输入原版 ASUS CMP 40HX VBIOS：327168 字节镜像，或 1047040 字节整颗闪存备份（自动取 0x28600 起 327168 字节）；只在明确回退旧版 V19/V20（`-Profile standard`/`dpplus`/`v20`）时由收尾通过 NvAPI 自动读取，也可由用户提供；支持上游 #51 的两个 ASUS 原版变体，默认生成 V19（v3.2.1 显示只接受上游已知的 V19；也支持 `-PatchProfile v20` 生成旧版 V20 J1 DP++，V20 = V19 + DCB[4] TMDS 双模 + Conn[0].dp=2；v17/v16 仍可生成但仅作历史/其他用途）。默认显示 profile 使用随包零售 Option ROM（见 0d 节），不经过本生成器 |
| 边界 | 该生成器不内置 V19 成品，不刷写 SPI；生成结果留用户本机。输入和输出都做哈希/结构校验。随包零售 Option ROM 的来源与边界见 0d 节 |

## 0d. 随包零售 ASUS RTX 2070 EVO V2 Option ROM（222744）

| 项 | 内容 |
|---|---|
| 来源 | ASUS `DUAL-RTX2070-O8G-EVO-V2-D2IS` 零售 VBIOS，TechPowerUp VGA BIOS #222744（`10de:1f07`，VBIOS `90.06.5A.00.37`）；用户决定随包分发，避免客户另行下载 |
| 许可 | 不在 MIT 范围；版权归 ASUS 及相关权利人。本包仅将其作为软件 VBIOS 覆盖随包分发（安装器写类键 `vbios`，不写显卡 SPI）；使用者自行承担风险 |
| 包内文件 | `payload\gen3\files\RTX2070-222744.optrom`（328,192 字节，SHA256 `a8285770f7596da6aa0aa517580e2ed4a563fa44024852f6d24dbe468741ca8a`；从完整 `222744.rom` 的 `0x28600`/`0xA1600` 两份 Option ROM 提取并核验一致） |
| 用途 | 默认显示 profile：安装器 `RTX2070DisplayKeys` 模式写零售 Option ROM + 16 个显示 RM 键、关闭 GSP、写 `DISPLAY.CFG`；`显示补丁迁移.ps1` 默认 `-Profile rtx2070` 校验该哈希后交给安装器。旧 `RTX2070VBIOSOnly`、旧版 V19/DP++ 备份保持兼容 |

## 0c. Gen2 兼容重训（旧 Windows 侧重训与驱动）

| 项 | 内容 |
|---|---|
| 触发 | 仅 Gen2-only 模式：EFI 读取 `\EFI\40HX\GEN2.CFG` 并在开机阶段预埋 Gen2 策略；Windows 登录任务 `Gen2Win Rebind` 在驱动就绪后运行旧重训工具。Gen3 模式不安装/不运行。 |
| 本包自有部分 | `payload\gen2-legacy\windows\40hx-retrain-inpout.ps1`（旧 Windows 侧重训、PASS/FAIL 判定）、`Unpack-Drivers.ps1`、`RunRebind.cmd`、`scripts\Gen2兼容任务.ps1`；`Copyright (c) 2026 nie2100`。 |
| 第三方驱动 | `WinRing0x64.sys`、`inpoutx64.sys`、`inpoutx64.dll`（各自作者作品；按 base64 原样分发；BYOVD 类内核工具，可能被 ACE/杀软/易受攻击驱动策略拦截）。 |
| 授权 | 这些驱动不是本项目的作品；著作权与许可条款归各自作者/发布方，具体条件以其说明为准。 |

## 1. 上游项目（本包旧 Gen2 路线的基础）

| 项 | 内容 |
|---|---|
| 项目 | **CMP40HX-Unlock** |
| 地址 | https://github.com/PZH1gdmu/CMP40HX-Unlock（**仓库与账号 2026-10-10 已不可访问**，GitHub API 返回 404） |
| 许可 | **MIT**（其仓库 `LICENSE` 为 `MIT License` + `Copyright (c) 2026`；2026-10-02 核对。原声明与许可证文本已按 MIT 要求完整保留在仓库根目录 `LICENSE`） |
| 本包用到的部分 | 解锁原理与寄存器/Gen2 研究结论、驱动选型（旧 Gen2 路线；**仅原理与结论**，旧 Gen2 上游二进制已移除，见下）。其 Windows 侧 helper（`CMP40HXGen2.exe` / `AutoRetrain.cmd` / `Status.cmd` / `Uninstall_Auto.cmd`）曾随包分发（与 `CMP40HX-Unlock-OnlyEFI` v0.1.1 发布包同名文件逐字节相同，md5 对照见第 6 节），已全部移除、不再分发：前两个 2026-10-10 随"停 ACE 降级链"移除，后两个 2026-10-12 移除（旧功能入口已被新 Gen3 状态自检/卸载替代）。**新 Gen3 方案使用的 v3 上游二进制见第 0 节。** |

> 旧 Gen2 主线**不调用**上游安装器（`40HXInstaller.exe`）—— 它会覆盖 ESP 上 OnlyEFI 的解锁固件，导致 Gen2 永远落不了地。
> 旧 Gen2 安装器自己完成 ESP 固件写入、NVRAM 启动项、开机任务注册与驱动自愈。
> 2026-12-22 起，新的 Gen3 入口改为调用 `payload\gen3\40HXInstaller.exe`，原因和边界见第 0 节。

## 1b. 上游项目（ReBAR 版解锁固件的基线，2026-10-14 新增）

| 项 | 内容 |
|---|---|
| 项目 | **cmpunlocker**（CMP 40HX 解锁的独立可编译实现） |
| 地址 | https://github.com/Cyridd/cmpunlocker （**2026-10-14 用 GitHub API 核对：仓库公开、许可 MIT**） |
| 许可 | **MIT**（其仓库 `LICENSE` 为 `MIT License` + `Copyright (c) 2026 Cyridd`；文件 sha `5f79cc347f6fdcfa524481626346533534f659d9`。版权声明与许可全文已按 MIT 要求完整保留在仓库根目录/包根的 `LICENSE`） |
| 本包用到的部分 | ① 旧 `payload\EFI\40HXUNLK-REBAR.EFI`（带 ReBAR 的旧 Gen2 固件）**以它的 `unlock40x_v70.c` 为基线自行编译**：在该源码上追加"生产版 Gen2 预埋"（XVE_OVR / LINK_CONFIG_0 / PRIV_MISC_1 / CYA_0 + 双端 TLS）与 ReBAR 的 XVE + BAR1 配置，并做了 40HX-only 的 blob 精简；② Windows 侧 4 处做法借鉴：GSP 显示类子键的硬件绑定判定、Secure Boot 静默拦截点名、ReBAR/BAR1 只读读出、UAC 提权路径不再内嵌路径 —— 这四处**按本项目代码自行实现**，不是原样拷贝 |
| 为什么需要它 | 上游 CMP40HX-Unlock 的解锁固件是二进制路线（无源码可改）；cmpunlocker 提供**可编译的 C 源码**（与我们旧生产线 EFI 同源：11 个 blob 逐字节命中）。**2026-12-22 起当前 Gen3/ReBAR 已改用 v3.0.0 包，见第 0 节；旧 `40HXUNLK-REBAR.EFI` 仅历史保留。** |

> 旧交付件 `payload\EFI\40HXUNLK-REBAR.EFI` 的冻结 sha256 = `DB28D8035B21DD6560201BDC2DF42FA44FADA2D8E590296C8A60D6639821F44F`（旧 Gen2 安装器/试跑脚本按它做哈希门禁；新 Gen3 入口不再使用）。

## 2. 解锁固件（EFI）

| 项 | 内容 |
|---|---|
| 项目 | **CMP40HX-Unlock-OnlyEFI** |
| 地址 | https://github.com/BardKing-CN/CMP40HX-Unlock-OnlyEFI |
| 版本 | v0.1.1 |
| 许可 | **MIT**（其仓库 `LICENSE` 为 `MIT License` + `Copyright (c) 2026`；2026-10-02 核对，2026-10-10 再次核对一致） |
| 本包用到的部分 | 旧 `payload\EFI\40HXUNLK.EFI`（算力解锁 + 4 个 Gen2 策略寄存器 RMW + 根端口 TLS；**故意不在 EFI 里重训链路**）。**2026-12-22 起为主入口改用 v3 EFI，见第 0 节；该文件仅保存在仓库 archive 作历史记录，当前包不再分发。** |
| ReBAR 版变体（旧 Gen2 自编） | 旧 `payload\EFI\40HXUNLK-REBAR.EFI` = 上游 **Cyridd/cmpunlocker** 源码 + 我们对它的修改（按 MIT 再分发）—— 旧 Gen2 预埋 + 8 GiB ReBAR；旧入口用它部署。**当前 Gen3/ReBAR 由 v3 EFI 承担，不再用这个旧文件。** |

## 3. 第三方内核驱动（BYOVD 类工具；旧 Gen2 历史）

> **当前仅 Gen2-only 兼容模式会部署这些驱动；Gen3 模式不加载。** 旧 Gen2 的 Windows 重训已按 `payload\gen2-legacy` 回流，旧 OnlyEFI 仍只保存在仓库归档。

| 文件 | 用途 | 说明 |
|---|---|---|
| `ThrottleStop.sys` | （历史）老路径写 PCIe 配置空间 + 重训 | **2026-10-12 起退役，不再随包分发/部署**（它一加载就触发 ACE 兼容性弹窗）；老版本装过的机器由开机脚本保持停用，卸载时清除 |
| `WinRing0x64.sys` | 读/写 PCI 配置空间（v1.2.0.5） | Gen2 兼容模式的 `Gen2Win Rebind` 任务在用；**Gen3 入口不部署/不加载** |
| `inpoutx64.sys` + `inpoutx64.dll` | 读写 GPU BAR0（MMIO） | Gen2 兼容模式在用（Red Fox UK 签名）；**Gen3 入口不部署/不加载** |

这些驱动都是“能读写物理内存/配置空间”的内核工具（技术上属 BYOVD 工具），Gen2 兼容模式依赖它们；杀软报警、被“易受攻击驱动”策略拦截都属预期现象。它们均自带数字签名，随包以 **base64 文本**（`*.b64`）分发。**Gen3 入口不加载它们；Gen2 兼容模式的登录任务需要它们。**

> **授权**：这三个驱动**都不是本项目的作品** —— 著作权与许可条款归**各自的作者 / 发布方**所有（本包未修改它们，按原样以 base64 文本分发）。**具体授权条件以其各自原作者的说明为准**；若你是上述任一权利人并认为本包的分发方式不妥，请提 issue，我们会立即调整或移除相应内容。

## 4. 本仓库自己写的东西（保留所有权利，禁止转售）

`维护工具\MBR转GPT.cmd` / `scripts\MBR转GPT.ps1`（微软 `mbr2gpt` 官方工具的安全包装：MBR 系统盘转 GPT，先预检/校验，失败不改盘，并在转换后做 BCD 体检）、
`Install-40HXUnlock.ps1`（旧 Gen2 主线）、`一键解锁40HX.bat` / `scripts\一键解锁40HX.ps1`（单入口：首次部署选路线 → 完全关机再开机装驱动 → 再次运行自动收尾；2026-12-22 起调用 v3 方案；v3.2.1 起可选 Gen3 或 Gen2-only）、
`维护工具\恢复GEN2或GEN3.cmd`、`维护工具\切换PCIe模式为GEN2.cmd`、`scripts\降级到GEN2.ps1`、`维护工具\一键卸载.cmd`、`解锁状态检查.bat` / `scripts\解锁状态检查.ps1`（彩色状态检查 + CUDA 算力/带宽实测）、`维护工具\重新启用或补做显示输出.cmd` / `scripts\显示补丁迁移.ps1`、
`维护工具\关闭显示输出.cmd`（显示回滚）、
`payload\gen2-legacy\windows\40hx-retrain-inpout.ps1`（旧 Gen2 重训与 PASS/FAIL 判定）、`Unpack-Drivers.ps1`、`RunRebind.cmd`、`scripts\Gen2兼容任务.ps1`、
`一键修复Gen2.*`、`试跑REBAR.*`、`验证REBAR.ps1`（旧 Gen2 工具）、`工具-测试与修复\**`、`文档\**`、`排查指引.md`（部分为旧 Gen2 说明） ——
`Copyright (c) 2026 nie2100`，**保留所有权利（All rights reserved）**，**不在 MIT 授权范围内**（见 `LICENSE` 第一部分）：

- 允许：在你**自有的** CMP 40HX 设备上按文档安装、使用、备份、修改（自用）。
- 禁止（未经作者书面许可）：再分发、二次打包、改名销售、转卖，或作为商品 / 服务 / 教程的一部分对外提供。
- 想在自己的项目里复用这部分、或做商业分发 → 先联系作者取得书面许可。
- **上游部分（含我们对其的修改）仍然是 MIT**，那部分的再分发按 MIT 走即可（见 `LICENSE` 第二部分）。

> 2026-10-10 当天曾一度（约半小时）把自写部分也声明为 MIT，**同日更正为本节写法**：自写部分保留所有权利。
> 在那期间拿到 MIT 版本的人，对其已获得的副本仍可依 MIT 使用；从本版起，自写部分不再对外授权 MIT。

## 5. 其它

- 当前包在 **Gen2-only 兼容模式**中分发旧 Gen2 重训工具和 WinRing0/inpout 驱动（`payload\gen2-legacy\`）；Gen3 模式不加载。旧 OnlyEFI 与旧 ReBAR 固件仍只保存在 archive。
- `payload\gen3\40HXInstaller.exe` 由上游 main 源码（v3.2.1 之后，含 ACP=936 解析修复 + 本地 Gen2 配置支持）以 CLI-only（nogui）重建（见“本地修复”与仓库 `installer/`）；`files\40HXUNLK.EFI` 为基于 v3.2.1 EFI 源码的 Gen2 兼容构建。SHA-256 见 `payload\gen3\SHA256SUMS.txt`，主脚本每次安装前会校验。
- `payload\gen3\files\40HXUNLK.EFI` 基于上游 v3.2.1 EFI 源码增加了 Gen2 兼容预埋，不是上游原样；`payload\gen3\display\*` 为上游参考脚本。
- 若你是上述任一项目的作者并认为本包的分发方式不妥，请提 issue，我们会立即调整或移除相应内容。

## 6. 许可继承与衍生边界（2026-10-10 许可合规改造）

**许可继承**：上游 `PZH1gdmu/CMP40HX-Unlock` 的仓库与账号现均已不存在（2026-10-10 用 GitHub API 核实：返回 404），
但它当初公开的 **MIT 授权是永久且不可撤销的**，本仓库据此继续合法使用与再分发。按 MIT 的要求，我们做了三件事：

1. **完整保留原始版权声明与许可证文本**（`Copyright (c) 2026`）—— 见仓库根目录与包根目录的 `LICENSE`；
2. **明确声明自写部分的授权**：保留所有权利、禁止转售（`Copyright (c) 2026 nie2100`，见 `LICENSE` 第一部分）—— 这**不改变**上游部分仍然是 MIT 这个事实；
3. **逐项记录来源**（本文件），并让 `LICENSE` 随包分发：一键包目录里已放 `LICENSE`（`oneclick/LICENSE`），本轮之后打出的 Release zip 会自动带上它（**线上最新的 `pkg-20261008aa` 是在这次改造之前打的，里面没有**—— 已核对：那 78 个条目里没有 `LICENSE`）。

**衍生边界**（哪些来自上游、哪些是本仓库自写）：

以下为历史/已移出当前包的派生件记录，仅用于来源追溯；Gen2 兼容模式重新分发的 Windows 重训工具与驱动见第 0c 节。

| 部分 | 来源 | 说明 |
|---|---|---|
| 解锁原理、寄存器 / Gen2 研究结论、驱动选型 | 上游 CMP40HX-Unlock | 结论与思路沿用（上游仓库已不可访问，无法再逐行比对） |
| Windows 侧 helper（**全部为历史记录，2026-10-12 起不再分发**）：`Status.cmd` / `Uninstall_Auto.cmd` / `CMP40HXGen2.exe` / `AutoRetrain.cmd` | 上游 **CMP40HX-Unlock-OnlyEFI v0.1.1** 发布包的 `windows\` 目录（其源码为包内 `source/windows/CMP40HXGen2_prod.c`） | 曾按原样分发（未重编译、未改写），现已全部移除（功能由本仓自写的安装器/状态自检/卸载器覆盖）；历史 md5 留档：`CMP40HXGen2.exe` `1490de9bd90105e6ebc73e50abecc5cf`、`AutoRetrain.cmd` `0021c1978b749ee7e55834e2aa7ef59a`、`Status.cmd` `6e3f7dbd75d2e59fd824c195b7278477`（仓内上游原包存档 `payload/onlyefi-v0.1.1/` 与历史快照 `payload/windows-live/` 仍含，仅作来源证据） |
| `payload\EFI\40HXUNLK.EFI`（OnlyEFI v0.1.1，**已移出当前包**） | 上游 CMP40HX-Unlock-OnlyEFI | 历史上按原样分发；当前安装器不再使用 |
| ReBAR 版解锁固件 `payload\EFI\40HXUNLK-REBAR.EFI`（**已移出当前包**；历史上编译自 Cyridd/cmpunlocker 的 `unlock40x_v70.c` + 追加代码） | 上游 **Cyridd/cmpunlocker**（MIT）+ 本仓库自写增量 | 历史记录；当前 ReBAR 由上游 v3.2.1 EFI 承担 |
| 链式旧 ReBAR 固件 `payload\EFI\40HXUNLK-REBAR-CHAIN.EFI`（**已移出当前包**；旧 ReBAR 的链式改写版） | 旧 ReBAR EFI（同上，MIT + 本仓库增量）+ 本仓库的文件名等长替换 | 历史记录；上游/旧部分仍是 MIT。当前包不再提供旧链部署或回滚（老用户先 一键卸载 → 完全关机 → 重装新包） |
| Windows 侧 4 处借鉴做法（GSP 硬件绑定判定 / Secure Boot 点名 / ReBAR 读出 / UAC 提权路径） | 思路来自上游 **Cyridd/cmpunlocker**（MIT） | 结论与思路沿用，代码为本仓库自行实现 |
| 一键包安装器、**单入口 `一键解锁40HX.bat`（实现 `scripts\一键解锁40HX.ps1`；首次部署 → 冷启动装驱动 → 再次运行自动收尾；2026-12-22 起调用 v3 Gen3 方案）**、新状态自检、旧 Gen2 开机任务与多源自愈、首选路径 `40hx-retrain-inpout.ps1`（含并入的 Gen2 Stage2）、GSP 三态判定、各修复工具、全部文档 | 本仓库自写（`Copyright (c) 2026 nie2100`，**保留所有权利**、禁止转售） | 上游没有这些；其中 "Above 4G 的免驱动只读判据（CIM MMIO 窗口）" 与推荐/强制逻辑均为本项目自研。新 Gen3 入口依赖第 0 节 v3 安装器/EFI |
| `WinRing0x64.sys` / `inpoutx64.sys` / `inpoutx64.dll` | 各自原作者 | 自带数字签名，按 base64 文本原样分发 |
| `ThrottleStop.sys`（历史记录） | 原作者 | 曾按 base64 文本分发；2026-10-12 起退役，不再随包分发 |

> **NvAPI**：仅在明确回退旧版 V19/V20（`显示补丁迁移.ps1 -Profile standard`/`dpplus`/`v20`）时可能调用系统已安装 NVIDIA 驱动提供的 `nvapi64.dll`，只读获取当前运行的 VBIOS 映像（用于生成/迁移 V19）；默认零售 profile 不读取当前 VBIOS。本包不随包分发 NVIDIA 的 `nvapi64.dll`、`nvflash64.exe` 或其他专有工具。

> 若你是上游作者／权利人或认为本文件记录有误，请提 issue：核实后我们立即修正、或按要求移除相应内容。
