# CMP 40HX 一键解锁（算力 + PCIe Gen3 x16 + ReBAR 8 GiB + RT core + +2 SM + DP/DVI显示输出解锁 + 官方驱动 DEVID）

> **三步**：解压 → 双击 `一键解锁40HX.bat`（先只读体检，再让你选）→ **完全关机**再开机
> → 登录后等约 15 秒 → 双击 `解锁状态检查.bat` 看结论（绿=解锁成功 / 红=未解锁未达标 / 黄=未开启未实测）。

> **v3.2.0 迁移说明**：本版核心载荷已换成上游 CMP40HX-Windows **v3.2.0（#51 更新构建）**；自定义 v317 EFI 已退役。显示输出改为上游 opt-in（`DISPLAY.CFG` + `-display-enable`，会关闭 GSP），需要显示时运行 `官方驱动收尾.cmd`。**2026-12-26 已在 ASUS CMP 40HX（1F07、官方 621.47）实机复验**：算力、Gen3 x16、ReBAR 8 GiB、DEVID 结果（保持 1F07）与 J1 DP 出图/热插拔、J5 DVI 输出均通过；完整 1F0B→1F07 换 ID 本轮未重走。旧版 v317 启用过显示输出的机器，驱动类键会留有 `vbios`（及旧 RM 键）且没有 v3.2.0 备份；v3.2.0 不能直接覆盖，必须先 DDU 重装当前 NVIDIA 驱动并**完全关机再开机**（否则显示启用会被拒，Gen3 也可能出现 `0x56` / max Gen2）；体检会提示“旧版显示配置”。

## 官方驱动 + DEVID（选项 2/5）——先看这里

> **想换官方 NVIDIA 驱动，就选 2（带 ReBAR）或 5（不带 ReBAR）。** 这是很多人最终会选的路线，也是步骤最多的一条；建议先按下面顺序操作。完整细节和故障排查见 [官方驱动 + DEVID 换 ID（选项 2/5）](#官方驱动--devid-换-id选项-25)。
>
> **准备**：显示器先接主板核显/备用输出；准备 DDU 和官方 NVIDIA 驱动（621.01+；上游验证 621.01，本机迁移前 621.14、v3.2.0 复验 621.47）；需要解锁 DP、DVI 输出口的，不用先手动备份 VBIOS：收尾会通过 NvAPI 自动读取当前运行 VBIOS 并生成 V19（读取失败才用你提供的原版 327KB/1MB，或包根已有的 `显示覆盖-V19.rom`）。
>
> 1. 双击 `一键解锁40HX.bat`，选 **2**（带 ReBAR）或 **5**（不带 ReBAR），按提示输入 `DEVID`。脚本写 v3.2.0 EFI、Gen3 策略和 `DEVID.CFG=1`（选 2 还写 `REBAR.CFG=1`）。
> 2. **完全关机再开机**（不是“重启”）。EFI 把 PCI ID 换成 `1F07`（36 SM）或 `1F06`（34 SM）；进 Windows 后 40HX 会变成“3D 视频控制器”/状态码 28，这是正常现象。
> 3. 用 **DDU** 完全卸载旧 NVIDIA/魔改驱动（不要覆盖安装）。
> 4. 安装官方 NVIDIA 驱动；设备名应变成 **RTX 2070** / **RTX 2060 SUPER**、状态码 0。不要再用 1F0B 魔改驱动。
> 5. 运行 **`官方驱动收尾.cmd`**：自动给新的 `1F07/1F06` 类键修复 Gen3，并生成 V19、调用上游 `-display-enable-swap` 启用显示输出（会关闭 GSP；NvAPI 读取失败时才用你的原版 VBIOS；包根已有 `显示覆盖-V19.rom` 时直接使用）。不接显示器的，只运行 `一键修复Gen3.cmd`。
> 6. **完全关机再开机**；登录后等约 15 秒，双击 `解锁状态检查.bat`。选 2 的确认 BAR1 = 8192 MiB；选 5 不启用 ReBAR；J1 DP 出图/热插拔与 J5 DVI 输出均已在 v3.2.0 验证正常。
>
> **DVI 口注意**：J5 DVI 口解锁后实际输出的是 HDMI 2.0 信号；接 HDMI 显示器需要 DVI→HDMI 转接头才能正常使用；J1 是 DP 输出。
>
> 若体检已显示换 ID 成功且官方驱动状态码 0，可跳过第 3-4 步，直接运行 **`官方驱动收尾.cmd`**（第 5 步）；但若此前用旧版启用了 V19 显示（类键含 `vbios`），不能跳过：v3.2.0 不能覆盖旧显示键，需先 DDU 重装当前驱动。同一台机器还有真正的 RTX 2070/2060 SUPER 时不要用 DEVID 模式。

---

## 下载 / 安装

本包已经包含 v3 工具（`payload\gen3\`），不需要另外下载：

```
payload\gen3\40HXInstaller.exe     v3.2.0（#51 更新构建）安装器（Fuse/Gen3/DEVID/显示/登录任务）
payload\gen3\files\40HXUNLK.EFI    v3.2.0 上游 EFI（sha256 f2fb02a6…，513,024 B）
```

校验值见 `payload\gen3\SHA256SUMS.txt`；主脚本每次安装前都会校验工具和固件哈希。

> 注意：上游安装器内置的英文成功总结/日志仍可能提示运行 `40HXCheck.exe`；本包已移除该程序，自检请用 `解锁状态检查.bat`。

---

## 前提

| 项 | 要求 |
|---|---|
| 系统 | 真机 Windows，UEFI + GPT；**系统盘若为 MBR，先用根目录 `MBR转GPT.cmd` 转 GPT**（见下） |
| Secure Boot | **必须关闭**（v3 EFI 未签名；开着会静默不执行） |
| BIOS | **`Above 4G memory/Crypto Currency mining`（= Above 4G Decoding）= Enabled**；**要 ReBAR 还要 `Re-Size BAR Support` = Enabled**（没有这项就只开 Above 4G）；CSM / Fast Boot 建议 Disabled；x16 槽 PCIe 速率设 Auto |
| BitLocker | 关闭或暂停（改 ESP/启动项时避免恢复密钥） |
| 显卡 | CMP 40HX。原生模式：`10DE:1F0B` + 1F0B 魔改驱动（迁移前 621.72 验证）；官方模式（选项 2/5）：换 ID 成 `10DE:1F07`/`1F06` + 官方 NVIDIA 驱动 621.01+（迁移前本机 621.14、v3.2.0 复验 621.47）；换 ID 冷启动后先用 DDU 完全卸载旧 NVIDIA/魔改驱动，再装官方驱动 |
| 显示（官方模式） | 换 ID 前先把显示器接主板核显/备用输出；换 ID 后装官方驱动前 40HX 是状态码 28，不能出图。需要 DP/DVI 输出口的，装完官方驱动后运行 `官方驱动收尾.cmd`（生成 V19 + 上游 `-display-enable`/`-display-enable-swap`；会关闭 GSP）；若此前用旧版启用过显示（类键含 `vbios`），先 DDU/重装当前驱动 |
| GSP | 安装/Gen3 不强制改 GSP（`EnableGpuFirmware=1/0` 都可用）；**启用显示输出会按上游要求关闭 GSP** |
| 快速启动 | 安装时会自动关闭 |
| 安全软件 | 允许写 ESP/固件启动项；厂商安装器需要管理员。如被拦截，把本包目录、`payload\gen3`、`C:\ProgramData\CMP40HXGen3` 加进信任区 |

> **MBR 系统盘怎么办？** 当前解锁要求系统盘 GPT + UEFI 引导。**一键脚本体检会检测系统盘分区样式；发现 MBR 会阻塞安装，并在体检末尾显示 `MBR转GPT.cmd` 的使用指引和风险提示。** MBR 盘用根目录 **`MBR转GPT.cmd`**（封装微软官方 `mbr2gpt`）：先预检 + `/validate`，校验不过不改盘；转换完成后重启进 BIOS，把引导模式从 Legacy/CSM 改成 UEFI、Secure Boot 保持关闭，能进 Windows 后再跑 `一键解锁40HX.bat`。转换通常保留数据，但仍有风险：**先备份重要数据，暂停/关闭 BitLocker**；系统盘 >3 个分区或 C: 空间不足时工具会在预检拒绝，别强行转换。

> BIOS 里没有 Above 4G Decoding 的主板可以跳过该项；但 ReBAR 8 GiB 需要它。**微星 Z370-A PRO + BIOS 2.D3 实测：
> 只开 Above 4G 时 64 位 MMIO 窗口只有约 2 GiB（`0x2F90000000..0x3000000000`），放不下 8 GiB BAR1（还要求 8 GiB 对齐）；
> 把 `Re-Size BAR Support` 也设 Enabled 之后窗口才够大（EFI 首次选址 `0x400000000`，`attempt=0` 直接 Active）。**
> 第一次开机时 EFI 会自证，失败会整体回滚，系统照常启动，只是 ReBAR 没开。
>
> Gen3 / ReBAR 都是易失的硬件行为，依赖平台、BIOS 和 NVIDIA 驱动。v3.2.0 上游只在特定显卡/平台/驱动
> （文档记录为 NVIDIA 621.01）做过完整验证；本包另在迁移前实测官方 621.14 + DEVID 1F07 与 1F0B 621.72；2026-12-26 又以 v3.2.0 #51 复验官方 621.47 + 1F07（DDU + 完全冷启动）；本包不能保证所有主板/驱动组合都成功。若失败，请保留
> `logs\Gen3-*.log` 和 `%LOCALAPPDATA%\40HXUnlock\logs\` 里的官方日志。

---

## v3 安装器会改哪些引导项

选项 1/2/4/5 会调用 `40HXInstaller.exe -y -efi payload\gen3\files\40HXUNLK.EFI`，它通常会：

- 写 `\EFI\40HX\40HXUNLK.EFI`，并按 v3 的 dual-path 方式更新 `\EFI\Boot\bootx64.efi` 兜底（原文件备份为
  `bootx64.efi.40hx.bak`；主脚本的内置卸载会处理）；
- 创建/更新固件启动项 `40HX Unlock`，并把它放到第一位（本包脚本随后核对并修正 BootOrder）；
- 注册登录任务 `40HX PCIe Gen3 Bring-up`（SYSTEM，登录后约 15 秒运行）；
- 写入 `RMPcieLinkSpeed=0x5`，并关闭快速启动（v3.2.0 不再写 `GEN3.CFG`；统一 Fuse 阶段默认执行）；
- 清理旧的 Gen2 任务/驱动残留。
- 选项 1/2 随后调用 `-rebar`；选项 4/5 调用 `-norebar`。选项 2/5 再调用 `-devid-swap` 写 `DEVID.CFG`，选项 1/4 再调用 `-nodevid-swap` 关闭 DEVID。
- 显示输出默认不启用（v3.2.0 改为 opt-in）；需要时运行 `官方驱动收尾.cmd`（生成 V19 并调用上游 `-display-enable`/`-display-enable-swap`；会关闭 GSP）。

> **为什么仍保留 `40HXInstaller.exe`？** `40HXUNLK.EFI` 只是开机阶段执行的 v3.2.0 EFI；Windows 侧写 ESP、备份/更新 `bootx64.efi`、注册并置首固件启动项、注册 Gen3 登录任务、写 `RMPcieLinkSpeed`、切换 `DEVID.CFG`/`REBAR.CFG`/`DISPLAY.CFG`、关闭快速启动，以及内置 `-uninstall`，都由这个安装引擎完成。要彻底移除它，就得重写 ESP/启动项/计划任务/注册表/RM IOCTL/卸载逻辑，工作量和风险都大；本版只移除了独立的 Check/Uninstaller exe。

> v3.2.0 的 `-rebar`/`-gen3-enable`/`-devid-swap` 会校验 EFI 必须是当前安装的 v3.2.0；因此本包所有安装/修复命令都显式传
> `-efi payload\gen3\files\40HXUNLK.EFI`。手动直接运行安装器时也必须带 `-efi`，否则会以为 40HXUNLK.EFI 不匹配而拒绝。
> v3.2.0 已内置 ReBAR 策略，不需要旧 v3.0.0 的合并部署脚本；旧手动合并脚本已移除。

本包脚本另外会删除旧的 `40HX Unlock + ReBAR` / `40HX REBAR TEST` 固件启动项（避免误进旧 EFI），
并把旧 Gen2 的 `CMP40HX Gen2 PostBind` 等任务清掉。具体以安装器自己的日志为准。

## 用法

双击 `一键解锁40HX.bat`。脚本先做只读体检，然后让你选：

| 选项 | 做什么 |
|---|---|
| **1** | **原生 1F0B + ReBAR 8 GiB**（需已装 1F0B 魔改驱动）：解锁算力 + Gen3 + RT/光追（DX12 Feature Level 12_2）+ +2 SM；显示输出需另跑 `官方驱动收尾.cmd`（会关闭 GSP）（`-rebar`） |
| **2** | **DEVID 换 ID（官方驱动）+ ReBAR 8 GiB**：先接核显/备用输出 → 冷启动换 ID → **DDU 卸载旧驱动** → 装官方驱动 → 官方驱动收尾 |
| **3** | 只修复 Gen3 的 Windows 侧设置（`RMPcieLinkSpeed=0x5` + 登录任务）；**要求 ESP 上是 v3.2.0 EFI**；不改 EFI/ID/ReBAR；官方驱动装好后必选一次 |
| **4** | **原生 1F0B，不启用 ReBAR**（需已装 1F0B 魔改驱动）：算力 + Gen3 + RT/光追 + +2 SM；显示输出需另跑 `官方驱动收尾.cmd`（会关闭 GSP） |
| **5** | **DEVID 换 ID（官方驱动），不启用 ReBAR**：流程同 2，但不启用 ReBAR |
| **r** | 只体检，什么都不改 |
| **u** | 撤销 ReBAR（保留算力和 Gen3；旧链如存在会先回滚） |
| **x** | 先去 BIOS 改设置，本次什么都不改 |

> 1/4 会写 `DEVID.CFG=0`（`-nodevid-swap`）。当前若是 1F07 官方模式，脚本会提示“切回 1F0B 没有正向收益”，并需输入 `NATIVE` 确认（非交互需 `-Force`）。
> 2/5 会写 `DEVID.CFG=1`（`-devid-swap`）。换 ID 冷启动后先用 DDU 卸载旧 NVIDIA/魔改驱动，再装官方驱动。
> 旧 ReBAR 链/合并 EFI 已退役（历史链回滚用 `恢复Gen3原引导.cmd`）；显示输出默认不启用，需要时运行 `官方驱动收尾.cmd`（会关闭 GSP）。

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
   算力/RT/+2 SM/Gen3 能力都在开机 Fuse 阶段完成。
2. 开机时若看到 `40HX Unlock` 跑码界面，属正常现象。
3. 进入 Windows 后**等待约 15 秒**，让 `40HX PCIe Gen3 Bring-up` 任务把链路切到 Gen3 x16。
4. 双击 `解锁状态检查.bat`（会自动请求 UAC 提权；只读；绿/红/黄 + 末尾「结论」）。

> 若选了 2/5（DEVID）：换 ID 冷启动后先用 **DDU 完全卸载旧 NVIDIA/魔改驱动**，再装官方 NVIDIA 驱动；不要直接覆盖安装。详细步骤见“官方驱动 + DEVID 换 ID”一节。

> 显示输出不随安装启用：需要显示时，装好驱动后运行 `官方驱动收尾.cmd`（V19 + 上游 `-display-enable`；会关闭 GSP），再完全关机一次。
> 显示已启用或检测到上游显示备份（`CMP40HXDisplayBackupV1`）时，标准安装（1/2/4/5）会在写 DEVID 策略前先自动 `-display-disable`；装完需要显示就再运行 `官方驱动收尾.cmd` 重新启用。
>
> 安装后执行 `RMPcieLinkSpeed=0x5` 和 `40HX PCIe Gen3 Bring-up` 是 v3 的 Windows 侧 Gen3 激活方式；
> 如果任务还没跑完，`nvidia-smi` 的 `pcie.link.gen.current` 可能仍显示 Gen1（省电降速），以 `解锁状态检查.bat`
> 读到的 Gen3 状态为准。

### 官方驱动 + DEVID 换 ID（选项 2/5）

适用：不再使用 1F0B 魔改驱动，改用官方 NVIDIA 驱动；保留 RT core + +2 SM；显示输出需单独启用（v3.2.0 opt-in，会关闭 GSP）。

**EFI 会做什么**：按有效 SM 数写 `FUSE_OPT_PCIE_DEVIDA/B`：健康芯片 36 SM → `1F07`（RTX 2070），缺陷 TPC
34 SM → `1F06`（RTX 2060 SUPER）；`DEVID.CFG=1` 才启用。上游 v3.2.0 已修复换 ID 后的端口发现（#47），
识别 `1F06/1F07` 并播种端口 TLS（`port_tls=true`）。

**开始前（必须）**

- **显示器接到主板核显或备用显示输出**；换 ID 后旧 1F0B 驱动不再绑定，40HX 在装官方驱动前会变成
  “3D 视频控制器”（状态码 28），不会出图/跑 CUDA。请有第二条控制/显示路径再操作。
- 已下载 **DDU** 和官方 NVIDIA 驱动（上游验证 621.01，迁移前本机 621.14、v3.2.0 复验 621.47），驱动应支持 RTX 2070/2060 SUPER。按上游流程，换 ID 冷启动后要先用 DDU 完全卸载旧 NVIDIA/魔改驱动，再装官方驱动。
- 需要解锁 DP/DVI 输出口的：不用先手动备份 VBIOS；装完官方驱动后运行 `官方驱动收尾.cmd`，它会通过 NvAPI 读取当前运行 VBIOS、生成 V19，并调用上游 `-display-enable-swap` 启用显示输出（会关闭 GSP；读取失败时才需要你的原版 40HX VBIOS，本包不内置成品 VBIOS）。启用前会校验 ESP 上的 EFI 必须是当前 v3.2.0。
  官方驱动模式**不能继续用绑在旧 1F0B 类键上的显示覆盖**，否则 40HX 无画面；换 ID 后需重新启用显示。
- 不要把官方模式装在有**真正的 RTX 2070/2060 SUPER** 的同一台机器上：`1F07/1F06` 与零售卡设备 ID 相同，
  主脚本按 ID 识别，可能读错设备/改错类键；显示迁移脚本会按 `SUBSYS_88041043` / `CC_0302` 过滤，但整机其它工具不保证。
- 物理显示器若接 J1 DP：**J1 DP 出图/热插拔与 J5 DVI 输出均已在 v3.2.0 验证正常（热插拔/J5 为现场确认）**；若换 ID 后首次无画面，先查输入源/DP 线，J5 DVI→HDMI 可备用（DVI 口输出 HDMI 2.0 信号，需 DVI→HDMI 转接头）。
- BitLocker 已关/暂停，Secure Boot 已关，确保能接受一次完全关机。

**步骤**

1. 双击 `一键解锁40HX.bat`，选 **2**（启用 ReBAR 8 GiB）或 **5**（不启用 ReBAR）。进入后会再要求输入 `DEVID`
   （交互窗口会要求输入 `DEVID`；只有直接调用 ps1 的 `-Choice 2/5 -Yes` 才是非交互，且必须同时给 `-Force`。批处理 `2 force` 仍会交互要求输入 `DEVID`）。
   脚本安装 v3.2.0 EFI，写 Gen3 策略/任务，并写 `\EFI\40HX\DEVID.CFG=1`（选项 2 还会写 `REBAR.CFG=1`）。
2. **完全关机再开机**（不是“重启”）。EFI 把 ID 换成 `1F07` 或 `1F06`；Windows 里设备可能显示为
   “3D 视频控制器”或状态码 28，这是正常现象。
3. **用 DDU 完全卸载旧 NVIDIA/魔改驱动**（上游流程；按 DDU 提示操作，必要时重启）。若体检已显示已换 ID 且官方驱动正常（状态码 0），可跳过 3-4 步；但此前用旧版启用过显示（类键含 `vbios`）时不能跳过，必须先 DDU/重装当前驱动。
4. 安装官方 NVIDIA 驱动；设备名应变为 **NVIDIA GeForce RTX 2070** 或 **RTX 2060 SUPER**，状态码 0。
5. 运行 **`官方驱动收尾.cmd`**：自动给新的 `1F07/1F06` 类键修复 Gen3，并生成 V19、调用上游 `-display-enable-swap` 启用显示输出（会关闭 GSP）。
   - Gen3：写 `RMPcieLinkSpeed=0x5` 并重建 `40HX PCIe Gen3 Bring-up` 任务，随后请求一次 Gen3。
   - 显示：优先通过 NvAPI 自动读取当前运行 VBIOS，生成 `显示覆盖-V19.rom` 并调用 `-display-enable-swap`；读取失败时才需要把原版 40HX VBIOS（327KB 或 1MB 整颗备份）拖进窗口，包根已有该文件时也可直接回车使用。
   - NvAPI 读取的是当前运行映像（迁移前本机实测 327,168 字节），不是整颗 1MB SPI 闪存备份；本包不内置 nvflash。需要整颗闪存备份时请用你自己的备份或采集工具。自动读取按 `SUBSYS_88041043` + `1F0B/1F06/1F07` 过滤；非 ASUS `CC_0302` 板回退到手动选择。
   - 只修 Gen3、不接显示器：只运行 `一键修复Gen3.cmd` 即可。
   显示启用由上游安装器处理：本包脚本先调用 `-display-disable` 清除旧 profile，再由安装器校验 ESP 双路径 EFI 与 V19，写 V19/16 个 RM 键、关闭 GSP、调整 HDCP，并写 `\EFI\40HX\DISPLAY.CFG` 和注册表备份；回滚用 `恢复显示设置.cmd`（`-display-disable`）。
6. **完全关机再开机**；登录后等约 15 秒，运行 `解锁状态检查.bat`。
   期望：设备 ID `1F07`/`1F06`、官方驱动、EFI 日志 `FUSE_SHADOWS … devid_swap=true devid=1f07`、`CMPUNLOCKER-FUSE: RESULT Ok(()) … port_tls=true`、Gen3 x16、
   `ttu=1 ss_or=0 tpc_unlk=1 sms=36`；状态检查实测前先最小化 Chrome/关闭 GPU 占用程序。

**成功判据与注意**

- 当前驱动类键会随换 ID、重装/更新官方驱动重建；每次重建后，重新运行 `官方驱动收尾.cmd`（或先 `一键修复Gen3.cmd` 再 `显示补丁迁移.cmd`）以重新启用显示；脚本会先 `-display-disable` 清除旧 profile。
- **旧版 v317 显示补丁升级**：类键里留有 `vbios`（可能还有旧 RM 键）且没有上游备份时，v3.2.0 不能覆盖；`显示补丁迁移.ps1` 会先检测并拒绝。请先用 DDU 卸载并重装当前 NVIDIA 驱动（官方模式装官方驱动，原生模式装回 1F0B 驱动），再运行 `官方驱动收尾.cmd`。
- 显示设置由上游安装器保存注册表备份；回滚运行 `恢复显示设置.cmd`（`-display-disable`）。本包只接受上游 v3.2.0 已知的 V19 哈希（dfe7ed94… / b295b4ac…）；不支持的 ROM 会在启用前被拒绝。不要使用其它显卡的 ROM。
- 兼容启动链：若体检显示“Windows Boot Manager 路径方式”（没有独立的 `40HX Unlock` 固件启动项），优先用选项 1/2/4/5。旧链/合并辅助脚本已移除。
- 官方模式下 `-status` 能识别 1F07（实测 `GPU 40HX detected: true`）；`一键解锁40HX.bat` 的体检会推荐选项 3 刷新 Gen3。
- 选项 1/4 会自动 `-nodevid-swap` 关闭 DEVID，下次开机 ID 回到 1F0B；要装回 1F0B/魔改驱动，显示输出需重新启用（`官方驱动收尾.cmd`）。若当前已是 1F07 官方模式，脚本会提示切回 1F0B 没有正向收益，并要求输入 `NATIVE` 确认。
- `一键卸载.cmd`（主脚本 `-Choice uninstall`）会删除 `DEVID.CFG`，上游卸载器还会移除 `DISPLAY.CFG` 并恢复显示备份；卸载后官方驱动不再绑定 1F0B，需重装驱动，显示输出在重装驱动后重新启用。
- **2026-12-26 v3.2.0 #51 ASUS 复验**：官方 621.47 + 1F07；DDU 清旧 v317 显示键后完全冷启动；FP32 8.97 / FP16 16.49 / Tensor 71.78 / 显存 378.7 GB/s；H2D 12.29 / D2H 13.02 GB/s；Gen3 x16、BAR1 8192 MiB、36 SM；J1 DP 出图/热插拔、J5 DVI 输出（热插拔与 J5 为现场确认，无独立日志；V19 `b295…`）、`-display-status` exit 0、GSP off。此次未重新走 1F0B→1F07 换 ID；算力/带宽数值来自最终 `解锁状态检查.bat` 输出。
- 迁移前（v317）历史实测：官方 621.14 + 1F07 + V19；J5 HDMI 4K60、J1 原生 DP 直连 4K60（J1 DP 支持热插拔）；Gen3 x16、BAR1 8192 MiB、36 SM、dp4a 34.1 TOPS / WMMA 70.2 TFLOPS。
- 若换 ID 后没有画面但设备正常：先确认显示输出已启用、输入源/DP 线正确；v3.2.0 显示启用/回滚走 官方驱动收尾 / 恢复显示设置。不要反复换 ID。

### 历史旧链回滚

v3.2.0 已内置 ReBAR 策略；旧“合并 EFI / 旧 ReBAR 链”入口已移除。若机器之前装过旧 ReBAR 链（`state\rebar-chain.applied`），运行 `恢复Gen3原引导.cmd` 可恢复原 Windows Boot Manager；不会卸载 v3.2.0 EFI / 算力 / Gen3。旧链部署入口不再提供。

## 怎么算成功

| 检查 | 怎么查 | 期望 |
|---|---|---|
| 快捷状态 | 双击 `解锁状态检查.bat`（自动请求 UAC 提权；只读） | 颜色：绿=解锁成功项 / 红=未解锁未达标项 / 黄=未开启未实测项；逐项见 设备状态码 / 算力解锁 unlocked=true / NVAPI 输出能力（allOut；黄=未解锁，不接显示器可忽略；不等同于 v3.2.0 已启用 DISPLAY.CFG）/ PCIe 最大 Gen3 且宽度 x16 / ReBAR BAR1 8192 / Gen3 任务 / RMPcieLinkSpeed 0x5 / **算力检查实测**（FP32≥7.0、FP16≥13、Tensor≥40、显存≥330）/ **PCIe 速度检测实测**（H2D/D2H ≥9 GB/s = Gen3 x16）；末尾 `==== 结论 ====` 行 `全绿 -- 算力满血 + PCIe Gen3 x16 + NVAPI 输出能力已解锁（v3.2.0 显示 profile 需另行确认） + ReBAR 8 GiB`（只选 4 没开 ReBAR 时为 `…（ReBAR 未开，属可选功能）`；NVAPI 输出能力未解锁时结论会标注） |
| 状态命令行 | `40HXInstaller.exe -status -lang zh` | `GPU ... PCIe Gen3 x16 (max Gen3)` + `unlocked=true` |
| ReBAR（选了 1 / 2） | `解锁状态检查.bat` | BAR1 从 64 MiB 变为 8192 MiB（检查里显示绿色）；应同时保持 PCIe Gen3 x16 |
| 开核 +2 SM / RT core（v3.2.0 EFI） | ESP `\EFI\40HX\LOGS\` 最新日志（或 `收集EFI日志.cmd`） | `FUSE_SHADOWS … ttu=1 ss_or=0 tpc_unlk=1 sms=36`；`FUSE_DISPLAY ran=true` 仅在启用显示后出现；`sms=34` = 该芯片 TPC 缺陷，保持 34 SM；Windows `dxdiag` Feature Levels 含 `12_2` 即 RT 生效 |

> 选项 1/2 部署的是上游 v3.2.0 EFI；ReBAR 仍是**实验性**功能，需要平台支持；失败会回滚为 64 MiB，不会影响算力和 Gen3。
> 退回 ReBAR：选项 1/2 可在 `一键解锁40HX.bat` 里选 `u`；历史旧 ReBAR 链用 `恢复Gen3原引导.cmd` 回滚（新装不再使用旧链）。
> 这些退回都不会移除算力/Gen3。

---

## 文件说明

```
一键解锁40HX.bat              唯一入口：提权、传参、体检、菜单（1/2/3/4/5/r/u/x）
解锁状态检查.bat              只读状态检查（自动提权）：算力解锁 / PCIe Gen3 / ReBAR / NVAPI 输出能力 / 实测 算力 + PCIe 带宽
                              （绿=解锁成功项，红=未解锁未达标项，黄=未开启未实测项；末尾「结论」）
一键修复Gen3.cmd              只修复 Windows 侧 Gen3 设置（RMPcieLinkSpeed + 登录任务）
一键卸载.cmd                  先回滚历史旧 ReBAR 链，再用 40HXInstaller -uninstall 并清理旧 Gen2 遗留
生成显示VBIOS.cmd              用用户提供的原版 40HX VBIOS 生成 V19（支持 327KB 镜像或 1MB 整颗备份；也支持 v17/v16；v3.2.0 显示只接受 V19）
官方驱动收尾.cmd              官方驱动装好后一键收尾：Gen3 + 显示输出（V19 + 上游 -display-enable；会关闭 GSP）
显示补丁迁移.cmd              生成 V19 并调用上游 -display-enable/-display-enable-swap（会关闭 GSP）
恢复显示设置.cmd              回滚显示输出（等价 40HXInstaller.exe -display-disable）
恢复Gen3原引导.cmd            历史旧 ReBAR 链回滚（不卸载 v3.2.0 EFI / 算力 / Gen3）
收集EFI日志.cmd               收 ESP 上的 v3.2.0 EFI 日志、driver.txt、display-status.txt（只读，出 zip）
MBR转GPT.cmd                  MBR 系统盘转 GPT（mbr2gpt 官方工具的安全包装）
scripts\
   一键解锁40HX.ps1          主实现：体检、菜单、v3 安装/修复/DEVID/撤销；旧链回滚由独立脚本处理
   解锁状态检查.ps1          只读状态检查实现
   生成显示VBIOS.ps1         PowerShell 移植的 VBIOS 生成实现（MIT；见 payload\vbios\LICENSE）
   显示补丁迁移.ps1          显示输出启用/恢复实现（调用上游安装器）
   启用旧ReBAR-Gen3.ps1      仅旧 ReBAR 链回滚（部署入口已退役）
   收集EFI日志.ps1           收 ESP 日志实现
   MBR转GPT.ps1              MBR→GPT 转换实现
README.md / 排查指引.md        说明 / 按现象与退出码排查（Gen3 版）
payload\gen3\                  v3.2.0（#51 更新构建）：40HXInstaller.exe / files\40HXUNLK.EFI / display\ / EFI_RECOVERY.md / SHA256SUMS（Check/Uninstaller 已移除）
```

> 旧 Gen2 的 `Install-40HXUnlock.ps1`、`工具-测试与修复\`、`归档-旧版本\`、`文档\`、`GSP体检.cmd`、`一键诊断.cmd`、
> `payload\drivers\`、`payload\windows\` 等已移到仓库 `archive/移出一键包-20261224/`（本包不再携带）。
> 旧方案的完整包在 `archive/oneclick-旧Gen2-20261219a/`。

---

## 卸载

双击 `一键卸载.cmd` → 先确认 → UAC。它会先自动回滚历史旧 ReBAR 链（仅旧版本启用时），
再调用 `payload\gen3\40HXInstaller.exe -uninstall -y -lang zh`（上游内置卸载，调用同一套 hxcore 清理实现），并清理旧的 `CMP40HX Gen2 PostBind` /
`40HX PCIe Gen2 Bring-up` 任务和旧 Gen2 ReBAR 启动项。卸载后建议重启一次。
**卸载流程会删除 `\EFI\40HX\DEVID.CFG`**：官方驱动 + DEVID 模式下，卸载后下次开机设备回到 1F0B，
官方驱动不再绑定；需重装 1F0B 驱动，且显示输出要在重装驱动后重新启用（`官方驱动收尾.cmd`）。
显示输出可用 `恢复显示设置.cmd` 单独关闭（等价 `40HXInstaller.exe -display-disable`）。

> 旧 Gen2 的静态文件（例如 ESP 上的 `\EFI\40HX\40HXUNLK-REBAR.EFI` 和 `\EFI\40HX\drv`）可能仍留在磁盘上；
> 新入口已不再有启动项指向它们，也不加载它们，属无害残留。需要彻底清盘时请自行删除。

如果只想关掉 ReBAR 但保留算力和 Gen3：双击 `一键解锁40HX.bat` 选 `u`（旧链如存在会先被回滚到原生 Windows 启动）。v3.2.0 EFI 会继续保留，只是 ReBAR 策略被关。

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
   当前 v3.2.0 包能识别这种启动链：BootOrder 第一项路径为 `40HXUNLK.EFI`（Windows Boot Manager）即视为主链，不再要求单独的 `40HX Unlock` 项；Windows 更新/BCD 重置后需重设该 path。
7. 仍不行时，在管理员命令行运行：

```bat
payload\gen3\40HXInstaller.exe -gen3-enable -lang zh -efi payload\gen3\files\40HXUNLK.EFI
payload\gen3\40HXInstaller.exe -gen3 -lang zh
```

然后看 `解锁状态检查.bat`。`-gen3-enable` 会校验 ESP 上双路径 EFI 与 `-efi` 一致（v3.2.0）；旧部署（v3.1.x/v317/旧合并 EFI）请先按当前模式选 1/4（原生）或 2/5（官方）重装 v3.2.0，不要只跑这条命令。`-gen3-enable` 不会改 EFI。

**v3.2.0 升级后 Gen3 任务返回 `0x56` / RM 报 `max=Gen2`**

如果此前用过旧版 v317 显示补丁，类键里会留下 `vbios`/旧 RM 键；v3.2.0 的 Gen3 请求可能返回 `SET_PCIE_SPEED ... 0x56`，或重装驱动后只重启会看到 RM 报 `max=Gen2`。处理：先用 DDU 卸载并重装当前官方 NVIDIA 驱动（显示器接核显/备用输出），然后**完全关机再开机**（不要只重启），等待登录任务。2026-12-26 ASUS 实测在 DDU + 完全冷启动后 Gen3 任务恢复 SUCCESS、Gen3 x16。

**状态检查显示 `NVIDIA 驱动: 没起来（nvidia-smi 报告 No devices were found）`**

这表示 NVIDIA 驱动/RM 没把卡枚举出来，常见于：还没装匹配当前设备 ID 的驱动、DDU 之后没装回、或混用过别的解锁工具/模式（例如从官方驱动 + DEVID 切回原生 1F0B）。此时 `算力解锁 (SS0): 读不到真实 SS0`、`PCIe 链路: 读不到` 都不能当作 EFI 没跑；先 DDU 后只装一种匹配当前 ID 的驱动，确认 `nvidia-smi` 能看到卡，再回来查 Gen3。设备状态码 0 也可能是绑了系统基本显示驱动。

**体检提示 `ESP EFI: [注意] ... 与包内 v3.2.0 不一致`**

ESP 上 `\EFI\40HX\40HXUNLK.EFI` 或 `\EFI\Boot\bootx64.efi` 被旧版/第三方解锁工具写过。先停用/卸载其他工具和驱动改动，再用本包按当前模式重新安装（原生 1/4，官方 2/5）覆盖两条路径；只跑 `一键修复Gen3.cmd` 会因 `-gen3-enable` 校验两条路径而失败。收集日志发回时看 `hashes.txt` 的 `EXPECTED v3.2.0` 行。

**启用显示报 `refusing to overwrite existing vbios` / 体检提示“旧版显示配置”**

旧版 v317 在驱动类键里留下 `vbios`（可能还有 16 个 RM 键），v3.2.0 不会覆盖。先用 DDU 卸载并重装当前 NVIDIA 驱动（显示器接核显/备用输出），再运行 `官方驱动收尾.cmd`；不要直接改旧注册表值硬覆盖。

**设备管理器代码 43 / 开机黑屏一阵**

设备管理器 → 显示适配器 → 右键 `CMP 40HX` → **禁用设备** → 停 3~5 秒 → **启用设备**（实测有效），
然后**完全关机再开机**，再跑 `解锁状态检查.bat` 复核。其它状态码含义见 `排查指引.md` §4。

**算力没解锁 / 实测算力偏低**

双击 `解锁状态检查.bat`：红色「算力解锁」或红色「算力检查（实测）」都表示没满血。v3 EFI 每次开机都会重写 `SS0/SS1`；
如果 EFI 没执行算力就不会解锁 —— 按上面的启动顺序 / Secure Boot / 微星 `{bootmgr} path` 方案 / **完全关机**检查。

**ReBAR 没到 8192 MiB**

先确认 BIOS：`Above 4G memory/Crypto Currency mining` 与 **`Re-Size BAR Support` 都开了**（见「前提」）——
只开 Above 4G 时微星 Z370 这类板子只给约 2 GiB 的 64 位 MMIO 窗口，EFI 会自证失败并回滚（BAR1 仍 64 MiB，日志 `RESULT ApertureRejected/NoWindow`）。
其次：在当前包中请用选项 **1** 或 **2**（v3.2.0 `-rebar`）启用；需要先把 ESP 更新为 v3.2.0 EFI。若仍失败，检查 BIOS Above 4G Decoding、
`Re-Size BAR Support`、CSM 是否关闭、有没有空闲的 64 位 MMIO 窗口。
仍失败时运行 `收集EFI日志.cmd`，EFI 日志会有 ReBAR 的 BEGIN/RESULT 和具体失败原因。
旧的合并/链式 ReBAR 方案已退役，不再使用。

---

## 来源与许可

- **Gen3 安装器 / EFI / ReBAR / 显示输出**：`CMP40HX-Windows-v3.2.0`（#51 更新构建；Cyridd/cmpunlocker，MIT；
  见 `payload\gen3\README.md`、`payload\gen3\FORK_CHANGES.md` 与 `THIRD_PARTY.md`）。包内使用上游 v3.2.0 内置 EFI/安装器。
  自定义 v317 EFI 已退役；上游 v3.2.0 已包含显示输出解锁、DEVID 换 ID 后 Gen3 修复（#47）、统一 Fuse 阶段与 ReBAR 改进。
- **显示 VBIOS 生成**：`scripts\生成显示VBIOS.ps1` 是 `cat3399/cmp40hx-display-unlock` 的 `poc/vbios/patch_vbios.py` 的 PowerShell 移植（MIT；原脚本 Copyright (c) 2026 cat3399 and contributors，移植 Copyright (c) 2026 nie2100）；MIT 全文见 `payload\vbios\LICENSE`，上游 `display\LICENSE` 也随包附带。本包不分发原版或成品 VBIOS。`显示补丁迁移.ps1` 通过 NvAPI 读取当前运行 VBIOS，生成 V19 后调用上游 `-display-enable`/`-display-enable-swap`；本包不随包分发 nvapi64.dll/nvflash64.exe。
- **旧 Gen2 方案与早期 OnlyEFI**：`PZH1gdmu/CMP40HX-Unlock`、`BardKing-CN/CMP40HX-Unlock-OnlyEFI`
  （MIT；历史保留，新入口不再使用）。
- **旧 ReBAR 链**：部署入口与链文件已移除；`scripts\启用旧ReBAR-Gen3.ps1` 仅保留 `-Rollback` 用于回滚历史旧链。
- 本包自己的菜单/体检/备份/日志/清理脚本：见 `LICENSE` 与 `THIRD_PARTY.md`。
