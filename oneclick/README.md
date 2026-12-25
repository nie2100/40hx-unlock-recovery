# CMP 40HX 一键解锁（算力 + PCIe Gen3 x16 + ReBAR 8 GiB + RT core + +2 SM + DP/DVI显示输出解锁 + 官方驱动 DEVID）

> **三步**：解压 → 双击 `一键解锁40HX.bat`（先只读体检，再让你选）→ **完全关机**再开机
> → 登录后等约 15 秒 → 双击 `解锁状态检查.bat` 看结论（绿=解锁成功 / 红=未解锁未达标 / 黄=未开启未实测）。

## 官方驱动 + DEVID（选项 2/5）——先看这里

> **想换官方 NVIDIA 驱动，就选 2（带 ReBAR）或 5（不带 ReBAR）。** 这是很多人最终会选的路线，也是步骤最多的一条；建议先按下面顺序操作。完整细节和故障排查见 [官方驱动 + DEVID 换 ID（选项 2/5）](#官方驱动--devid-换-id选项-25)。
>
> **准备**：显示器先接主板核显/备用输出；准备 DDU 和官方 NVIDIA 驱动（621.01+，本机 621.14 实测）；需要解锁 DP、DVI 输出口的，先准备自己的原版 40HX VBIOS（327KB 镜像或 1MB 整颗备份；本包会自动生成 V19，不内置成品 ROM）。
>
> 1. 双击 `一键解锁40HX.bat`，选 **2**（带 ReBAR）或 **5**（不带 ReBAR），按提示输入 `DEVID`。脚本写 v317 EFI、Gen3 策略和 `DEVID.CFG=1`（选 2 还写 `REBAR.CFG=1`）。
> 2. **完全关机再开机**（不是“重启”）。EFI 把 PCI ID 换成 `1F07`（36 SM）或 `1F06`（34 SM）；进 Windows 后 40HX 会变成“3D 视频控制器”/状态码 28，这是正常现象。
> 3. 用 **DDU** 完全卸载旧 NVIDIA/魔改驱动（不要覆盖安装）。
> 4. 安装官方 NVIDIA 驱动；设备名应变成 **RTX 2070** / **RTX 2060 SUPER**、状态码 0。不要再用 1F0B 魔改驱动。
> 5. 运行 **`官方驱动收尾.cmd`**：自动给新的 `1F07/1F06` 类键修复 Gen3，并自动生成/迁移 V19 显示覆盖（需要你的原版 VBIOS；包根已有 `显示覆盖-V19.rom` 时直接使用）。不接显示器的，只运行 `一键修复Gen3.cmd`。
> 6. **完全关机再开机**；登录后等约 15 秒，双击 `解锁状态检查.bat`。选 2 的确认 BAR1 = 8192 MiB；选 5 不启用 ReBAR；J1 DP 实测支持热插拔。
>
> **DVI 口注意**：J5 DVI 口解锁后实际输出的是 HDMI 2.0 信号；接 HDMI 显示器需要 DVI→HDMI 转接头才能正常使用；J1 是 DP 输出。
>
> 若体检已显示换 ID 成功且官方驱动状态码 0，可跳过第 3-4 步，直接运行 **`官方驱动收尾.cmd`**（第 5 步）；同一台机器还有真正的 RTX 2070/2060 SUPER 时不要用 DEVID 模式。

> **2026-12-22 变更**：本包原来的 PCIe **Gen2** 方案（WinRing0x64 / inpoutx64 直写 PCIe 寄存器 +
> `CMP40HX Gen2 PostBind` 开机任务）已整套替换为 **CMP40HX-Windows-v3.0.0 的 Gen3 方案**：
>
> 1. **v3 Rust FULL EFI**：开机清掉三个 Gen3 disable fuse shadow，同时继续解锁算力
> 2. **Windows 侧**：`RMPcieLinkSpeed=0x5` + 计划任务 `40HX PCIe Gen3 Bring-up`
>    （登录后 15 秒由 `nvlddmkm` RM 把链路切到 Gen3 x16）
> 3. **ReBAR**：官方 v3.0.0 的 `app/src/unlock.rs` 在 Gen3 完成、`restore_gates` 关闭三个 PLM gate
>    之后才调用 ReBAR；此时 ReBAR 的 XVE 配置写入会失败（`XveRejected`），BAR1 保持 64 MiB。
>    v317 EFI 内置该 ReBAR hook，在 Gen3 XVE 策略后、PLM 关门之前执行 ReBAR，并带 down-search 选址回退
>    （处理 X99 上 0xA00000000 不被路由的 `ApertureRejected`）；当前 1/2 通过 v3.1.5 `-rebar` 启用，旧手动合并脚本（不在菜单）可重部署同一 v317 EFI。旧完整 EFI 链只保留独立辅助脚本（仅旧 v3.0.0 EFI 需要，v317 会拒绝；不建议作为最终方案）。
>
> 全程**不加载第三方内核驱动**，不再需要停 ACE、不再部署 WinRing0/ThrottleStop/inpoutx64。
>
> **算力解锁**和 **ReBAR 8 GiB** 两个功能仍然保留（当前菜单 1/2/4/5；旧回退/手动入口改为独立 `.cmd`），
> Gen3 解锁必须用带 Gen3 熔丝影子的 v3 EFI，原来的 OnlyEFI 没有这个能力；v317 把 ReBAR 合进 EFI 本体，
> 当前 1/2 用 v3.1.5 `-rebar` 启用；旧手动合并脚本仍可重部署同一 v317 EFI（不是把启动项换回旧 EFI）。
> 旧 Gen2 / OnlyEFI 的入口、工具、文档、旧驱动载荷已**移出本包**（放仓库 `archive/`：`oneclick-旧Gen2-20261219a/`、
> `onlyefi-era-2026/`、`移出一键包-20261224/`）；本包根目录只留新方案真正用到的脚本与 `payload\`。
>
> **2026-12-24 更新**：ReBAR 8 GiB 的 BIOS 前提补全 —— 除了 `Above 4G Decoding`，还要把
> **`Re-Size BAR Support` 打开**（微星 Z370-A PRO + BIOS 2.D3 + 驱动 621.72 实测：只开 Above 4G 时
> 64 位 MMIO 窗口只有约 2 GiB，8 GiB BAR1 放不下；打开后合并 EFI 首次选址 `0x400000000` 直接成功，
> 算力 + Gen3 x16 + ReBAR 8 GiB 三全）。`解锁状态检查.bat` 会按颜色输出各项，并在末尾给出一行 `==== 结论 ====`。
>
> **2026-12-25k（当前版本）**：新增 PowerShell 移植 `生成显示VBIOS.ps1`，并用 `官方驱动收尾.cmd` 把官方驱动收尾压成一步：自动 Gen3 + 显示输出解锁（直接接受原版 40HX VBIOS，327KB 或 1MB 整颗备份自动生成 V19 并迁移）；2/5 官方流程改为“准备 + 6 步”。MIT 许可与上游署名见 `payload\vbios\LICENSE`、`LICENSE`、`THIRD_PARTY.md`。安装逻辑、菜单编号、EFI、Installer 未变。
>
> **2026-12-25j**：标题改为 **DP/DVI显示输出解锁**；2/5 流程用词更正——第 6 步改为“重跑一键解锁选 3（或 一键修复Gen3.cmd）”，第 7 步改为“需要解锁 DP、DVI 输出口的，运行 显示补丁迁移.cmd”；补 **J5 DVI 口解锁后实际输出 HDMI 2.0 信号，接 HDMI 显示器需要 DVI→HDMI 转接头**。脚本同步更新；安装逻辑、菜单编号、EFI 与 `40HXInstaller.exe` 未变。
>
> **2026-12-25i**：README 顶部新增“官方驱动 + DEVID（选项 2/5）——先看这里”完整流程；一键解锁脚本在选 2/5 前、安装后和“下一步-重启后看这里.txt”里都输出同样的准备 + 8 步指引。安装逻辑、菜单编号、EFI 与 `40HXInstaller.exe` 未变。
>
> **2026-12-25h**：文档标题补充 **J5/J1 显示输出解锁**（7-Gate 显示探针；需 V17/V19 Windows 侧覆盖，另见“用法”和“怎么算成功”）；脚本、菜单、EFI 与 `40HXInstaller.exe` 与 v20261225g 相同。
>
> **2026-12-25g**：文档更正——**RT core 数量 = 有效 SM 数**：健康芯片 `sms=36` 时 36 个，缺陷 TPC 保持 `sms=34` 时为 34 个；上游文档中的“34 个”来自 34 SM 样本。脚本、菜单、EFI 与 `40HXInstaller.exe` 与 v20261225f 相同。
>
> **2026-12-25f**：发布包精简——移除 `40HXCheck.exe`（自检改用 `解锁状态检查.bat`）与 `40HXUninstaller.exe`（卸载改用 `40HXInstaller.exe -uninstall`，主入口仍是 `一键卸载.cmd`）；6 个根目录 `.ps1` 收进 `scripts\`（`.bat`/`.cmd` 入口留在根）；**恢复 `MBR转GPT.cmd`**（封装微软 `mbr2gpt`，脚本在 `scripts\`），并在体检中增加系统盘 MBR/GPT 检测与转换风险提示；同时清理未使用的 GSP 残留字段，供 MBR 系统盘客户先转 GPT。菜单、EFI 与 `40HXInstaller.exe` 未变，zip 约 3.9 MB。
>
> **2026-12-25e**：更正 J1 显示说明——**J1 原生 DP 直连 4K60（594 MHz）已验证**（Windows + V19，0 次 HPD 掉线）；当前实时拓扑为 J1→HD TO USB DP 4K60 与 J5→TCL HDMI 4K60。菜单、脚本、工具与 v317 EFI 与 v20261225d 相同。
>
> **2026-12-25d 菜单改版**：安装/修复菜单精简为 5 项：
> **1 原生 1F0B + ReBAR 8GiB；2 DEVID + ReBAR 8GiB；3 只修 Gen3；4 原生 1F0B 不启用 ReBAR；5 DEVID 不启用 ReBAR**。
> 1/2/4/5 共同包含：算力 + Gen3 + RT/光追（DX12 Feature Level 12_2）+ +2 SM（仅非缺陷芯片）+ 7-Gate 显示探针；显示输出由 `官方驱动收尾.cmd` 自动生成 V19 并迁移。
> 原生 1/4 会关闭 DEVID（当前若是 1F07 官方模式，会先提示切回 1F0B 没有正向收益并需确认）；
> DEVID 2/5 会开启 DEVID；**2/5 换 ID 冷启动后先用 DDU 完全卸载旧 NVIDIA/魔改驱动，再装官方驱动**（上游流程）。
> 旧版编号→新版：旧 2→新 1、旧 7→新 2、旧 3→新 3、旧 1→新 4、旧 6→新 5；旧 4/5（旧链/手动合并）已移出菜单，应急时直接运行对应 `.cmd`。
>
> **2026-12-25c 更正**：J1 DP 实测支持热插拔（拔掉再插上系统可识别）；请忽略 v20261225b 文案中“不支持热插拔 / 必须开机时插线”的表述。
>
> **2026-12-25b**：工具升级 v3.1.5 + v317 EFI；下文更早的 ReBAR/Gen3 技术说明保留，选项编号统一以页面顶部最新版本为准。

---

## 下载 / 安装

本包已经包含 v3 工具（`payload\gen3\`），不需要另外下载：

```
payload\gen3\40HXInstaller.exe     v3.1.5 安装器（EFI + Gen3 策略 + DEVID + 登录任务）
payload\gen3\EFI\40HXUNLK.EFI      v3.1.5 上游 EFI（本包实际安装会显式传 v317，见下）
```

校验值见 `payload\gen3\SHA256SUMS.txt`；主脚本每次安装前都会校验工具和固件哈希。

---

## 前提

| 项 | 要求 |
|---|---|
| 系统 | 真机 Windows，UEFI + GPT；**系统盘若为 MBR，先用根目录 `MBR转GPT.cmd` 转 GPT**（见下） |
| Secure Boot | **必须关闭**（v3 EFI 未签名；开着会静默不执行） |
| BIOS | **`Above 4G memory/Crypto Currency mining`（= Above 4G Decoding）= Enabled**；**要 ReBAR 还要 `Re-Size BAR Support` = Enabled**（没有这项就只开 Above 4G）；CSM / Fast Boot 建议 Disabled；x16 槽 PCIe 速率设 Auto |
| BitLocker | 关闭或暂停（改 ESP/启动项时避免恢复密钥） |
| 显卡 | CMP 40HX。原生模式：`10DE:1F0B` + 1F0B 魔改驱动（621.72 实测）；官方模式（选项 2/5）：换 ID 成 `10DE:1F07`/`1F06` + 官方 NVIDIA 驱动 621.01+（本机 621.14 实测）；换 ID 冷启动后先用 DDU 完全卸载旧 NVIDIA/魔改驱动，再装官方驱动 |
| 显示（官方模式） | 换 ID 前先把显示器接主板核显/备用输出；换 ID 后装官方驱动前 40HX 是状态码 28，不能出图。需要解锁 DP、DVI 输出口的，装完官方驱动后运行 `官方驱动收尾.cmd`（自动生成 V19 并迁移） |
| GSP | 驱动默认即可（本包不检查/不写 GSP；`EnableGpuFirmware=1/0` 都实测可用） |
| 快速启动 | 安装时会自动关闭 |
| 安全软件 | 允许写 ESP/固件启动项；厂商安装器需要管理员。如被拦截，把本包目录、`payload\gen3`、`C:\ProgramData\CMP40HXGen3` 加进信任区 |

> **MBR 系统盘怎么办？** 当前解锁要求系统盘 GPT + UEFI 引导。**一键脚本体检会检测系统盘分区样式；发现 MBR 会阻塞安装，并在体检末尾显示 `MBR转GPT.cmd` 的使用指引和风险提示。** MBR 盘用根目录 **`MBR转GPT.cmd`**（封装微软官方 `mbr2gpt`）：先预检 + `/validate`，校验不过不改盘；转换完成后重启进 BIOS，把引导模式从 Legacy/CSM 改成 UEFI、Secure Boot 保持关闭，能进 Windows 后再跑 `一键解锁40HX.bat`。转换通常保留数据，但仍有风险：**先备份重要数据，暂停/关闭 BitLocker**；系统盘 >3 个分区或 C: 空间不足时工具会在预检拒绝，别强行转换。

> BIOS 里没有 Above 4G Decoding 的主板可以跳过该项；但 ReBAR 8 GiB 需要它。**微星 Z370-A PRO + BIOS 2.D3 实测：
> 只开 Above 4G 时 64 位 MMIO 窗口只有约 2 GiB（`0x2F90000000..0x3000000000`），放不下 8 GiB BAR1（还要求 8 GiB 对齐）；
> 把 `Re-Size BAR Support` 也设 Enabled 之后窗口才够大（EFI 首次选址 `0x400000000`，`attempt=0` 直接 Active）。**
> 第一次开机时 EFI 会自证，失败会整体回滚，系统照常启动，只是 ReBAR 没开。
>
> Gen3 / ReBAR 都是易失的硬件行为，依赖平台、BIOS 和 NVIDIA 驱动。v3.1.5 上游只在特定显卡/平台/驱动
> （文档记录为 NVIDIA 621.01）做过完整验证；本包另实测官方 621.14 + DEVID 1F07 与 1F0B 621.72；本包不能保证所有主板/驱动组合都成功。若失败，请保留
> `logs\Gen3-*.log` 和 `%LOCALAPPDATA%\40HXUnlock\logs\` 里的官方日志。

---

## v3 安装器会改哪些引导项

选项 1/2/4/5 会调用 `40HXInstaller.exe -y -efi payload\gen3-custom\40HXUNLK.EFI`，它通常会：

- 写 `\EFI\40HX\40HXUNLK.EFI`，并按 v3 的 dual-path 方式更新 `\EFI\Boot\bootx64.efi` 兜底（原文件备份为
  `bootx64.efi.40hx.bak`；主脚本的内置卸载会处理）；
- 创建/更新固件启动项 `40HX Unlock`，并把它放到第一位（本包脚本随后核对并修正 BootOrder）；
- 注册登录任务 `40HX PCIe Gen3 Bring-up`（SYSTEM，登录后约 15 秒运行）；
- 写入 `RMPcieLinkSpeed=0x5`、`\EFI\40HX\GEN3.CFG`，并关闭快速启动；
- 清理旧的 Gen2 任务/驱动残留。
- 选项 1/2 随后调用 `-rebar`；选项 4/5 调用 `-norebar`。选项 2/5 再调用 `-devid-swap` 写 `DEVID.CFG`，选项 1/4 再调用 `-nodevid-swap` 关闭 DEVID。
- 旧手动合并脚本仍可走 `启用合并Gen3-ReBAR.cmd` 重部署同一 v317 EFI（备份/回滚用；不在菜单）。

> **为什么仍保留 `40HXInstaller.exe`？** `40HXUNLK.EFI` 只是开机阶段执行的 v317 EFI；Windows 侧写 ESP、备份/更新 `bootx64.efi`、注册并置首固件启动项、注册 Gen3 登录任务、写 `RMPcieLinkSpeed`/`GEN3.CFG`、切换 `DEVID.CFG`/`REBAR.CFG`、关闭快速启动，以及内置 `-uninstall`，都由这个安装引擎完成。要彻底移除它，就得重写 ESP/启动项/计划任务/注册表/RM IOCTL/卸载逻辑，工作量和风险都大；本版只移除了独立的 Check/Uninstaller exe。

> v3.1.5 的 `-rebar`/`-gen3-enable`/`-devid-swap` 会校验 EFI 必须是当前安装的 v317；因此本包所有安装/修复命令都显式传
> `-efi payload\gen3-custom\40HXUNLK.EFI`。手动直接运行安装器时也必须带 `-efi`，否则会以为 40HXUNLK.EFI 不匹配而拒绝。
> 选项 1/2 已内置 ReBAR hook（v317），不需要旧 v3.0.0 的合并部署脚本；旧手动合并脚本仅保留为重部署/回滚入口。

本包脚本另外会删除旧的 `40HX Unlock + ReBAR` / `40HX REBAR TEST` 固件启动项（避免误进旧 EFI），
并把旧 Gen2 的 `CMP40HX Gen2 PostBind` 等任务清掉。具体以安装器自己的日志为准。

## 用法

双击 `一键解锁40HX.bat`。脚本先做只读体检，然后让你选：

| 选项 | 做什么 |
|---|---|
| **1** | **原生 1F0B + ReBAR 8 GiB**（需已装 1F0B 魔改驱动）：解锁算力 + Gen3 + RT/光追（DX12 Feature Level 12_2）+ +2 SM + 7-Gate 显示探针（v317 EFI；`-rebar`） |
| **2** | **DEVID 换 ID（官方驱动）+ ReBAR 8 GiB**：先接核显/备用输出 → 冷启动换 ID → **DDU 卸载旧驱动** → 装官方驱动 → 回来选 3 |
| **3** | 只修复 Gen3 的 Windows 侧设置（`GEN3.CFG` + `RMPcieLinkSpeed=0x5` + 登录任务）；**要求 ESP 上是 v317 EFI**；不改 EFI/ID/ReBAR；官方驱动装好后必选一次 |
| **4** | **原生 1F0B，不启用 ReBAR**（需已装 1F0B 魔改驱动）：算力 + Gen3 + RT/光追 + +2 SM + 7-Gate |
| **5** | **DEVID 换 ID（官方驱动），不启用 ReBAR**：流程同 2，但不启用 ReBAR |
| **r** | 只体检，什么都不改 |
| **u** | 撤销 ReBAR（保留算力和 Gen3；旧链如存在会先回滚） |
| **x** | 先去 BIOS 改设置，本次什么都不改 |

> 1/4 会写 `DEVID.CFG=0`（`-nodevid-swap`）。当前若是 1F07 官方模式，脚本会提示“切回 1F0B 没有正向收益”，并需输入 `NATIVE` 确认（非交互需 `-Force`）。
> 2/5 会写 `DEVID.CFG=1`（`-devid-swap`）。换 ID 冷启动后先用 DDU 卸载旧 NVIDIA/魔改驱动，再装官方驱动。
> 旧 ReBAR 链/手动合并 EFI 已移出菜单，但对应 `.cmd` 仍可单独运行（高级/应急）。

也可以带参数直跑：

```bat
一键解锁40HX.bat 1
一键解锁40HX.bat 2
一键解锁40HX.bat 3
一键解锁40HX.bat 4
一键解锁40HX.bat 5
一键解锁40HX.bat 1 force
一键解锁40HX.bat 2 force
一键解锁40HX.bat r
一键解锁40HX.bat u
```

### 安装后必须做

1. **完全关机再开机**（开始菜单 → 关机，最好拔电 10 秒再开）。**不是“重启”**。
   算力解锁和 Gen3 熔丝影子清除都在开机 EFI 阶段完成。
2. 开机时若看到 `40HX Unlock` 跑码界面，属正常现象。
3. 进入 Windows 后**等待约 15 秒**，让 `40HX PCIe Gen3 Bring-up` 任务把链路切到 Gen3 x16。
4. 以管理员身份运行 `解锁状态检查.bat`（只读；绿/红/黄 + 末尾「结论」；非管理员运行时可能把 Gen3 任务读成未注册）。

> 若选了 2/5（DEVID）：换 ID 冷启动后先用 **DDU 完全卸载旧 NVIDIA/魔改驱动**，再装官方 NVIDIA 驱动；不要直接覆盖安装。详细步骤见“官方驱动 + DEVID 换 ID”一节。

> 安装后执行 `RMPcieLinkSpeed=0x5` 和 `40HX PCIe Gen3 Bring-up` 是 v3 的 Windows 侧 Gen3 激活方式；
> 如果任务还没跑完，`nvidia-smi` 的 `pcie.link.gen.current` 可能仍显示 Gen1（省电降速），以 `解锁状态检查.bat`
> 读到的 Gen3 状态为准。

### 官方驱动 + DEVID 换 ID（选项 2/5）

适用：不再使用 1F0B 魔改驱动，改用官方 NVIDIA 驱动；保留 RT core + +2 SM + 7-Gate 显示（v317）。

**EFI 会做什么**：按有效 SM 数写 `FUSE_OPT_PCIE_DEVIDA/B`：健康芯片 36 SM → `1F07`（RTX 2070），缺陷 TPC
34 SM → `1F06`（RTX 2060 SUPER）；`DEVID.CFG=1` 才启用。v3.1.5 工具和 v317 都已识别 `1F06/1F07`；
v317 的 port_tls 修复保证换 ID 后端口 TLS 仍播种（`port_tls=true`）。

**开始前（必须）**

- **显示器接到主板核显或备用显示输出**；换 ID 后旧 1F0B 驱动不再绑定，40HX 在装官方驱动前会变成
  “3D 视频控制器”（状态码 28），不会出图/跑 CUDA。请有第二条控制/显示路径再操作。
- 已下载 **DDU** 和官方 NVIDIA 驱动（上游验证 621.01，本机 621.14 实测），驱动应支持 RTX 2070/2060 SUPER。按上游流程，换 ID 冷启动后要先用 DDU 完全卸载旧 NVIDIA/魔改驱动，再装官方驱动。
- 需要解锁 DP、DVI 输出口的：准备好你自己的原版 40HX VBIOS（327KB 镜像或 1MB 整颗备份；本包不内置成品 VBIOS）；装完官方驱动后运行 `官方驱动收尾.cmd`，它会自动生成 V19 并迁移到新类键。
  官方驱动模式**不能继续用绑在旧 1F0B 类键上的显示覆盖**，否则 40HX 无画面。
- 不要把官方模式装在有**真正的 RTX 2070/2060 SUPER** 的同一台机器上：`1F07/1F06` 与零售卡设备 ID 相同，
  主脚本按 ID 识别，可能读错设备/改错类键；显示迁移脚本会按 `SUBSYS_88041043` / `CC_0302` 过滤，但整机其它工具不保证。
- 物理显示器若接 J1 DP：**本机实测支持热插拔**（拔掉再插上系统可识别）；若换 ID 后首次无画面，先查输入源/DP 线，J5 DVI→HDMI 可备用（DVI 口输出 HDMI 2.0 信号，需 DVI→HDMI 转接头）。
- BitLocker 已关/暂停，Secure Boot 已关，确保能接受一次完全关机。

**步骤**

1. 双击 `一键解锁40HX.bat`，选 **2**（启用 ReBAR 8 GiB）或 **5**（不启用 ReBAR）。进入后会再要求输入 `DEVID`
   （交互窗口会要求输入 `DEVID`；只有直接调用 ps1 的 `-Choice 2/5 -Yes` 才是非交互，且必须同时给 `-Force`。批处理 `2 force` 仍会交互要求输入 `DEVID`）。
   脚本安装 v317 EFI，写 Gen3 策略/任务，并写 `\EFI\40HX\DEVID.CFG=1`（选项 2 还会写 `REBAR.CFG=1`）。
2. **完全关机再开机**（不是“重启”）。EFI 把 ID 换成 `1F07` 或 `1F06`；Windows 里设备可能显示为
   “3D 视频控制器”或状态码 28，这是正常现象。
3. **用 DDU 完全卸载旧 NVIDIA/魔改驱动**（上游流程；按 DDU 提示操作，必要时重启）。若体检已显示已换 ID 且官方驱动正常（状态码 0），可跳过 3-4 步。
4. 安装官方 NVIDIA 驱动；设备名应变为 **NVIDIA GeForce RTX 2070** 或 **RTX 2060 SUPER**，状态码 0。
5. 运行 **`官方驱动收尾.cmd`**：自动给新的 `1F07/1F06` 类键修复 Gen3，并按需自动生成/迁移 V19 显示覆盖。
   - Gen3：写 `RMPcieLinkSpeed=0x5`、`GEN3.CFG=1` 并重建 `40HX PCIe Gen3 Bring-up` 任务，随后请求一次 Gen3。
   - 显示：把你的原版 40HX VBIOS（327KB 或 1MB 整颗备份）拖进窗口，自动生成 `显示覆盖-V19.rom` 并迁移到当前类键；包根已有该文件时直接回车使用。
   - 只修 Gen3、不接显示器：只运行 `一键修复Gen3.cmd` 即可。
   显示迁移只找当前活动的 40HX（`SUBSYS_88041043` 或 `CC_0302`），先 `reg export` 备份类键，再写 `vbios` + 16 个 RM 键，并逐项读回校验：
   `AdapterType`、`EnableMsHybrid`、`EnableGpuFirmware`、`RmDisableGspLoad`、`RmDpuHdcpOffload`、`RmDisableHdcp22`、
   `RMHdcpOffload`、`RMDisableDispNotifyCfgCmd`、`RMEnableIMP`、`RmDisableDisplayMux`、`RmDisableOptimalPowerForPadlinkPll`、
   `RmDisableDispClkDisablement`、`RmDispLowPowerFeatures`、`RmDispInitLatencyDispclkOptimization`、
   `RMI2cValidatedPortMask`、`RMI2cRevalidateDdcPortWAR`；并删除 `RmDisableGsp`/`RmDisableDisplay`/`EdidLock`/`DevicesConnected`。
6. **完全关机再开机**；显示器接 J1 DP 也支持热插拔（实测拔掉再插上系统可识别）。登录后等约 15 秒，运行 `解锁状态检查.bat`。
   期望：设备 ID `1F07`/`1F06`、官方驱动、EFI 日志 `devid_swap=true devid=1f07`、`port_tls=true`、Gen3 x16、
   `ttu=1 ss_or=0 tpc_unlk=1 sms=36`；状态检查实测前先最小化 Chrome/关闭 GPU 占用程序。

**成功判据与注意**

- 显示类键会随换 ID、重装/更新官方驱动重建；显示类键每次重建后，重新运行 `官方驱动收尾.cmd`（或先 `一键修复Gen3.cmd` 再 `显示补丁迁移.cmd`）。
- `显示补丁迁移.cmd` 会在包目录生成 `backup-display-*.reg`；若某个类键写入/读回失败，可在管理员终端 `reg import` 该备份回滚。未知 327KB ROM 无法自动生成时，会要求输入 `PATCHED` 确认它已是 V17/V19 后才继续；不确认不会写显示类键。仍请自行确认是 40HX 的 ROM，不要使用其它显卡的 ROM。
- 兼容启动链：若体检显示“Windows Boot Manager 路径方式”（没有独立的 `40HX Unlock` 固件启动项），优先用选项 1/2/4/5；旧链/合并辅助脚本（已不在菜单）仍依赖描述为 `40HX Unlock` 的启动项，找不到时可能失败。
- 官方模式下 `-status` 能识别 1F07（实测 `GPU 40HX detected: true`）；`一键解锁40HX.bat` 的体检会推荐选项 3 刷新 Gen3。
- 选项 1/4 会自动 `-nodevid-swap` 关闭 DEVID，下次开机 ID 回到 1F0B；要装回 1F0B/魔改驱动，显示覆盖需重新迁移到 1F0B 类键。若当前已是 1F07 官方模式，脚本会提示切回 1F0B 没有正向收益，并要求输入 `NATIVE` 确认。
- `一键卸载.cmd`（主脚本 `-Choice uninstall`）会删除 `DEVID.CFG`；卸载后官方驱动不再绑定 1F0B，需重装驱动/回滚显示。
- 本机实测: 官方 621.14 + 1F07 + V19；J5 HDMI 4K60、J1 原生 DP 直连 4K60 均可用（J1 DP 支持热插拔）；当前实时拓扑为 J1→HD TO USB DP 4K60 + J5→TCL HDMI 4K60；Gen3 x16、BAR1 8192 MiB、36 SM、dp4a 34.1 TOPS / WMMA 70.2 TFLOPS。
- 若换 ID 后没有画面但设备正常：先确认显示覆盖已迁移、输入源/DP 线正确；J1 DP 实测支持热插拔。不要反复换 ID。

### 旧版手动入口：合并单 EFI（已不在菜单）

官方 v3.0.0 在 `app/src/unlock.rs` 先调用 `gen3::execute`，Gen3 内部的 `restore_gates` 关闭
三个 PLM gate 之后才调用 `rebar::execute`；此时 ReBAR 对 XVE/BAR 的配置写入不再可靠，本机日志
表现为 ReBAR 的 `RESULT XveRejected`，BAR1 仍是 64 MiB。旧版选项 4/旧链脚本又把旧完整 ReBAR EFI
接在后面，旧算力/Gen2 预置会把 Gen3 覆盖，最终只能 BAR1 8192 但最大 Gen2。

合并 EFI 在 v3.0.0 Rust EFI 源码基础上合入：上一版的 ReBAR hook、cat3399 的
7-Gate 显示解锁补丁、v3.1.5 的 TPC +2 SM / RT core（TTU）/ DEVID，以及本仓库的 port_tls 修复：

- `core/src/gen3.rs`：新增 `run_with_hook`，在 Gen3 XVE 策略已经设置、PLM gate
  **尚未关闭** 时调用 hook；GATES 扩为 7 门（加 FLOORSWEEP / PMGR E5C4 / E2B0 / E2B4），
  并执行 `run_display_probe`；按 v3.1.5 置 `OPT_SM_TTU_EN=1`、清 7 个 `OPT_SM_SPEED_SELECT_*`、
  只清非缺陷且非 CP 的 TPC 禁用位（+2 SM）；
- `app/src/gen3.rs`：hook 里执行 ReBAR relocation；`DISPLAY_PROBE` 日志与 J5 GPIO 初始化；
  `GEN3_SHADOWS` 日志新增 `ttu` / `ss_or` / `tpc_unlk` / `sms` / `devid_swap` / `devid` 字段；
- `app/src/unlock.rs`：Gen3 开启时 ReBAR 由 Gen3 内部完成，不再在关门后再跑一次；payload 校验哈希为 7-Gate 版；
- `core/src/pci.rs` / `core/src/gen2.rs`：身份校验接受 `1F0B/1F07/1F06`（`is_cmp40_id`），修复 DEVID 换 ID 后
  `port_tls` 不播种的问题；`core/tests/gen3.rs` 覆盖并断言 `port_tls_set=true`。

对于原来的 Gen3 + ReBAR 部分，实际执行次序是：

```text
v3 算力解锁 + Gen3 fuse shadow / XVE 策略
  -> ReBAR（XVE size/BAR1/bridge window）
  -> 关闭 PLM gate
  -> Windows
```

这与题目要求的“先 Gen3、再 ReBAR”一致；ReBAR 不再需要旧完整 EFI，也不会再跑旧
Gen2 预置。生成的单 EFI 在：

- `payload\gen3-custom\40HXUNLK.EFI`（sha256
  `eb73d5ddcbb48e4f0b9f9e72e8f1f4269864340378491848dea2d16bc6b2652b`，513,024 B）

部署入口：

- 当前菜单 **1/2** 用 v3.1.5 `-rebar` + v317 EFI 启用内置 ReBAR（不再调用本脚本）；旧手动入口可双击
  `启用合并Gen3-ReBAR.cmd` 部署同一个 v317 EFI（带备份和回滚标记）。
- 旧手动脚本会先回滚旧版选项 4 的旧链（恢复原生 Windows Boot Manager），备份当前
  `40HXUNLK.EFI` / `bootx64.efi` 到 `.pre-merge.bak`，再替换成合并 EFI，并写
  `GEN3.CFG=1`、`REBAR.CFG=1`，同时把 `40HX Unlock` 启动项的 loadoptions 设为
  `40HXUNLK.EFI --experimental-rebar`（清掉不启用 ReBAR 选项可能留下的 `norebar`）。
- 该手动脚本不改 v3 的 Gen3/REBAR 任务和注册表；不改 `bootmgfw.efi`。
- 回退：`恢复合并前EFI.cmd`（恢复部署前 v3 EFI；旧链可用 `启用旧ReBAR-Gen3.cmd`，已不在菜单）。

注意：

- 当前标准安装选项（1/2/4/5）都会部署 v317，**不会再用 v3.0.0 官方 EFI 覆盖**；若 ESP 上仍是旧版本，
  按当前模式重跑 1/4（原生）或 2/5（官方）即可。旧手动合并脚本只是同一 v317 的手动部署入口。
- v317 包含 **+2 SM**（只对非缺陷芯片生效，34→36 SM）、**RT core**（`OPT_SM_TTU_EN=1`，DirectX 12 Ultimate / 12_2；数量与有效 SM 数一致：`sms=36` → 36 个，`sms=34` → 34 个）、
  **7-Gate 显示解锁**（含 J5 GPIO 初始化）、**DEVID swap**（见“官方驱动 + DEVID 换 ID”）、ReBAR hook 和 port_tls 修复。
  J1 原生 DP 还需 Windows 侧 V19 VBIOS/注册表覆盖，**不在 EFI 内**；用 `官方驱动收尾.cmd` 自动生成 V19 并迁移；J1 原生 DP 直连 4K60 已验证，J1 DP 实测支持热插拔。
- 验证是否开核/RT/DEVID（看 ESP `\EFI\40HX\LOGS\` 最新日志，或 `收集EFI日志.cmd`）：
  `GEN3_SHADOWS restored=… ttu=1 ss_or=0 tpc_unlk=1 sms=36` → 36 SM + RT 已开；`sms=34` → 芯片 TPC 有缺陷（正常）；

> **RT core 数量以有效 SM 数为准**：Turing 每个 SM 一个 RT core。`sms=36` 时 36 个；`sms=34` 时 34 个。上游“34 个”是 34 SM 样本，不能直接套在 +2 SM 成功的健康芯片上。
  `devid_swap=true devid=1f07` → 官方模式换 ID；`port_tls=true` → 端口 TLS 已播种；`DISPLAY_PROBE ran=true` → 7-Gate 显示探针已执行。
  Windows 侧可用 `dxdiag` 看 Feature Levels 是否含 `12_2`。
- 2026-12-22 16:25 的合并 EFI 已加入 down-search，处理 X99 上 `0xA00000000` 不被路由导致的
  `ApertureRejected`：从当前桥窗口基址向下按 8 GiB 逐块尝试，每个候选都实际做 aperture 校验。
  若日志里仍是其它失败原因（`XveRejected` / `NoWindow` / `NoBridge`），请运行
  `收集EFI日志.cmd` 把 `logs\ESP-*.zip` 发回，根据日志继续调整。
- 该 v317 EFI 由 v3.0.0 源码（MIT，Cyridd/cmpunlocker）重新编译，采用其中的 C
  ReBAR/BAR1 relocation 逻辑，并合并 v3.1.5 的 +2 SM / RT core / DEVID、cat3399/cmp40hx-display-unlock（MIT）
  的 7-Gate 显示补丁与 port_tls 修复；不是旧 `40HXUNLK-REBAR.EFI` 的完整副本。改后源文件见
  `payload\gen3-custom\source\`。

### 旧版手动入口：旧 ReBAR 链（已不在菜单）

> **v317 上不要运行旧链脚本**：v317 已内置 ReBAR hook，脚本会检测到 v317 并拒绝旧链（避免重复/冲突）。本节只对仍在使用旧 v3.0.0 EFI 的机器保留；菜单已不提供，需要时直接运行 `启用旧ReBAR-Gen3.cmd`。

本机 v3 EFI 自带的实验性 ReBAR 没有把 BAR1 拉到 8192 MiB，但旧包的 C 版
`40HXUNLK-REBAR.EFI` 在这台机器上可以。**不能直接把启动项换成旧 ReBAR EFI**：
那样会丢掉 v3 EFI 在开机阶段清除的 Gen3 fuse shadow，Gen3 会失效。

旧版选项 4 / 旧链脚本的做法是把旧 ReBAR EFI **接在 v3 Gen3 EFI 后面**，链是：

```
固件 40HX Unlock
  -> \EFI\40HX\40HXUNLK.EFI          （v3：算力 + Gen3 shadow）
  -> \EFI\Microsoft\Boot\bootmgfw.efi （旧 ReBAR EFI 的改写版：算力 + 旧 ReBAR）
  -> \EFI\Microsoft\Boot\bootwin1.efi （真正的 Windows Boot Manager）
  -> Windows
```

具体文件动作：

- 把 ESP 上真正的 Windows Boot Manager 备份为 `bootmgfw.efi.gen3-rebar.bak`，并复制为
  `bootwin1.efi`；
- 把 `payload\EFI\40HXUNLK-REBAR-CHAIN.EFI`（旧 ReBAR EFI，仅把内部链向
  `bootmgfw.efi` 的文件名等长改成 `bootwin1.efi`）写到 `bootmgfw.efi`；
- 新增固件启动项 **`Windows Direct (no Gen3/ReBAR)`**，指向 `bootwin1.efi`，放在
  `40HX Unlock` 之后作为备用入口；
- 不改 v3 EFI、算力、Gen3 设置；v3 ReBAR 策略保持原样，即使它先尝试失败，后续旧 ReBAR
  仍会生效。
- 旧 ReBAR 自带 Gen2 的 XVE/XP 预置，但它不写 v3 的 Gen3 fuse shadow 寄存器；最终的 Gen3
  仍由登录后的 `40HX PCIe Gen3 Bring-up` 任务请求。冷启动后请等约 15 秒再看状态；如果仍是
  Gen2，可再运行 `payload\gen3\40HXInstaller.exe -gen3 -lang zh` 手动请求一次。

**风险**：

- 这会修改系统盘 ESP 的 Windows Boot Manager。链异常时可能进不了 Windows；先在 BIOS
  启动菜单里选 **`Windows Direct (no Gen3/ReBAR)`**（只启动 Windows，不带 Gen3/ReBAR）。
- 旧 ReBAR 的启动界面可能出现或短暂等待，这是旧程序行为。
- Windows 更新可能重新覆盖 `bootmgfw.efi`，使旧 ReBAR 链失效（Gen3 通常仍在）；运行 `启用旧ReBAR-Gen3.cmd`（已不在菜单）即可恢复链。
- 回滚：`恢复Gen3原引导.cmd`；`一键卸载.cmd` 也会在卸载前自动尝试回滚旧 ReBAR 链。
- 不要把已归档的旧 `试跑REBAR.cmd` 当成这个链来用；它还是旧 Gen2 的直接部署工具。
- **旧链已实测会把最大链路压回 Gen2（BAR1 8192 但 Gen3 失效）**；它只作为回退方案。
  要真正的 Gen3 + ReBAR，请用当前菜单 1/2 的 v317 内置 ReBAR；旧手动合并脚本部署时会自动回滚掉旧链。

> **光追与 DX12 Feature Level 12_2**：RT core 提供硬件光线追踪（光追）；DX12 Feature Level 12_2（DX12 Ultimate）是 Windows API 特性等级，包含光追以及 Mesh Shader、VRS 等。本包开启 RT core 后 `dxdiag` 可报告 12_2；两者相关但不等同。

## 怎么算成功

| 检查 | 怎么查 | 期望 |
|---|---|---|
| 快捷状态 | 双击 `解锁状态检查.bat`（只读） | 颜色：绿=解锁成功项 / 红=未解锁未达标项 / 黄=未开启未实测项；逐项见 设备状态码 / 算力解锁 unlocked=true / PCIe 最大 Gen3 且宽度 x16 / ReBAR BAR1 8192 / Gen3 任务 / RMPcieLinkSpeed 0x5 / **算力检查实测**（FP32≥7.0、FP16≥13、Tensor≥40、显存≥330）/ **PCIe 速度检测实测**（H2D/D2H ≥9 GB/s = Gen3 x16）；末尾 `==== 结论 ====` 行 `全绿 -- 算力满血 + PCIe Gen3 x16 + ReBAR 8 GiB`（只选 4 没开 ReBAR 时为 `…（ReBAR 未开，属可选功能）`） |
| 状态命令行 | `40HXInstaller.exe -status -lang zh` | `GPU ... PCIe Gen3 x16 (max Gen3)` + `unlocked=true` |
| ReBAR（选了 1 / 2） | `解锁状态检查.bat` | BAR1 从 64 MiB 变为 8192 MiB（检查里显示绿色）；应同时保持 PCIe Gen3 x16 |
| 开核 +2 SM / RT core（v317 EFI） | ESP `\EFI\40HX\LOGS\` 最新日志（或 `收集EFI日志.cmd`） | `GEN3_SHADOWS … ttu=1 ss_or=0 tpc_unlk=1 sms=36`、`DISPLAY_PROBE ran=true`；`sms=34` = 该芯片 TPC 缺陷，保持 34 SM；Windows `dxdiag` Feature Levels 含 `12_2` 即 RT 生效 |

> 选项 1/2 部署/启用的也是**v317 EFI**（与旧手动合并部署同款），ReBAR 仍是**实验性**功能，需要平台支持；失败会回滚为 64 MiB，不会影响算力和 Gen3。
> 旧版选项 4 / 旧链脚本是旧完整 C 版 ReBAR EFI 的链式回退（见上），仅旧 v3.0.0 EFI 用，v317 上会被拒绝；已知会让最大链路退回 Gen2。
> 退回 ReBAR：选项 1/2 可在 `一键解锁40HX.bat` 里选 `u`；旧链用 `恢复Gen3原引导.cmd`（菜单选 `u` 也会先回滚旧链）。
> 合并 EFI 回退用 `恢复合并前EFI.cmd`；这些退回都不会移除算力/Gen3。

---

## 文件说明

```
一键解锁40HX.bat              唯一入口：提权、传参、体检、菜单（1/2/3/4/5/r/u/x）
解锁状态检查.bat              只读状态检查：算力解锁 / PCIe Gen3 / ReBAR / 实测 算力 + PCIe 带宽
                              （绿=解锁成功项，红=未解锁未达标项，黄=未开启未实测项；末尾「结论」）
一键修复Gen3.cmd              只修复 Windows 侧 Gen3 设置（RMPcieLinkSpeed + 登录任务）
一键卸载.cmd                  先回滚旧 ReBAR 链 / 合并 EFI，再用 40HXInstaller -uninstall 并清理旧 Gen2 遗留
启用合并Gen3-ReBAR.cmd        旧手动入口：部署 v317 合并 EFI（已不在菜单；先回滚旧链/备份，校验哈希）
启用旧ReBAR-Gen3.cmd          旧手动入口：启用旧 ReBAR + Gen3 链（已不在菜单；仅旧 v3.0.0 EFI；v317 会拒绝）
生成显示VBIOS.cmd              用用户原版 40HX VBIOS 生成 V19（支持 327KB 镜像或 1MB 整颗备份；也支持 v17/v16）
官方驱动收尾.cmd              官方驱动装好后一键收尾：Gen3 + 显示输出解锁（自动生成/迁移 V19）
显示补丁迁移.cmd              把用户 V17/V19 VBIOS + 16 个 RM 键迁到当前 40HX 显示类键（备份/校验）
恢复合并前EFI.cmd             恢复部署合并 EFI 之前的 v3 EFI
恢复Gen3原引导.cmd            回滚旧 ReBAR 链（不卸载 v3/算力/Gen3）
收集EFI日志.cmd               收 ESP 上的 v3/合并 EFI 日志与配置（只读，出 zip）
MBR转GPT.cmd                  MBR 系统盘转 GPT（mbr2gpt 官方工具的安全包装）
scripts\
   一键解锁40HX.ps1          主实现：体检、菜单、v3 安装/修复/DEVID/撤销；旧链/手动合并由独立脚本处理
   解锁状态检查.ps1          只读状态检查实现
   生成显示VBIOS.ps1         PowerShell 移植的 VBIOS 生成实现（MIT；见 payload\vbios\LICENSE）
   显示补丁迁移.ps1          显示覆盖迁移实现
   启用合并Gen3-ReBAR.ps1    旧手动入口实现
   启用旧ReBAR-Gen3.ps1      旧 ReBAR 链实现
   收集EFI日志.ps1           收 ESP 日志实现
   MBR转GPT.ps1              MBR→GPT 转换实现
README.md / 排查指引.md        说明 / 按现象与退出码排查（Gen3 版）
payload\gen3\                  v3.1.5：40HXInstaller.exe / EFI / 文档与工具 / SHA256SUMS（Check/Uninstaller 已移除）
payload\gen3-custom\            v317 自定义 EFI（40HXUNLK.EFI，513,024 B，sha256 eb73d5dd…；Gen3 + ReBAR + RT core + +2 SM + 7-Gate + DEVID + port_tls）+ 改后源码 + copy_efi_verified.ps1
payload\EFI\40HXUNLK-REBAR-CHAIN.EFI  旧 ReBAR EFI 的链式改写版（仅旧版选项 4/独立旧链回退用）
```

> 旧 Gen2 的 `Install-40HXUnlock.ps1`、`工具-测试与修复\`、`归档-旧版本\`、`文档\`、`GSP体检.cmd`、`一键诊断.cmd`、
> `payload\drivers\`、`payload\windows\` 等已移到仓库 `archive/移出一键包-20261224/`（本包不再携带）。
> 旧方案的完整包在 `archive/oneclick-旧Gen2-20261219a/`。

---

## 卸载

双击 `一键卸载.cmd` → 先确认 → UAC。它会先自动回滚旧 ReBAR 链（旧版选项 4 / 独立脚本，如果启用），
再调用 `payload\gen3\40HXInstaller.exe -uninstall -y -lang zh`（上游内置卸载，调用同一套 hxcore 清理实现），并清理旧的 `CMP40HX Gen2 PostBind` /
`40HX PCIe Gen2 Bring-up` 任务和旧 Gen2 ReBAR 启动项。卸载后建议重启一次。
如果手动部署过合并 EFI（旧版选项 5 / 独立脚本），建议先用 `恢复合并前EFI.cmd` 恢复原 v3 EFI，再卸载。
**卸载流程会删除 `\EFI\40HX\DEVID.CFG`**：官方驱动 + DEVID 模式下，卸载后下次开机设备回到 1F0B，
官方驱动不再绑定；需重装 1F0B 驱动，且显示覆盖要从 1F07 类键迁回（`显示补丁迁移.cmd`）。

> 旧 Gen2 的静态文件（例如 ESP 上的 `\EFI\40HX\40HXUNLK-REBAR.EFI` 和 `\EFI\40HX\drv`）可能仍留在磁盘上；
> 新入口已不再有启动项指向它们，也不加载它们，属无害残留。需要彻底清盘时请自行删除。

如果只想关掉 ReBAR 但保留算力和 Gen3：双击 `一键解锁40HX.bat` 选 `u`（旧链如存在会先被回滚到原生 Windows 启动）。v317 EFI 会继续保留，只是 ReBAR 策略被关。

---

## 常见问题

**Secure Boot 开着**

v3 EFI 没有签名，固件不会执行它，所以必须先在 BIOS 里关闭 Secure Boot（老华硕选 `Other OS`）。

**Gen3 任务已注册，但还是 Gen2/Gen1**

1. 确认已经**完全关机**再开机（不是重启）；
2. 登录后等待至少 15 秒，任务要等 `nvlddmkm` 就绪；
3. 检查 BIOS：该 x16 槽 PCIe 速率不要锁 Gen1，Above 4G 建议开，CSM/Fast Boot 关闭；
4. 运行 `40HXInstaller.exe -gen3-status -lang zh` 看 RM 报的当前/最大链路；
5. 如果最大链路都不是 Gen3，说明这次开机没有执行 v3 EFI：检查启动顺序里的 `40HX Unlock`、
   Secure Boot、CSM，以及是否真的冷启动了；
6. **部分微星主板固件不显示/不执行自定义 UEFI 启动项**（`{fwbootmgr} displayorder` 每次被重写回 `{bootmgr}`）：
   在管理员命令行执行 `bcdedit /set {bootmgr} path \EFI\40HX\40HXUNLK.EFI`，让固件只认的 Windows Boot Manager 入口
   直接加载 40HX EFI（它跑完自己 chainload `\EFI\Microsoft\Boot\bootmgfw.efi` 进 Windows）。
   回滚：`bcdedit /set {bootmgr} path \EFI\Microsoft\Boot\bootmgfw.efi`。实测板：MSI Z370-A PRO（BIOS 2.D3）。
   当前 v317 包能识别这种启动链：BootOrder 第一项路径为 `40HXUNLK.EFI`（Windows Boot Manager）即视为主链，不再要求单独的 `40HX Unlock` 项；Windows 更新/BCD 重置后需重设该 path。
7. 仍不行时，在管理员命令行运行：

```bat
payload\gen3\40HXInstaller.exe -gen3-enable -lang zh -efi payload\gen3-custom\40HXUNLK.EFI
payload\gen3\40HXInstaller.exe -gen3 -lang zh
```

然后看 `解锁状态检查.bat`。`-gen3-enable` 会校验 ESP 上双路径 EFI 与 `-efi` 一致（v3.1.5）；旧部署（仍为 v3.0.0/旧合并 EFI）请先按当前模式选 1/4（原生）或 2/5（官方）重装 v317，不要只跑这条命令。`-gen3-enable` 不会改 EFI。

**设备管理器代码 43 / 开机黑屏一阵**

设备管理器 → 显示适配器 → 右键 `CMP 40HX` → **禁用设备** → 停 3~5 秒 → **启用设备**（实测有效），
然后**完全关机再开机**，再跑 `解锁状态检查.bat` 复核。其它状态码含义见 `排查指引.md` §4。

**算力没解锁 / 实测算力偏低**

双击 `解锁状态检查.bat`：红色「算力解锁」或红色「算力检查（实测）」都表示没满血。v3 EFI 每次开机都会重写 `SS0/SS1`；
如果 EFI 没执行算力就不会解锁 —— 按上面的启动顺序 / Secure Boot / 微星 `{bootmgr} path` 方案 / **完全关机**检查。

**ReBAR 没到 8192 MiB**

先确认 BIOS：`Above 4G memory/Crypto Currency mining` 与 **`Re-Size BAR Support` 都开了**（见「前提」与 2026-12-24 更新）——
只开 Above 4G 时微星 Z370 这类板子只给约 2 GiB 的 64 位 MMIO 窗口，EFI 会自证失败并回滚（BAR1 仍 64 MiB，日志 `RESULT ApertureRejected/NoWindow`）。
其次：
v317 已把 ReBAR 放到 Gen3 XVE 策略后、PLM gate 关闭前执行；在当前包中请用选项 **1** 或 **2**
（v3.1.5 `-rebar`）启用，或旧手动合并脚本重部署同一 v317 EFI。若仍失败，检查 BIOS Above 4G Decoding、
`Re-Size BAR Support`、CSM 是否关闭、有没有空闲的 64 位 MMIO 窗口。
仍失败时运行 `收集EFI日志.cmd`，合并 EFI 的日志里会有 ReBAR 的 BEGIN/RESULT 和具体失败原因。
不要用旧 `试跑REBAR.cmd` 或 `验证REBAR.ps1` 去测试新 v3 Gen3 方案——它们是旧 Gen2/ReBAR 架构；
旧链脚本已经封装好链式流程（已不在菜单），但会让最大链路回到 Gen2，只作为回退。

---

## 来源与许可

- **Gen3 安装器 / EFI / ReBAR**：`CMP40HX-Windows-v3.1.5`（Cyridd/cmpunlocker fork；MIT 源码，
  见 `payload\gen3\README.md`、`payload\gen3\FORK_CHANGES.md` 与 `THIRD_PARTY.md`）。包内为原样复制的 v3.1.5 二进制。
- **v317 单 EFI**：`payload\gen3-custom\40HXUNLK.EFI` 由 v3.0.0 Rust 源码重新编译，修改了
  `app/src/gen3.rs`、`app/src/unlock.rs`、`core/src/gen3.rs`、`core/src/rebar.rs`、`app/src/rebar.rs`、
  `core/src/pci.rs`、`core/src/gen2.rs`、`app/src/policy.rs` 等：ReBAR 在 Gen3 XVE 策略后、PLM gate 关闭前执行；
  合并 v3.1.5 的 +2 SM / RT core / DEVID、cat3399/cmp40hx-display-unlock（MIT）的 7-Gate 显示补丁，
  并加入 `1F06/1F07` 身份校验的 port_tls 修复；源码为 MIT，见 `THIRD_PARTY.md` 与 `payload\gen3-custom\source\README.txt`。
- **显示 VBIOS 生成**：`scripts\生成显示VBIOS.ps1` 是 `cat3399/cmp40hx-display-unlock` 的 `poc/vbios/patch_vbios.py` 的 PowerShell 移植（MIT；原脚本 Copyright (c) 2026 cat3399 and contributors，移植 Copyright (c) 2026 nie2100）；MIT 全文见 `payload\vbios\LICENSE`。本包不分发原版或成品 VBIOS。
- **旧 Gen2 方案与早期 OnlyEFI**：`PZH1gdmu/CMP40HX-Unlock`、`BardKing-CN/CMP40HX-Unlock-OnlyEFI`
  （MIT；历史保留，新入口不再使用）。
- **旧 ReBAR 链**：`payload\EFI\40HXUNLK-REBAR-CHAIN.EFI` 由旧
  `40HXUNLK-REBAR.EFI` 派生（MIT；只做了文件名等长替换），`scripts\启用旧ReBAR-Gen3.ps1` 是链式切换工具。
- 本包自己的菜单/体检/备份/日志/清理脚本：见 `LICENSE` 与 `THIRD_PARTY.md`。

---

## 版本记录

- **2026-12-22**：用 v3.0.0 的 Gen3 方案替换 Gen2；保留算力/ReBAR 功能与菜单；新增
  `一键修复Gen3.cmd`；更新 `解锁状态检查.bat` 与 `一键卸载.cmd`；旧 Gen2 入口/文档归档。
- **2026-12-22 晚**：新增选项 4 / `启用旧ReBAR-Gen3.cmd`：保留 v3 Gen3，同时把旧的
  C 版 ReBAR EFI 接在 v3 后面（`v3 Gen3 -> 旧 ReBAR -> bootwin1.efi -> Windows`），
  以解决本机 v3 自带 ReBAR 不生效的问题；新增 Windows Direct 备用启动项和
  `恢复Gen3原引导.cmd`。安装/卸载入口已同步更新。
- **2026-12-22 深夜**：新增选项 5 / `启用合并Gen3-ReBAR.cmd`：重新编译 v3.0.0 Rust EFI，
  把 ReBAR 放进 Gen3 XVE 策略后、PLM gate 关闭前的窗口，生成单 EFI
  `payload\gen3-custom\40HXUNLK.EFI`；新增 `恢复合并前EFI.cmd`、`收集EFI日志.cmd`；
  选项 4 保留为回退（已知会让最大链路回到 Gen2）。
- **2026-12-22 15:45**：定位官方 v3.0.0 的 ReBAR 在 Gen3 的 PLM gate 关闭之后才执行，导致 XVE 配置
  写入失败；选项 2 现在安装 v3 后自动部署合并 EFI；修复旧 ReBAR 链回滚未加载 `FwVarChain` 导致的
  `找不到类型 [FwVarChain]`；合并部署显式设置 `40HX Unlock` 的 ReBAR loadoptions 并回读校验。
- **2026-12-24**：第二台实机（MSI Z370-A PRO，BIOS 2.D3 dsanke，Xeon E-2186G，驱动 621.72，VBIOS .04）验证
  **算力 + PCIe Gen3 x16 + ReBAR 8 GiB 三全**：EFI 日志 `CMPUNLOCKER-REBAR: RESULT Active BAR1=0000000400000000 …
  attempt=0`、`CMPUNLOCKER-GEN3: RESULT Ok(())`、`SS0=88888888`；`40HXInstaller -status` 读到
  `PCIe Gen3 x16 (max Gen3) | BAR1 8192 MiB | dp4a=24.7 TOPS WMMA_FP16=50.0 TFLOPS unlocked=true`。
  同轮更正/补充：① BIOS 必须同时开 `Above 4G` 与 `Re-Size BAR Support`（只开前者窗口 ~2 GiB 放不下 8 GiB）；
  ② 微星固件不认自定义启动项时用 `bcdedit /set {bootmgr} path` 方案；③ `解锁状态检查.bat` 结尾新增「结论」行 +
  体检增加 Re-Size BAR / 启动项提示；④ 文档新增 `Gen3+ReBAR-实机验证-20261224.md`（现归档于仓库 `archive/移出一键包-20261224/文档/`）。
- **2026-12-22 16:25**：首次冷启动日志显示合并 EFI 已执行 ReBAR，但在 `0xA00000000`（40 GiB）
  做 VRAM 校验时读回全 FF（`ApertureRejected`）。这是 v3.0.0 的 memory-map-top 选址在 X99
  布局上的缺陷。合并 EFI 现在保留老路径后增加 down-search 回退（当前桥窗口基址 − 4 GiB − need，
  8 GiB 对齐向下逐块重试，每个候选都实际读 VRAM 校验）；新 sha256 `e80d4e9f…`。
- **2026-12-24 晚（精简 + 重写状态检查）**：包根清理 —— `GSP体检.cmd`、`一键诊断.cmd`、`工具-测试与修复\`、`归档-旧版本\`、
  `Install-40HXUnlock.ps1`、`文档\`、`payload\drivers\`、`payload\windows\`、旧 `payload\EFI` 两个旧 EFI 全部移出到仓库
  `archive/移出一键包-20261224/`；`copy_efi_verified.ps1` 移到 `payload\gen3-custom\`。
  `状态自检.bat` 重写并改名 **`解锁状态检查.bat` / `scripts\解锁状态检查.ps1`**：
  - 彩色输出：绿 = 解锁成功项 / 红 = 未解锁未达标项 / 黄 = 未开启未实测项；末尾一行「结论」；
  - 恢复**算力检查（实测）**（CUDA：FP32/FP16/Tensor/显存带宽，判据 FP32≥7.0、FP16≥13、Tensor≥40、显存≥330）
    与 **PCIe 速度检测（实测）**（H2D/D2H 实测带宽：≥9 GB/s = Gen3 x16 达标；Gen2 约 5.7–6.2、Gen1 约 3.5）；
    实测本机 Gen3 x16：FP32 8.47 TFLOPS / FP16 15.57 / Tensor 67.8 / 显存 382.5 GB/s，H2D 11.9 / D2H 12.7 GB/s；
  - 退出码：0 全绿 / 2 有红色项 / 3 核心通过但实测未完成（缺 csc.exe 等）。
  安装流程不再检查/不再写 GSP（`Ensure-GspEnabled` 已移除；GSP 开关保持驱动默认 —— Z370 实测 `EnableGpuFirmware=0` 也能三全）。
- **2026-12-25**：`payload\gen3-custom\40HXUNLK.EFI` 升级为 **7-Gate 显示 + v3.1.5 的 +2 SM / RT core 合并版**
  （sha256 `2fb5a8a3…`，510,464 B；旧版 `e80d4e9f…` 移入 `archive/移出一键包-20261225/`）。本机 ASUS CMP 40HX
  （`10DE:1F0B`、VBIOS `90.06.67.00.04`、驱动 621.72）实测：`GEN3_SHADOWS … ttu=1 ss_or=0 tpc_unlk=1 sms=36`，
  CUDA 读到 36 SM、`dxdiag` Feature Levels `12_2`、Gen3 任务 SUCCESS、ReBAR Active。
- **2026-12-25b**：升级 `payload\gen3\` 到 v3.1.5；`payload\gen3-custom\` 换为 v317（sha256 `eb73d5dd…`，513,024 B：
  v3.1.5 + 7-Gate + ReBAR + port_tls 修复）；主脚本把安装/修复命令统一显式传 `-efi` 到 v317，新增选项 6/7
  （官方驱动 + DEVID 换 ID），识别 `1F06/1F07`；选项 1/2 不再回退到 v3.0.0 EFI，选项 2/7 用 v3.1.5 `-rebar`；
  新增 `显示补丁迁移.cmd/.ps1`；`解锁状态检查` 支持 1F06/1F07 并检测 GPU 占用等待 20 秒；清除旧链在 v317 上的误用。
  本机实测：官方 621.14 + 1F07 + V19 显示覆盖；Gen3 x16、BAR1 8192 MiB、36 SM。
- **2026-12-25k**：新增 PowerShell 移植的 `生成显示VBIOS.ps1` / 入口 `生成显示VBIOS.cmd`：用用户自己的原版 40HX VBIOS（327KB 镜像或 1MB 整颗备份，自动取 0x28600 起 327168 字节）生成 V19/V17/V16；新增 `官方驱动收尾.cmd` 把官方驱动装好后的 Gen3 + 显示输出解锁合并为一步；`显示补丁迁移` 直接接受原版 VBIOS 时自动生成 V19，检测到 `显示覆盖-V19.rom` 会默认使用；2/5 官方流程缩为准备 + 6 步。上游 MIT 许可与移植署名见 `payload\vbios\LICENSE`、`LICENSE`、`THIRD_PARTY.md`。安装逻辑、菜单编号、EFI、Installer 未变。
- **2026-12-25j**：H1 标题改为“DP/DVI显示输出解锁”；2/5 流程用词按用户口径统一（重跑一键解锁选 3；需要解锁 DP、DVI 输出口运行 显示补丁迁移.cmd）；补 J5 DVI 口实际输出 HDMI 2.0 信号、需 DVI→HDMI 转接头；不修改安装逻辑、菜单编号、EFI 或 Installer。
- **2026-12-25i**：README 顶部新增官方驱动 2/5 完整流程摘要；一键解锁脚本在选择 2/5 前、安装后和 `下一步-重启后看这里.txt` 中输出准备 + 8 步指引。安装逻辑、菜单编号、EFI 与 Installer 未变。
- **2026-12-25h**：文档标题补充 J5/J1 显示输出解锁（7-Gate 显示探针；需 V17/V19 Windows 侧覆盖）；不修改脚本、菜单、EFI 或 Installer。
- **2026-12-25g**：文档更正——RT core 数量 = 有效 SM 数（`sms=36` → 36 个，`sms=34` → 34 个）；不修改脚本、菜单、EFI 或 Installer。
- **2026-12-25f**：发布包移除 `40HXCheck.exe` 与 `40HXUninstaller.exe`；自检改用 `解锁状态检查.bat`，卸载改用 `一键卸载.cmd` / 主脚本 `-Choice uninstall` 调用 `40HXInstaller.exe -uninstall`；6 个根目录 `.ps1` 移入 `scripts\`，`.bat`/`.cmd` 入口仍在根目录；恢复 `MBR转GPT.cmd` / `scripts\MBR转GPT.ps1`（MBR 系统盘先转 GPT）；体检新增系统盘 MBR/GPT 检测，MBR 时阻塞安装并给出转换指引/风险提示；清理未使用的 GSP 残留字段与 DEVID 提示行的参数拼接错误。安装菜单、EFI 与 Installer 未变；zip 约 3.9 MB。
- **2026-12-25e**：更正 J1 显示说明——J1 原生 DP 直连 4K60（594 MHz）已验证；当前实时拓扑为 J1→HD TO USB DP 4K60 + J5→TCL HDMI 4K60。菜单、脚本、工具与 v317 EFI 与 d 相同。
- **2026-12-25d**：安装菜单精简为 5 项（1 原生+ReBAR、2 DEVID+ReBAR、3 只修 Gen3、4 原生无 ReBAR、5 DEVID 无 ReBAR）；安装选项会分别显式调用 `-nodevid-swap`/`-devid-swap`；2/5 换 ID 后按上游要求先用 DDU 卸旧驱动再装官方驱动；当前为 1F07 官方模式时切回原生会提示“无正向收益”并要求确认；旧 ReBAR 链/手动合并 EFI 移出菜单但仍保留独立 `.cmd`。
- **2026-12-25c**：更正 J1 DP 说明——本机实测 V19/7-Gate + v317 + 官方 621.14 下 J1 DP 支持热插拔（拔掉再插上系统可识别）；v20261225b 的“不支持热插拔 / 必须开机时插线”表述有误。工具/EFI 载荷与 b 相同。

> 版本记录中的选项编号为当时版本；当前编号以页面顶部最新版本为准。
