# CMP 40HX 一键解锁（算力 + PCIe Gen3/Gen2 x16 + ReBAR 8 GiB + RT core + +2 SM + DP/DVI显示输出解锁 + 官方驱动 DEVID）

> **两个入口、各四个选项**：解压 → 双击对应入口（首次部署）→ **完全关机再开机**（不是重启）→ 装好驱动后再次双击**同一个入口**（自动收尾）→ **完全关机再开机** → 双击 `解锁状态检查.bat`。
> 每个入口都只问一次“是否启用显示输出”；部署阶段不写 `DISPLAY.CFG`、不关 GSP，收尾时按首次选择自动生效。
> **官方驱动路线不需要下载 DDU**：首次部署时 40HX 仍为 `1F0B` 的话，入口会在末尾自动卸载本机 NVIDIA 显示驱动（不重启），冷启动后直接装官方驱动；已经是 `1F06/1F07` 的机器不会自动卸载现有官方驱动。旧 v317 显示键残留、已换 ID 后仍有旧驱动残留，或自动卸载失败时才用 DDU 兜底。
> **Gen3 蓝屏/掉卡恢复**：Gen3 请求在部分卡/平台会 `SET_PCIE_SPEED(3)` 返回 `0x40` 并掉驱动，甚至进系统蓝屏。若遇到：开机按启动菜单键（常见 F11）选标准 `Windows Boot Manager`（不跑码；**不要选** `UEFI: <磁盘名>` 设备项或 `40HX Unlock`，这两者都会执行 40HX EFI）进入系统，再运行 `降级到GEN2.cmd`；它只清 `RMPcieLinkSpeed=0x5`、把登录任务切到 `-gen2-only`，不改 EFI/DEVID/ReBAR/显示。降级需要管理员，且 ESP 需已是本包 v3.2.1 EFI（旧版 EFI 会校验失败，先用对应的一键解锁入口重新部署）。

> **解锁显示输出后直连显示器闪屏 / 调功耗、频率、风扇 / 查看显示接口**：推荐使用独立的 [40HX Control Panel](https://github.com/nie2100/40hx-control-panel)（**不随一键包分发**，当前 v1.2.2）：管理员运行 → “核心频率下限 (MHz)”保持默认 900 → 点“应用”；需要登录后自动应用就勾“开机保持”。新版还支持核心固定频率、风扇下限/固定转速、显存频率与实时 RPM、显示接口诊断（J1/J5 表格、EDID、分辨率/刷新率、DP 链路、AUX）和连接日志（`40hx-display.log`），以及可选的 V19 显存恒频 7001 MHz 补丁（默认不应用）。**切换 DEVID、运行一键解锁包、升级驱动前，必须先点“撤销补丁”并重启。** 控制面板只做设置/诊断，不是解锁工具；详见下文常见问题。

> **本次更新（2026-12-27）**：迁移到上游 CMP40HX v3.2.1；选项 1/2 = Gen3（带/不带 ReBAR），3/4 = Gen2-only（带/不带 ReBAR）；新增 `降级到GEN2.cmd`（Gen3 蓝屏/掉卡后，正常启动 Windows 再运行）；`恢复GEN2或GEN3.cmd`（原 `一键修复PCIe.cmd` 改名）按当前模式修复，不切换模式。
>
> **本次更新（2026-12-28）**：官方路线首次部署（40HX 仍为 `1F0B`）在 EFI/PCIe/DEVID 写入并校验后，自动用 `pnputil` 卸载本机 NVIDIA 显示驱动包（不重启，完全关机后生效），客户不需要 DDU；冷启动后直接装官方驱动。原生路线不自动卸驱动。
>
> **本次更新（2026-12-29，启动链）**：首次部署在安装器写入 EFI/配置后，主脚本自写并回读 40HX 直启项，保留标准 Windows Boot Manager 固件项和 BCD `{bootmgr}` 原路径作为不跑码回退；安装器把 `\EFI\Boot\bootx64.efi` 设为 40HX，冷启动默认仍自动跑码。实测微星固件会把自建的 `Windows (No 40HX)` 重写为 UEFI 设备项，故本版不再创建它；回退请在 F11 选 `Windows Boot Manager`，不要选 `UEFI: <磁盘名>` 设备项或 `40HX Unlock`。旧版请先一键卸载→完全关机→重装本版。旧版自建项若已被固件改写成 `UEFI: <磁盘名>` 设备项，卸载不会按编号删除，也不会误删正常设备项；它只是普通设备项，可在 BIOS 启动顺序中忽略。
>
> **本次更新（2026-12-29，安装器）**：`40HXInstaller.exe` 改为 CLI-only 精简重建（无图形界面/对话框，5,121,536 字节），保留全部安装、卸载、状态、显示、DEVID/ReBAR/PCIe 命令；脚本内安装器 SHA-256 已同步。
>
> **本次更新（2026-12-29，交互与 Above 4G 检测）**：两个入口首次部署改为三步提示（选解锁方式 → 确认开始 → 要不要用 40HX 接显示器），输入条高亮，自动动作和用户动作分开列出，官方与原生两条路线都已更新；Above 4G 检测在 40HX 设备窗口读不到时，会回退检查全系统 4G 以上窗口，并在 ReBAR 说明里直接显示系统检测结果。

## 先选入口

| 你的目标 | 入口 | 准备 |
|---|---|---|
| 继续用 / 装回 1F0B 魔改驱动（原生 DEVID） | `一键解锁40HX（原生DEVID-装魔改驱动）.bat` | 1F0B 魔改驱动 |
| 改用官方 NVIDIA 驱动（改 DEVID） | `一键解锁40HX（改DEVID-官方驱动）.bat` | 显示器先接核显/备用输出；官方 NVIDIA 驱动（621.01+，本机复验 621.47）；40HX 仍为 `1F0B` 时脚本自动卸载旧 NVIDIA 显示驱动，不用 DDU |

每个入口有四个选项：

| 选项 | 内容 |
|---|---|
| **1** | 算力 + Gen3 + RT/光追（DX12 Feature Level 12_2）+ 开核 SM（仅非缺陷）+ 7-Gate 显示探针 + **ReBAR 8 GiB** |
| **2** | 同选项 1，但**不启用 ReBAR** |
| **3** | 算力 + **Gen2-only** + RT/光追 + 开核 SM（仅非缺陷）+ 7-Gate 显示探针 + **ReBAR 8 GiB** |
| **4** | 同选项 3，但**不启用 ReBAR** |

> Gen3 若在你这张卡/平台上出现 `0x40` 掉驱动或进系统蓝屏，选 3 或 4（Gen2-only）；当前模式若仍是 Gen3，不要再用 `-gen3` 或 `恢复GEN2或GEN3.cmd` 请求 Gen3，先按“不跑码 → `降级到GEN2.cmd`”降级；降级后 `恢复GEN2或GEN3.cmd` 只按 Gen2-only 修，不会切回 Gen3。
> 7-Gate 显示探针和显示输出随首次部署时的“是否启用显示输出”选择一起生效（需要 V19 和关闭 GSP）；不启用显示时使用默认 4-gate。不接显示器不影响算力、PCIe、RT/开核。

## 流程（显示只问一次）

1. 双击入口，选 1-4（1/3 带 ReBAR，2/4 不带；1/2 为 Gen3，3/4 为 Gen2-only）。
2. 脚本只问一次：**是否启用 40HX 的 DP/DVI 显示输出？** 答案写入 `state\unlock-state.json`。部署阶段**不写** `DISPLAY.CFG`、**不关** GSP。
3. **完全关机再开机**（开始菜单 → 关机，最好拔电 10 秒再开）；不是“重启”。
4. 按路线装好驱动：原生路线确认 1F0B 魔改驱动；官方路线**不需要 DDU**——首次部署时 40HX 仍是 `1F0B` 的话，脚本已在末尾自动卸载本机 NVIDIA 显示驱动（不重启），冷启动后直接安装官方 NVIDIA 驱动（设备名 RTX 2070 / RTX 2060 SUPER，状态码 0）。
5. 再次双击**同一个入口**，自动收尾（不再问显示）：
   - 原生路线：检测到 1F0B 魔改驱动就绪；
   - 官方路线：检测到 `1F06/1F07` + 官方驱动就绪；
   - 收尾第一步按所选模式修 Windows 侧 PCIe；首次选了显示才生成 V19、写显示类键 + `DISPLAY.CFG` + 关闭 GSP（原生 `-display-enable`，官方 `-display-enable-swap`）。
   - 官方路线状态码 **28** = 还没有匹配的官方驱动，属正常中间状态，只提示装驱动，不会执行收尾。
6. 收尾后**再完全关机再开机**，等约 15 秒，双击 `解锁状态检查.bat` 看结论。

> 已收尾的入口再次运行：只读确认，不再改 EFI/驱动/显示；`ReBAR` 只读展示，不重写。
> `state\unlock-state.json` 是完成/显示选择的门禁：先写 `phase=deploying` 再安装，全部成功后写 `deployed`，收尾成功后写 `finish-done`；阶段判定同时核对实时体检（ESP EFI/DEVID.CFG/REBAR.CFG/驱动）。状态缺失、损坏或仍为 `deploying` 时再次运行会重新部署并重新询问显示选择，不会静默进入收尾；但**跨路线切换会被直接阻止**（包括 state 缺失而 ESP 仍是另一路线且没有卸载完成标记；先一键卸载 → 完全关机 → 重装）；状态写不进去时本次按失败退出。部署后以及收尾后都必须完成一次完全关机再开机；脚本记录部署/收尾时的启动标识，同一次启动里再次运行会停在“等待冷启动”（收尾完成也要重启后才进入只读确认）。
> 每次运行入口（以及 `-Choice check`）都会做**残留体检**：检查固件启动项、BCD、计划任务、服务/内核驱动、Run/RunOnce、启动文件夹、ESP 引导文件和旧显示键。已知自研旧项在部署、收尾或卸载时自动清理并备份（清理/备份失败会中止）；第三方自动运行项列出后输入 `y` 才禁用（只禁用、不删除，备份在 `backup-residue\`，含恢复说明）；旧显示键/旧 ReBAR 链/自定义 BCD/引导级驱动会阻止并给指引。安装后会验证 EFI、DEVID/ReBAR、PCIe 登录任务和启动顺序；验证失败按 `verify-failed` 退出。非交互模式遇到第三方残留不会静默禁用，需在交互窗口运行或高级维护显式加 `-CleanResidue`。
> 同一台机器若还有真正的 RTX 2070/2060 SUPER：脚本优先按 `SUBSYS_88041043` 定位 40HX，没有时才按 `CC_0302` 回退；候选不唯一会拒绝部署/收尾/显示（为稳妥仍不建议混用）。

## 显示输出与 GSP

- 官方 NVIDIA 驱动默认启用 GSP；本包安装/PCIe 不强制改 GSP。**启用显示输出时按上游要求关闭 GSP**，关闭后需要完全关机再开机才生效。
- 显示生效需要 `DISPLAY.CFG` + V19 + 关闭 GSP 三者配套。首次部署只记录选择；收尾阶段才一次性写入（避免换 DEVID 时被 `-display-disable` 清掉，也不提前要求 V19）。
- 旧版 v317 显示补丁会在驱动类键留下 `vbios`（可能还有旧 RM 键）且没有 v3.2.0 备份；v3.2.1 不能覆盖。遇到体检“旧版显示配置”或收尾显示报 `refusing to overwrite existing vbios`：先用 DDU 卸载并重装当前 NVIDIA 驱动（显示器接核显/备用输出），再运行 `显示补丁迁移.cmd`（或让首次部署的收尾重试）。
- 关闭显示：`恢复显示设置.cmd`（等价 `40HXInstaller.exe -display-disable`，会恢复 GSP/HDCP 设置）。之后完全关机再开机。
- 以后想补开 / 重做显示：运行 `显示补丁迁移.cmd`（原生 `-display-enable`，官方 `-display-enable-swap`；会关闭 GSP）。当前驱动类键重建（更新/重装驱动、换槽）后需要重做显示。
- J5 物理是 DVI 母口，但 V19 让它实际输出 **HDMI 2.0b** 信号（生成日志：`V19 (J5 HDMI 2.0b + J1 Native DP 1.4a)`）；把 DVI 显示器直插 J5 通常无画面，这是预期，不是板卡/解锁故障（J1 DP→VGA 出图即证明显示解锁已生效）。DVI 显示器请用 **J1 原生 DP → DVI-D 主动式转接**，或继续用 J1 DP→VGA；J5 请接 **DVI→HDMI 无源转接头** 后连 HDMI 显示器/电视。J5 是单链路 HDMI，测试先设 1080p60；不保证高分辨率/高刷新率在所有转接头上稳定；不要刷 V19 到显卡 SPI。J1 DP 出图/热插拔与 J5 DVI 口→HDMI 输出已在 v3.2.0 复验（热插拔/J5 为现场确认，无独立日志）。

## 原生 DEVID / 装魔改驱动

适用：保留/装回 1F0B 魔改驱动，享受算力 + PCIe（Gen3 或 Gen2-only）+ RT/光追 + 开核 SM。

1. 准备：确认 1F0B 魔改驱动已安装；如果本机当前已按官方 DEVID 路线部署，默认会被“跨路线阻止”，请先 `一键卸载.cmd` → **完全关机** → 再走本入口；把显示器接核显/备用输出，并准备 1F0B 魔改驱动。
2. 双击 `一键解锁40HX（原生DEVID-装魔改驱动）.bat`，首次部署选 1-4，回答一次是否启用显示。
3. **完全关机再开机**；开机再次双击同一入口（若尚无 1F0B 驱动先装好魔改驱动再运行）→ 自动收尾。
4. 收尾后再**完全关机再开机**，等待 15 秒后运行 `解锁状态检查.bat`。
5. 从官方模式切回原生：推荐先 `一键卸载.cmd` → **完全关机** → 重装，此时 `DEVID.CFG` 已删除、冷启动后设备回到 1F0B，入口不会要求输入 `NATIVE`；只有高级维护用 `-AllowRouteSwitch` 直接切换时，才会写 `DEVID.CFG=0`（`-nodevid-swap`）并要求输入 `NATIVE`。切回后旧官方驱动不再绑定，装回 1F0B 魔改驱动前 40HX 可能显示状态码 28。

## 改 DEVID / 官方驱动

适用：改用官方 NVIDIA 驱动，保留 RT core + 开核 SM。

**开始前（必须）**

- 如果本机当前已按原生 1F0B 路线部署：默认会被“跨路线阻止”，请先 `一键卸载.cmd` → **完全关机**，再回来双击本入口；高级维护才用 `-AllowRouteSwitch`。
- **显示器接到主板核显或备用显示输出**；换 ID 后到装好官方驱动前不能出图/跑 CUDA。
- 准备官方 NVIDIA 驱动（621.01+，本机复验 621.47），支持 RTX 2070 / RTX 2060 SUPER；**不需要下载 DDU**，首次部署时 40HX 仍为 `1F0B` 的话入口会在末尾自动卸载旧 NVIDIA 显示驱动。
- 自动卸载会移除本机**全部 NVIDIA 显示驱动包**（不只 40HX）；机器上还有别的 NVIDIA 显卡在带显示器时，先把显示器接核显/备用输出，装官方驱动后一并恢复。若自动卸载失败或旧 v317 显示键仍在，再用 DDU 兜底。
- 需要 DP/DVI 显示的不用先手动备份 VBIOS：收尾会通过 NvAPI 读取当前运行 VBIOS、生成 V19 并启用；读取失败时才需要你的原版 40HX VBIOS（327KB 镜像或 1MB 整颗备份），包根已有 `显示覆盖-V19.rom` 时也可直接使用。本包不内置成品 VBIOS。
- 同一台机器还有真正的 RTX 2070/2060 SUPER 时，脚本会优先按 `SUBSYS_88041043` 定位；无法唯一识别会拒绝收尾。为稳妥仍不建议混用 DEVID 模式。

**步骤**

1. 双击 `一键解锁40HX（改DEVID-官方驱动）.bat`，首次部署选 1-4，按提示输入 `DEVID` 确认，并回答一次是否启用显示。
   脚本写 v3.2.1 EFI、PCIe 策略（按选项 Gen3 或 Gen2-only）、`DEVID.CFG=1`（选 1/3 还写 `REBAR.CFG=1`）；显示选择只记录、不写入。写入并校验通过后，若 40HX 仍为 `1F0B`，则用 `pnputil` 自动卸载本机 NVIDIA 显示驱动包（不重启）。
2. **完全关机再开机**（不是“重启”）。EFI 把 PCI ID 换成 `1F07`（36 SM）或 `1F06`（34 SM）；设备变成“3D 视频控制器”/状态码 28 属正常。
3. 安装官方 NVIDIA 驱动；设备名应为 **NVIDIA GeForce RTX 2070** 或 **RTX 2060 SUPER**，状态码 0。
4. 再次双击**同一入口**，自动收尾：
   - 状态码 28 / 驱动未就绪：只提示继续装驱动，不执行收尾；
   - 官方驱动就绪：按所选模式修 PCIe；首次选了显示则生成 V19 + 调用 `-display-enable-swap`（会关闭 GSP）。
5. 收尾后**完全关机再开机**；登录后等约 15 秒，运行 `解锁状态检查.bat`。

**成功判据与注意**

- 期望：设备 ID `1F07`/`1F06`、官方驱动、EFI 日志 `FUSE_SHADOWS … devid_swap=true devid=1f07`、`CMPUNLOCKER-FUSE: RESULT Ok(()) … port_tls=true`、PCIe Gen3 x16（选项 1/2）或 Gen2 x16（选项 3/4）、`ttu=1 ss_or=0 tpc_unlk=1 sms=36`。
- 当前驱动类键会随换 ID、重装/更新官方驱动重建；每次重建后需重新启用显示：在入口已完成状态下运行 `显示补丁迁移.cmd`（或首次收尾失败时直接重跑入口重试收尾）。
- **2026-12-26 v3.2.0 #51 ASUS 复验**：官方 621.47 + 1F07；DDU 清旧 v317 显示键后完全冷启动；FP32 8.97 / FP16 16.49 / Tensor 71.78 / 显存 378.7 GB/s；H2D 12.29 / D2H 13.02 GB/s；Gen3 x16、BAR1 8192 MiB、36 SM；J1 DP 出图/热插拔、J5 DVI 口→HDMI 输出（热插拔与 J5 为现场确认，无独立日志；V19 `b295…`）、`-display-status` exit 0、GSP off。此次未重新走 1F0B→1F07 换 ID；算力/带宽数值来自最终 `解锁状态检查.bat` 输出。
- 若换 ID 后没有画面但设备正常：先确认显示输出已启用、输入源/DP 线正确；不要反复换 ID。显示启用/回滚走 `显示补丁迁移.cmd` / `恢复显示设置.cmd`。

## 前提

| 项 | 要求 |
|---|---|
| 系统 | 真机 Windows，UEFI + GPT；**系统盘若为 MBR，先用根目录 `MBR转GPT.cmd` 转 GPT** |
| Secure Boot | **必须关闭**（v3 EFI 未签名；开着会静默不执行） |
| BIOS | **`Above 4G memory/Crypto Currency mining`（= Above 4G Decoding）= Enabled**；**要 ReBAR 还要 `Re-Size BAR Support` = Enabled**；CSM / Fast Boot 建议 Disabled；x16 槽 PCIe 速率设 Auto |
| BitLocker | 关闭或暂停（改 ESP/启动项时避免恢复密钥） |
| 显卡 | CMP 40HX。原生路线：`10DE:1F0B` + 1F0B 魔改驱动；官方路线：`10DE:1F07`/`1F06` + 官方 NVIDIA 驱动 621.01+ |
| 显示（官方路线） | 换 ID 前先把显示器接主板核显/备用输出；换 ID 后装官方驱动前 40HX 是状态码 28，不能出图；显示在收尾时按首次选择启用 |
| GSP | 安装/PCIe 不强制改 GSP；**启用显示输出会按上游要求关闭 GSP**，恢复显示设置/卸载会恢复 |
| 快速启动 | 安装时会自动关闭 |
| 安全软件 | 允许写 ESP/固件启动项；厂商安装器需要管理员。如被拦截，把本包目录、`payload\gen3`、`C:\ProgramData\CMP40HXGen3` 加进信任区 |

> **MBR 系统盘怎么办？** 当前解锁要求系统盘 GPT + UEFI 引导。体检发现 MBR 会阻塞安装，并显示 `MBR转GPT.cmd` 的使用指引和风险提示。先备份重要数据、暂停/关闭 BitLocker；转换后重启进 BIOS 把引导模式从 Legacy/CSM 改成 UEFI，能进 Windows 后再跑对应的一键解锁入口。

> BIOS 里没有 Above 4G Decoding 的主板可以跳过该项；但 ReBAR 8 GiB 需要它。**微星 Z370-A PRO + BIOS 2.D3 实测：只开 Above 4G 时 64 位 MMIO 窗口只有约 2 GiB，放不下 8 GiB BAR1；把 `Re-Size BAR Support` 也设 Enabled 后窗口才够大。** 第一次开机时 EFI 会自证，失败会整体回滚，系统照常启动，只是 ReBAR 没开。
> PCIe Gen3/Gen2 / ReBAR 都是易失的硬件行为，依赖平台、BIOS 和 NVIDIA 驱动，本包不能保证所有组合都成功。若失败，请保留 `logs\Gen3-*.log` 和 `%LOCALAPPDATA%\40HXUnlock\logs\` 里的官方日志。

## v3 安装器会改哪些引导项

两个入口的首次部署都会调用 `40HXInstaller.exe -y -efi payload\gen3\files\40HXUNLK.EFI`，它通常会：

- 写 `\EFI\40HX\40HXUNLK.EFI`，并按 v3 的 dual-path 方式更新 `\EFI\Boot\bootx64.efi` 兜底（原文件备份为 `bootx64.efi.40hx.bak`；主脚本的内置卸载会处理）；
- 通过 BCD 创建/更新 `40HX Unlock` 启动项；主脚本随后创建/复用 40HX 直启项、保持 Windows Boot Manager 原路径并调整 BootOrder（安装器全部写入后再回读一次）；
- 注册登录任务 `40HX PCIe Gen3 Bring-up`（SYSTEM，登录后约 15 秒运行）；
- 先按上游默认写 `RMPcieLinkSpeed=0x5` + Gen3 登录任务；本包随后按选项调用 `-gen3-enable`（1/2 保留 0x5）或 `-gen2-enable`（3/4 清 0x5、任务动作 `-gen2-only`），并关闭快速启动（不再写 `GEN3.CFG`；统一 Fuse 阶段默认执行）；
- 清理旧的 Gen2 任务/驱动残留；
- 选项 1/3 随后调用 `-rebar`；选项 2/4 调用 `-norebar`。官方路线再调用 `-devid-swap` 写 `DEVID.CFG=1`，原生路线调用 `-nodevid-swap` 关闭 DEVID；
- 显示输出不随首次部署写入（v3.2.0 起 opt-in）；收尾时按首次选择调用 `-display-enable`/`-display-enable-swap`（会关闭 GSP）。
- 官方路线首次部署（40HX 仍为 `1F0B`）在以上写入和安装后校验通过后，主脚本用 `pnputil /enum-drivers /class Display /format csv` 找到 `Provider=NVIDIA` 的显示驱动包，逐个 `pnputil /delete-driver <oem>.inf /uninstall /force`（不重启）；只删 NVIDIA 显示驱动包，不动 Intel/其它厂商驱动。卸载失败或旧 v317 显示键残留时按提示用 DDU 兜底。

> **为什么仍保留 `40HXInstaller.exe`？** `40HXUNLK.EFI` 只是开机阶段执行的 v3.2.1 EFI；Windows 侧写 ESP、备份/更新 `bootx64.efi`、注册固件启动项、按模式注册登录任务（Gen3 写 `RMPcieLinkSpeed=0x5`；Gen2-only 清 0x5）、切换 `DEVID.CFG`/`REBAR.CFG`/`DISPLAY.CFG`、关闭快速启动，以及内置 `-uninstall`，都由这个安装引擎完成。本版安装器为 CLI-only 精简重建（无图形界面/对话框，保留全部命令；输出写入 `%TEMP%\40HX_installer.log`），并移除了独立的 Check/Uninstaller exe；安装器本体基于上游 v3.2.1 源码在本地重建（修复中文用户名下任务 XML 的 ANSI/GBK 解析，详见 `THIRD_PARTY.md` 与仓库 `installer/`）。安装器的 BCD `40HX Unlock` 项保留作第三兼容入口；40HX 直启项和 Windows Boot Manager 原样保留由主脚本处理，默认自动跑码同时依赖安装器设置的 `bootx64.efi=40HX`，安装器不是唯一依赖。
> v3.2.1 的 `-rebar`/`-gen3-enable`/`-gen2-enable`/`-devid-swap` 会校验 EFI 必须是当前安装的 v3.2.1；因此本包所有安装/修复命令都显式传 `-efi payload\gen3\files\40HXUNLK.EFI`。手动直接运行安装器时也必须带 `-efi`。
> 本包脚本另外会删除旧的 `40HX Unlock + ReBAR` / `40HX REBAR TEST` 固件启动项，并把旧 Gen2 的 `CMP40HX Gen2 PostBind` 等任务清掉。具体以安装器自己的日志为准。

## 怎么算成功

| 检查 | 怎么查 | 期望 |
|---|---|---|
| 快捷状态 | 双击 `解锁状态检查.bat`（自动请求 UAC 提权；只读） | 绿=解锁成功项 / 红=未解锁未达标项 / 黄=未开启未实测项；逐项见 设备状态码 / 算力解锁 unlocked=true / NVAPI 输出能力（allOut；不接显示器可忽略）/ PCIe 当前模式达标（Gen2 或 Gen3）且宽度 x16 / ReBAR BAR1 8192 / PCIe 登录任务（Gen3 或 Gen2-only）/ RMPcieLinkSpeed（Gen3=0x5，Gen2-only 非 0x5）/ 算力检查实测 / PCIe 速度检测实测；末尾 `==== 结论 ====` |
| 状态命令行 | `40HXInstaller.exe -status -lang zh` | `GPU ... PCIe Gen2 x16 (max Gen2)`（Gen2-only）或 `PCIe Gen3 x16 (max Gen3)`（Gen3）+ `unlocked=true` |
| ReBAR（选 1/3） | `解锁状态检查.bat` | BAR1 从 64 MiB 变为 8192 MiB；应同时保持所选 PCIe 模式（1/2=Gen3，3/4=Gen2-only） |
| 开核 +2 SM / RT core（v3.2.1 EFI） | ESP `\EFI\40HX\LOGS\` 最新日志（或 `收集EFI日志.cmd`） | `FUSE_SHADOWS … ttu=1 ss_or=0 tpc_unlk=1 sms=36`；`FUSE_DISPLAY ran=true` 仅在启用显示后出现；`sms=34` = 该芯片 TPC 缺陷，保持 34 SM；Windows `dxdiag` Feature Levels 含 `12_2` 即 RT 生效 |

> 选项 1-4 都部署上游 v3.2.1 EFI；ReBAR 仍是**实验性**功能，需要平台支持；失败会回滚为 64 MiB，不会影响算力和 PCIe。
> 要关闭 ReBAR：维护命令 `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\一键解锁40HX.ps1 -Choice undo`（保留算力/PCIe），或一键卸载后重新部署。新入口不再提供旧 ReBAR 链。

## 文件说明

```
一键解锁40HX（原生DEVID-装魔改驱动）.bat   入口 A：原生 / 装魔改驱动；首次部署 → 再次运行自动收尾
一键解锁40HX（改DEVID-官方驱动）.bat       入口 B：改 DEVID / 官方驱动；首次部署 → 再次运行自动收尾
解锁状态检查.bat                           只读状态检查（自动提权）：算力 / PCIe / ReBAR / NVAPI / 实测带宽
恢复GEN2或GEN3.cmd                        按当前模式修 Windows 侧 PCIe（Gen3 写 0x5 / Gen2-only 清 0x5）；不改 EFI/DEVID/ReBAR/显示
降级到GEN2.cmd                             蓝屏/掉卡后降到 Gen2-only（清 0x5 + 任务改 -gen2-only）；不改 EFI/DEVID/ReBAR/显示；需管理员且 ESP 已是 v3.2.1 EFI
一键卸载.cmd                               卸载 v3 解锁 + 清理旧 Gen2 遗留（会删除 DEVID.CFG/DISPLAY.CFG 并恢复显示备份）
显示补丁迁移.cmd                           单独启用/重做显示输出（V19 + -display-enable/-display-enable-swap；会关闭 GSP）
恢复显示设置.cmd                           关闭显示输出（-display-disable，恢复 GSP/HDCP）
生成显示VBIOS.cmd                          用原版 40HX VBIOS 生成 V19（也支持 v17/v16；显示只接受 V19）
收集EFI日志.cmd                            收 ESP 日志、driver.txt、display-status.txt（只读，出 zip）
MBR转GPT.cmd                              MBR 系统盘转 GPT（mbr2gpt 官方工具的安全包装）
scripts\
   一键解锁40HX.ps1                       双路线流程引擎：体检/残留体检/切换门禁/部署/自动卸载 NVIDIA 显示驱动/安装后验证/收尾/状态文件/修复/撤销/卸载
   降级到GEN2.ps1                         降级到 Gen2-only 的独立实现（正常 Windows 启动即可运行）
   解锁状态检查.ps1                       只读状态检查实现
   显示补丁迁移.ps1                       显示输出启用/恢复实现（调用上游安装器）
   生成显示VBIOS.ps1                      PowerShell 移植的 VBIOS 生成实现（MIT；见 payload\vbios\LICENSE）
   收集EFI日志.ps1                        收 ESP 日志实现
   MBR转GPT.ps1                          MBR→GPT 转换实现
README.md / 排查指引.md                    说明 / 按现象与退出码排查（v3.2.1 双 PCIe 模式）
payload\gen3\                              v3.2.1：40HXInstaller.exe（CLI-only）/ files\40HXUNLK.EFI / display\ / EFI_RECOVERY.md / SHA256SUMS（Check/Uninstaller 已移除）
```

> 旧 Gen2 的 `Install-40HXUnlock.ps1`、`工具-测试与修复\`、`归档-旧版本\`、`文档\`、`GSP体检.cmd`、`一键诊断.cmd`、`payload\drivers\`、`payload\windows\` 等已移到仓库 `archive/移出一键包-20261224/`。旧方案的完整包在 `archive/oneclick-旧Gen2-20261219a/`。

## 卸载与旧版本迁移

双击 `一键卸载.cmd` → 确认 → UAC。它调用 `40HXInstaller.exe -uninstall -y -lang zh`（上游内置卸载），并清理旧的 `CMP40HX Gen2 PostBind` / `40HX PCIe Gen2 Bring-up` 任务和旧 Gen2 ReBAR 启动项；成功时先写入 `state\uninstalled.marker`，再删除本包 `state\unlock-state.json`；marker 写入失败会保留 state 并按卸载未完成返回（下次**完全关机再开机**后才允许重装/安全跨路线；同一启动内重装会被 `uninstall-coldboot` 阻止）。
**卸载流程会删除 `\EFI\40HX\DEVID.CFG`**：官方驱动 + DEVID 模式下，卸载后下次开机设备回到 1F0B，官方驱动不再绑定；需重装 1F0B 驱动，显示输出要在重装驱动后重新启用。显示输出可用 `恢复显示设置.cmd` 单独关闭。

**旧 ReBAR 链 / 旧合并 EFI 不再支持**：使用过旧链（`state\rebar-chain.applied`）或旧合并 EFI 的用户，请先运行 `一键卸载.cmd`，**完全关机**后再解压并重装新包；本包不再提供旧链回滚脚本。若旧链改写过 Windows Boot Manager 导致卸载/重装后仍异常，需要旧包的回滚脚本或手动修复引导（不在新包支持范围）。

## 残留体检与安装后验证

- 每次运行入口和 `-Choice check` 都会扫描：固件启动项、BCD、计划任务、服务/内核驱动、Run/RunOnce、启动文件夹、ESP 引导文件、旧显示键。只检查会影响解锁的位置，不扫描全盘；只放在硬盘上的旧脚本不会自动运行，不需要清理。
- **自动清理**：已知自研旧项（旧 Gen2 ReBAR 启动项、旧 Gen2 计划任务、旧稳定副本等）在部署/收尾/卸载时自动清理；旧任务/启动项会先备份到 `backup-EFI\` / `backup-residue\`。清理或备份失败会中止安装/卸载，不会先改 EFI/DEVID 再报错。
- **确认后禁用**：第三方可能冲突的计划任务、服务、内核驱动、Run/RunOnce、启动文件夹项，会列出名称和路径，输入 `y` 后才禁用；只禁用/改名/从启动顺序移除，不删除，备份和 `恢复说明.txt` 在 `backup-residue\`。非交互模式（`-Yes`）遇到这类项不会静默禁用；高级维护需显式加 `-CleanResidue`。
- **阻止并给指引**：旧显示键（需 DDU 重装当前驱动）、旧 ReBAR 引导链（`bootwin1.efi`、BCD `Windows Direct`、`state\rebar-chain.applied`）、自定义 BCD EFI 路径、Boot/System 级驱动。红色项需先人工处理，脚本不会自动清理。
- **安装后验证**：安装成功后重新读取 ESP/固件/任务/残留，核对两条 EFI、DEVID.CFG、REBAR.CFG、PCIe 登录任务、对应模式的 `RMPcieLinkSpeed`（Gen3=0x5，Gen2-only 非 0x5）、40HX Unlock 启动顺序和残留清理结果；任何一项不符按 `verify-failed` 退出，状态保持在 `deploying`，下次同路线运行会重新部署。
- 管理员运行时，体检枚举（计划任务/服务/驱动/启动项/BCD/固件启动项）失败会按“体检不完整”阻止，不会假装通过（非管理员只读检查仅提示）；正式安装前先检查 MBR/Secure Boot 等阻塞项，已知阻塞时不会先禁用第三方项。
- 局限：本包不扫描任意未知第三方工具、不检查全盘文件；如果某个工具不使用上述自动运行/引导位置且名称也不含 `40HX/CMP40HX/Gen3/ReBAR/WinRing0/inpoutx64/unlock` 等特征，可能检测不到。改过 VBIOS/固件的工具不在软件自动修复范围。
- 备份/恢复：`backup-residue\residue-<时间>\` 内有 `restore.json`、任务 XML、Boot#### 变量备份和 `恢复说明.txt`；恢复命令仅供参考，需要管理员执行。

## 常见问题

**Gen3 进系统蓝屏 / 掉卡（GPU is lost）**

启动时按启动菜单键（常见 F11）选标准 `Windows Boot Manager`（不跑码；**不要选** `UEFI: <磁盘名>` 设备项或 `40HX Unlock`，这两者都会执行 40HX EFI）进入系统；运行 `降级到GEN2.cmd`（需管理员且 ESP 已是本包 v3.2.1 EFI）。它只清 `RMPcieLinkSpeed=0x5`、把登录任务改成 `-gen2-only`，不改 EFI/DEVID/ReBAR/显示；之后完全关机，再开机让默认启动链跑码（不需要手动选 40HX Unlock）。不要再请求 Gen3。

**部署到一半想切换到另一个路线，会出问题吗？**

脚本会识别 state 的 `route`/`phase`：

- **跨路线（上次按 A、这次按 B）不会自动重写**，直接以 `switch-blocked` 阻止，并给出固定步骤：`一键卸载.cmd` → **完全关机** → 重新双击 B 入口。这样不会把半成品当成已部署，也不会让不懂技术的用户来回切。
- **同一路线**的 `phase=deploying` 再次运行会在同路线重新部署并覆盖（用于上次失败的恢复）；它不会被当成已部署去收尾。
- state 缺失但 ESP 上/`DEVID.CFG` 显示是另一路线时，必须存在 `一键卸载.cmd` 成功写入的 `state\uninstalled.marker`、且已完全关机再开机，才允许按当前入口覆盖并提示；没有标记按 `switch-blocked` 阻止，同一启动内则按 `uninstall-coldboot` 阻止，避免新包目录或手工删 state 绕过防切换。
- 高级维护才可用 ps1 的 `-AllowRouteSwitch` 强制跨路线；状态会记录 `switchedAtBootTime`，同一次启动内第二次切换会被 `switch-same-boot` 阻止，必须先完全关机。`-SkipDriverRemoval` 可跳过官方路线部署末尾的驱动自动卸载（测试或手动 DDU 用）。

卸载后如需装新路线，仍要按新路线安装匹配驱动（原生 1F0B 魔改驱动 / 官方驱动），并先接好核显/备用显示。

**Secure Boot 开着**

v3 EFI 没有签名，固件不会执行它，所以必须先在 BIOS 里关闭 Secure Boot（老华硕选 `Other OS`）。

**PCIe 登录任务已注册，但链路没到所选模式（Gen3 应到 Gen3，Gen2-only 应到 Gen2）**

1. 确认已经**完全关机**再开机（不是重启）；
2. 登录后等待至少 15 秒，任务要等 `nvlddmkm` 就绪；
3. 检查 BIOS：该 x16 槽 PCIe 速率不要锁 Gen1，Above 4G 建议开，CSM/Fast Boot 关闭；
4. 运行 `40HXInstaller.exe -gen3-status -lang zh` 看 RM 报的当前/最大链路，并核对任务动作（Gen3=`-gen3`，Gen2-only=`-gen2-only`）与 `RMPcieLinkSpeed`（Gen3=0x5，Gen2-only 非 0x5）；
5. 如果最大链路低于所选模式（Gen2-only 应到 Gen2，Gen3 应到 Gen3），说明这次开机没有执行 v3 EFI：检查本包启动链（`40HX Unlock` 直启项、标准 `Windows Boot Manager` 回退项、`\EFI\Boot\bootx64.efi` 是否为 40HX）、Secure Boot、CSM，以及是否真的冷启动了；
6. **部分微星主板固件不显示/不执行自定义 UEFI 启动项**：本包会创建/复用 40HX 直启项，安装器同时把 `\EFI\Boot\bootx64.efi` 设为 40HX，默认冷启动由设备项或直启项跑码；标准 Windows Boot Manager 不改写，保留作回退，不需要手工改 BootOrder。旧版手工 `bcdedit /set {bootmgr} path \EFI\40HX\40HXUNLK.EFI` 只改 BCD 路径，不能单独替代当前自写链；手动回退把该 path 设回 `\EFI\Microsoft\Boot\bootmgfw.efi`。实测板：MSI Z370-A PRO（BIOS 2.D3）。F11 中的 `UEFI: <磁盘名>` 是设备项，会走 bootx64=40HX，不能当 Windows 回退；回退选 `Windows Boot Manager`。
7. 仍不行时，先运行 `恢复GEN2或GEN3.cmd`（按当前模式）；若提示 EFI 不一致或旧版部署，请用对应的一键解锁入口重新部署 v3.2.1。若当前是 Gen3 且已被证实会 0x40/蓝屏，不要修 Gen3，正常启动后运行 `降级到GEN2.cmd`。

**驱动重装后第一次修 Gen3，当场仍 max=Gen2（下一次启动才生效）**

驱动重装后 `40HXInstaller.exe -status` 可能显示 `RMPcieLinkSpeed: absent`、链路 `Gen1 x16 (max Gen2)`。运行 `恢复GEN2或GEN3.cmd`（按当前模式；Gen3 模式会写回 `RMPcieLinkSpeed=0x5`）或自动收尾；但同一次启动里立即执行 `-gen3` 仍可能返回 `max=Gen2, cap=Gen2`——Windows 策略已经写进去了，当前已加载的 NVIDIA 驱动/RM 还没加载它，所以当场切不过去。这不代表修复没写进去，也不需要反复 DDU 或反复点修复。Gen2-only 模式不需要 0x5。按提示**完全关机再开机**，登录后等约 15 秒让登录任务重试。

> 更早的 `0x56` 是另一阶段的问题：旧 v317 显示键还在时 RM 报 `cap=Gen3` 但 `SET_PCIE_SPEED` 被拒（`0x56`）；DDU 清掉旧显示键并重装驱动后才进入 `max=Gen2` 这一段。两个错误不要混在一起；`RM` 还没报 Gen3 时，反复点修复或重复 `-gen3` 不能凭空补出能力。

**从 v3.2.0 升级 / 旧 v317 显示键残留导致 Gen3 报 `0x56` 或 `max=Gen2`**

如果此前用过旧版 v317 显示补丁，类键里会留下 `vbios`/旧 RM 键；Gen3 请求可能返回 `SET_PCIE_SPEED ... 0x56`，或重装驱动后只重启会看到 RM 报 `max=Gen2`。处理：先用 DDU 卸载并重装当前官方 NVIDIA 驱动（显示器接核显/备用输出），然后**完全关机再开机**，等待登录任务。如果这张卡/平台已被证实 Gen3 会 0x40 掉驱动或进系统蓝屏：不要继续修 Gen3，启动时按启动菜单键（常见 F11）选标准 `Windows Boot Manager`（不跑码；**不要选** `UEFI: <磁盘名>` 设备项或 `40HX Unlock`，这两者都会执行 40HX EFI）进系统后运行 `降级到GEN2.cmd`。

**状态检查显示 `NVIDIA 驱动: 没起来（nvidia-smi 报告 No devices were found）`**

这表示 NVIDIA 驱动/RM 没把卡枚举出来，常见于：还没装匹配当前设备 ID 的驱动、驱动卸载之后没装回、或混用过别的解锁工具/模式。此时 `算力解锁 (SS0)`、`PCIe 链路` 读不到都不能当作 EFI 没跑；先卸干净（40HX 仍为 `1F0B` 时，官方入口首次部署会自动卸载显示驱动；已换 ID 或自动卸载失败时用 DDU 兜底），再只装一种匹配当前 ID 的驱动，确认 `nvidia-smi` 能看到卡，再回来查 PCIe。设备状态码 0 也可能是绑了系统基本显示驱动。

**体检提示 `ESP EFI: [注意] ... 与包内 v3.2.1 不一致`**

ESP 上 `\EFI\40HX\40HXUNLK.EFI` 或 `\EFI\Boot\bootx64.efi` 被旧版/第三方解锁工具写过。先停用/卸载其他工具和驱动改动，再用对应的一键解锁入口重新部署（原生入口 / 官方入口）覆盖两条路径；只跑 `恢复GEN2或GEN3.cmd` 会因 EFI 校验不一致而失败。收集日志发回时看 `hashes.txt` 的 `EXPECTED v3.2.1` 行。

**启用显示报 `refusing to overwrite existing vbios` / 体检提示“旧版显示配置”**

旧版 v317 在驱动类键里留下 `vbios`（可能还有 16 个 RM 键），v3.2.1 不会覆盖。先用 DDU 卸载并重装当前 NVIDIA 驱动（显示器接核显/备用输出），再运行 `显示补丁迁移.cmd`（会关闭 GSP）；不要直接改旧注册表值硬覆盖。

**解锁显示输出后直连显示器闪屏**

用独立的 [40HX Control Panel](https://github.com/nie2100/40hx-control-panel)（v1.2.2，不随本包分发，需另行下载）：管理员运行 → “核心频率下限 (MHz)”设为 900（面板默认值）→ 点“应用”；需要登录后自动保持可勾“开机保持”。面板支持功耗、核心频率下限/固定、风扇下限/固定转速、显存频率/实时 RPM、显示接口诊断与连接日志，以及可选的 V19 显存恒频 7001 MHz 补丁（默认不应用；切换 DEVID、重跑一键包或升级驱动前先撤销并重启）。面板提示把核心下限 900 用于缓解低功耗档位切换造成的闪屏/顿挫；控制面板不是解锁工具。

**设备管理器代码 43 / 开机黑屏一阵**

设备管理器 → 显示适配器 → 右键 `CMP 40HX` → **禁用设备** → 停 3~5 秒 → **启用设备**，然后**完全关机再开机**，再跑 `解锁状态检查.bat` 复核。其它状态码含义见 `排查指引.md` §4。

**算力没解锁 / 实测算力偏低**

双击 `解锁状态检查.bat`：红色「算力解锁」或红色「算力检查（实测）」都表示没满血。v3 EFI 每次开机都会重写 `SS0/SS1`；如果 EFI 没执行算力就不会解锁 —— 按上面的启动链 / Secure Boot / **完全关机**检查。

**ReBAR 没到 8192 MiB**

先确认 BIOS：`Above 4G memory/Crypto Currency mining` 与 **`Re-Size BAR Support` 都开了**（见「前提」）。其次确认首次部署时选了**选项 1 或 3**（带 ReBAR）；选项 2/4 不启用 ReBAR。若仍失败，检查 BIOS、CSM 是否关闭、有没有空闲的 64 位 MMIO 窗口。仍失败时运行 `收集EFI日志.cmd`，EFI 日志会有 ReBAR 的 BEGIN/RESULT 和具体失败原因。旧的合并/链式 ReBAR 方案已退役。

---

## 来源与许可

- **Gen3/Gen2 安装器 / EFI / ReBAR / 显示输出**：`CMP40HX-Windows-v3.2.1`（Cyridd/cmpunlocker，MIT；见 `payload\gen3\README.md`、`payload\gen3\FORK_CHANGES.md` 与 `THIRD_PARTY.md`）。包内使用上游 v3.2.1 内置 EFI；安装器基于上游 v3.2.1 源码在本地重建（中文用户名任务解析修复，见 `THIRD_PARTY.md` 与仓库 `installer/`）。
- **显示 VBIOS 生成**：`scripts\生成显示VBIOS.ps1` 是 `cat3399/cmp40hx-display-unlock` 的 `poc/vbios/patch_vbios.py` 的 PowerShell 移植（MIT；原脚本 Copyright (c) 2026 cat3399 and contributors，移植 Copyright (c) 2026 nie2100）；MIT 全文见 `payload\vbios\LICENSE`，上游 `display\LICENSE` 也随包附带。本包不分发原版或成品 VBIOS。`显示补丁迁移.ps1` 通过 NvAPI 读取当前运行 VBIOS，生成 V19 后调用上游 `-display-enable`/`-display-enable-swap`；本包不随包分发 nvapi64.dll/nvflash64.exe。
- **旧 Gen2 方案与早期 OnlyEFI**：`PZH1gdmu/CMP40HX-Unlock`、`BardKing-CN/CMP40HX-Unlock-OnlyEFI`（MIT；历史保留，新入口不再使用）。
- 本包自己的双入口/状态机/体检/备份/日志/清理脚本：见 `LICENSE` 与 `THIRD_PARTY.md`。
