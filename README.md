# CMP 40HX 一键解锁（算力 + PCIe Gen3 x16 + ReBAR 8 GiB + RT core + +2 SM + DP/DVI显示输出解锁）

> **三步**：解压 → 双击 `一键解锁40HX.bat`（先只读体检，再让你选）→ **完全关机**再开机
> → 登录后等约 15 秒 → 双击 `解锁状态检查.bat` 看结论（绿=解锁成功 / 红=未解锁未达标 / 黄=未开启未实测）。

## 官方驱动 + DEVID（选项 2/5）——先看这里

> **想换官方 NVIDIA 驱动，就选 2（带 ReBAR）或 5（不带 ReBAR）。** 这是很多人最终会选的路线，也是步骤最多的一条；建议先按下面顺序操作。完整细节和故障排查见 [官方驱动 + DEVID 换 ID（选项 2/5）](oneclick/README.md#官方驱动--devid-换-id选项-25)。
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

> **2026-12-25k（当前版本）**：新增 PowerShell 移植 `生成显示VBIOS.ps1`，并用 `官方驱动收尾.cmd` 把官方驱动收尾压成一步：自动 Gen3 + 显示输出解锁（直接接受原版 40HX VBIOS，327KB 或 1MB 整颗备份自动生成 V19 并迁移）；2/5 官方流程改为“准备 + 6 步”。MIT 许可与上游署名见 `payload\vbios\LICENSE`、`LICENSE`、`THIRD_PARTY.md`。安装逻辑、菜单编号、EFI、Installer 未变。
>
> **2026-12-25j**：标题改为 **DP/DVI显示输出解锁**；2/5 流程用词更正——第 6 步改为“重跑一键解锁选 3（或 一键修复Gen3.cmd）”，第 7 步改为“需要解锁 DP、DVI 输出口的，运行 显示补丁迁移.cmd”；补 **J5 DVI 口解锁后实际输出 HDMI 2.0 信号，接 HDMI 显示器需要 DVI→HDMI 转接头**。脚本同步更新；安装逻辑、菜单编号、EFI 与 `40HXInstaller.exe` 未变。
>
> **2026-12-25i**：README 顶部新增“官方驱动 + DEVID（选项 2/5）——先看这里”完整流程；一键解锁脚本在选 2/5 前、安装后和“下一步-重启后看这里.txt”里都输出同样的准备 + 8 步指引。安装逻辑、菜单编号、EFI 与 `40HXInstaller.exe` 未变。
>
> **2026-12-25h**：文档标题补充 **J5/J1 显示输出解锁**（7-Gate 显示探针；需 V17/V19 Windows 侧覆盖，另见“解锁什么”和“怎么确认成功”）；脚本、菜单、EFI 与 `40HXInstaller.exe` 与 v20261225g 相同。
>
> **2026-12-25g**：文档更正——**RT core 数量 = 有效 SM 数**：健康芯片 `sms=36` 时 36 个，缺陷 TPC 保持 `sms=34` 时为 34 个；上游文档中的“34 个”来自 34 SM 样本。脚本、菜单、EFI 与 `40HXInstaller.exe` 与 v20261225f 相同。
>
> **2026-12-25f**：发布包精简——移除 `40HXCheck.exe`（自检改用 `解锁状态检查.bat`）与 `40HXUninstaller.exe`（卸载改用 `40HXInstaller.exe -uninstall`，主入口仍是 `一键卸载.cmd`）；6 个根目录 `.ps1` 收进 `scripts\`（`.bat`/`.cmd` 入口留在根）；**恢复 `MBR转GPT.cmd`**（封装微软 `mbr2gpt`，脚本在 `scripts\`），并在体检中增加系统盘 MBR/GPT 检测与转换风险提示；同时清理未使用的 GSP 残留字段。菜单、EFI 与 `40HXInstaller.exe` 未变，zip 约 3.9 MB。
>
> **2026-12-25e**：更正 J1 显示说明——**J1 原生 DP 直连 4K60（594 MHz）已验证**；当前实时拓扑为 J1→HD TO USB DP 4K60 + J5 HDMI→TCL 4K60。菜单、脚本、工具与 v317 EFI 与 v20261225d 相同。
>
> **2026-12-25d**：安装菜单已精简为 5 项（1 原生+ReBAR、2 DEVID+ReBAR、3 只修 Gen3、4 原生无 ReBAR、5 DEVID 无 ReBAR）；旧编号映射和 DDU 流程见“安装”。
>
> 当前自定义 EFI（`oneclick/payload/gen3-custom/40HXUNLK.EFI`）：sha256
> `eb73d5ddcbb48e4f0b9f9e72e8f1f4269864340378491848dea2d16bc6b2652b`，513,024 B。
> 由 Cyridd/cmpunlocker v3.0.0 基线合入 v3.1.5（TTU/RT core、+2 SM、speed-select、DEVID）+ cat3399 7-Gate 显示补丁 +
> 本仓库的 ReBAR 顺序修复与 **port_tls（1F06/1F07 换 ID 后仍播种端口 TLS）** 合并编译。

---

## 下载

| 你要什么 | 怎么拿 |
|---|---|
| **一键包（装机器只用它）** | [点此下载 `40hx-oneclick.zip`](https://github.com/nie2100/40hx-unlock-recovery/releases/latest/download/40hx-oneclick.zip)（约 3.9 MB）→ 解压 → 双击 `一键解锁40HX.bat` |
| 整个仓库（原理、证据、旧方案归档） | GitHub 首页绿色 `Code` → `Download ZIP`；装机器只用其中 `oneclick/` 这一层 |
| 国内下载慢 | 链接前加镜像前缀 `https://ghfast.top/`，如 `https://ghfast.top/https://github.com/nie2100/40hx-unlock-recovery/releases/latest/download/40hx-oneclick.zip` |

> 一键包 sha256 写在对应 Release 说明里，下载后可自行核对。

---

## 解锁什么

以下修改都由 ESP 上的 `\EFI\40HX\40HXUNLK.EFI` 在**每次开机时**临时写入（易失；不刷 VBIOS、不写 fuse、不加载第三方内核驱动）：

| 功能 | 解锁前 | 解锁后 |
|---|---|---|
| 算力（SS0/SS1） | 矿卡锁态 | `SS0=0x88888888`，FP32 约 1.9 → 8.3 TFLOPS |
| PCIe 链路 | Gen1 x16 | Gen3 x16（8 GT/s；Windows 登录任务请求链路训练） |
| ReBAR | BAR1 64 MiB | 8 GiB（可选，实验性） |
| RT core | 0 | 与有效 SM 数一致：`sms=36` → 36 个、`sms=34` → 34 个（`OPT_SM_TTU_EN=1`，DirectX 12 Ultimate / 12_2） |
| SM / CUDA cores | 34 SM / 2176 | 36 SM / 2304（**仅非缺陷芯片**；缺陷 TPC 保持禁用，仍 34 SM） |
| 显示输出（仅 ASUS CG161P 等带接口的板） | 无 | 7-Gate 显示探针 + J5 DVI-D / J1 DP；J5 DVI 口实际输出 HDMI 2.0 信号，接 HDMI 显示器需 DVI→HDMI 转接头；Windows 侧还需用原版 VBIOS 生成 V19 并写注册表覆盖（**J1 原生 DP 直连 4K60 已验证；J1 DP 实测支持热插拔**） |
| 官方驱动 + DEVID（选项 2/5） | 1F0B / 魔改驱动 | 换 ID 为 1F07（RTX 2070，36 SM）或 1F06（RTX 2060 SUPER，34 SM），装官方 NVIDIA 驱动 + 算力 + Gen3（可选 ReBAR）；先接核显/备用显示再冷启动，换 ID 后先用 DDU 卸旧驱动再装官方驱动 |

> `+2 SM` 是否成功取决于芯片的 TPC 缺陷位，EFI 自动判断：日志里 `tpc_unlk=1 sms=36` = 开核成功；
> `sms=34` = 这颗芯片的 TPC 有缺陷，EFI 按设计保持禁用（不是失败）。
>
> **RT core 数量与 SM 数一一对应**：Turing 每个 SM 配 1 个 RT core。`sms=36` 时应有 36 个 RT core；`sms=34` 时 34 个。上游 v3.1.5 文档里的“34 个”是 34 SM 样本的实测值，不能直接套到 +2 SM 成功的健康芯片上；旧版表格固定写 34 不准确，本版已更正。
>
>
> **光追与 DX12 Feature Level 12_2**：RT core 提供硬件光线追踪（光追）；DX12 Feature Level 12_2（DX12 Ultimate）是 Windows API 特性等级，包含光追以及 Mesh Shader、VRS 等。本包开启 RT core 后 `dxdiag` 可报告 12_2；两者相关但不等同。
>
> 显示解锁的 J5/J1 已在本机 ASUS CMP 40HX 验证（Windows 侧启用 cat3399 的 V17/V19 VBIOS 覆盖 + 16 个 RM 键）：
> J5 DVI→HDMI 4K60 可用（DVI 口实际输出 HDMI 2.0 信号，需 DVI→HDMI 转接头）；**J1 原生 DP 直连 4K60（594 MHz）已验证**（Windows + V19，实测 0 次 HPD 掉线）；当前实时拓扑为 J5→TCL HDMI 4K60（594 MHz）与 J1→HD TO USB DP 4K60（297 MHz）同时活动；本机实测 **J1 DP 支持热插拔**（拔掉再插上系统可识别）。本包只内置 EFI 的 7-Gate 探针；**不内置成品 VBIOS**，提供 `官方驱动收尾.cmd`（自动完成 Gen3 + 用原版 VBIOS 生成/迁移 V19）
> VBIOS 与 16 个 RM 键迁移到当前活动显示类键（换 ID 或重装官方驱动后类键会重建）。上游资料见
> [cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock)。

---

## 前提

| 项 | 要求 |
|---|---|
| 系统 | 真机 Windows，UEFI + GPT；**系统盘若为 MBR，先用根目录 `MBR转GPT.cmd` 转 GPT**（见下） |
| Secure Boot | **必须关闭**（EFI 未签名；开着会静默不执行） |
| BIOS | **Above 4G Decoding = Enabled**；要 ReBAR 还要 **Re-Size BAR Support = Enabled**；CSM / Fast Boot 建议 Disabled；x16 槽 PCIe 速率设 Auto |
| BitLocker | 关闭或暂停（改 ESP/启动项时避免恢复密钥） |
| 显卡 | CMP 40HX。原生模式：`10DE:1F0B` + 1F0B 驱动（魔改 621.72 实测）；官方模式（选项 2/5）：DEVID 换 ID 成 `10DE:1F07` / `1F06` + 官方 NVIDIA 驱动 621.01+（本机 621.14 实测）；换 ID 冷启动后先用 DDU 卸载旧 NVIDIA/魔改驱动，再装官方驱动 |
| 显示 | 官方驱动模式下，换 ID 前先把显示器接主板核显/备用输出；换 ID 后 40HX 在装官方驱动前是状态码 28（3D 视频控制器），无法出图。需要解锁 DP、DVI 输出口的，装完官方驱动后运行 `官方驱动收尾.cmd`（自动生成 V19 并迁移） |
| GSP | 驱动默认即可（`EnableGpuFirmware=1/0` 都实测可用；本包不再强制改它） |
| 快速启动 | 安装时会自动关闭 |
| 安全软件 | 允许写 ESP/固件启动项；如被拦截，把本包目录与 `payload\gen3` 加进信任区 |

> **MBR 系统盘怎么办？** 当前解锁要求系统盘 GPT + UEFI 引导。**一键脚本体检会检测系统盘分区样式；发现 MBR 会阻塞安装，并在体检末尾显示 `MBR转GPT.cmd` 的使用指引和风险提示。** MBR 盘用根目录 **`MBR转GPT.cmd`**（封装微软官方 `mbr2gpt`）：先预检 + `/validate`，校验不过不改盘；转换完成后重启进 BIOS，把引导模式从 Legacy/CSM 改成 UEFI、Secure Boot 保持关闭，能进 Windows 后再跑 `一键解锁40HX.bat`。转换通常保留数据，但仍有风险：**先备份重要数据，暂停/关闭 BitLocker**；系统盘 >3 个分区或 C: 空间不足时工具会在预检拒绝，别强行转换。

> BIOS 里没有 Above 4G Decoding 的板子可跳过该项，但 ReBAR 8 GiB 需要它。**实测（MSI Z370-A PRO + BIOS 2.D3）：
> 只开 Above 4G 时 64 位 MMIO 窗口只有约 2 GiB，放不下 8 GiB BAR1；把 `Re-Size BAR Support` 也设为
> Enabled 后窗口才够大（EFI 首次选址 `0x400000000`，`attempt=0`）**。EFI 失败会自证并回滚，系统照常启动。
>
> Gen3 / ReBAR / RT / +2 SM 依赖平台、BIOS 和驱动；上游只在特定显卡/平台/驱动上做过完整验证，本包不能
> 保证所有组合都成功。失败时请保留 `logs\Gen3-*.log` 和 `%LOCALAPPDATA%\40HXUnlock\logs\`。

---

## 安装

1. 把解压出来的文件夹整个拷到装 40HX 的电脑上（例如 `D:\40hx-oneclick`）。
2. 双击 **`一键解锁40HX.bat`**（唯一入口）：先只读体检，再让你选：

| 选项 | 做什么 |
|---|---|
| **1** | **原生 1F0B + ReBAR 8 GiB**（需已装 1F0B 魔改驱动）：算力 + Gen3 + RT/光追（DX12 Feature Level 12_2）+ +2 SM（仅非缺陷）+ 7-Gate 显示探针（v317 EFI；`-rebar`） |
| **2** | **DEVID 换 ID（官方驱动）+ ReBAR 8 GiB**：换 ID 成 1F07/1F06；冷启动后先用 DDU 卸旧 NVIDIA/魔改驱动，再装官方驱动；算力 + Gen3 + RT/光追 + 开核 + 7-Gate |
| **3** | 只修 Windows 侧 Gen3 设置（`GEN3.CFG` + `RMPcieLinkSpeed=0x5` + 登录任务）；要求 ESP 已是 v317 EFI；不改 EFI/ID/ReBAR。**官方驱动装好后必选一次** |
| **4** | **原生 1F0B（不启用 ReBAR）**（需已装 1F0B 魔改驱动）：算力 + Gen3 + RT/光追 + +2 SM + 7-Gate |
| **5** | **DEVID 换 ID（官方驱动，不启用 ReBAR）**：流程同 2，但不启用 ReBAR |
| **r / u / x** | 只体检 / 撤销 ReBAR（保留算力与 Gen3）/ 先去 BIOS 改设置 |
| **其它** | 强制安装：批处理在选项号后加 `force`（如 `1 force`），或 ps1 用 `-Force`；有阻塞项时会跳过体检劝退（v3 安装器/BIOS 前提仍可能失败）；旧 ReBAR 链/手动合并 EFI 已移出菜单，需要时直接运行对应 `.cmd` |

> 旧版编号 → 新版：旧 2→新 1，旧 7→新 2，旧 3→新 3，旧 1→新 4，旧 6→新 5；旧 4/5（旧链/手动合并）改由对应 `.cmd` 单独运行。
> **2/5 换 ID 冷启动后，先用 DDU 完全卸载旧 NVIDIA/魔改驱动，再装官方 NVIDIA 驱动（上游流程）；不要直接覆盖安装。** 1/4 原生选项会关闭 DEVID；如果当前是 1F07 官方模式，会先提示切回 1F0B 没有正向收益，确认后才执行。


   直接回车 = 采纳推荐项。首次约 1 分钟，会弹管理员授权。
3. **完全关机再开机**（开始菜单 → 关机，不是“重启”，最好拔掉电源线等 10 秒）；开机会先闪一段
   40HX 解锁固件的跑码界面 → 进 Windows **等约 15 秒** → 双击 **`解锁状态检查.bat`**。

> 选项 1/2/4/5 都调用 `payload\gen3\40HXInstaller.exe -y -efi payload\gen3-custom\40HXUNLK.EFI`：写
> `\EFI\40HX\40HXUNLK.EFI`、更新 `\EFI\Boot\bootx64.efi` 兜底（原文件备份为 `bootx64.efi.40hx.bak`）、
> 注册/更新 `40HX Unlock` 启动项并置首位、注册登录任务 `40HX PCIe Gen3 Bring-up`（登录后约 15 秒运行）、
> 写 `RMPcieLinkSpeed=0x5` 与 `GEN3.CFG`、关闭快速启动、清理旧 Gen2 残留。选项 1/2 再传 `-rebar`；选项 2/5 再传 `-devid-swap`，选项 1/4 再传 `-nodevid-swap`。
> 选项 3 之后需要传 `-efi`（本包 `一键修复Gen3.cmd` 已自动传）用 `-gen3-enable` 补设置。
>
> 选项 2/5 的官方驱动流程详见 [`oneclick/README.md`](oneclick/README.md#官方驱动--devid-换-id选项-25)：换 ID（完全关机）→ DDU 卸载旧驱动 → 装官方驱动 →
> 运行 `官方驱动收尾.cmd`（自动修复 Gen3，并用原版 VBIOS 生成/迁移 V19 显示覆盖）→ 完全关机再开机 → 解锁状态检查。

> **为什么仍保留 `40HXInstaller.exe`？** `40HXUNLK.EFI` 只是开机阶段执行的 v317 EFI；Windows 侧写 ESP、更新 `bootx64.efi`、注册并置首固件启动项、注册 Gen3 登录任务、写注册表/RM 配置、切换 DEVID/ReBAR 与内置 `-uninstall`，都由这个安装引擎完成。彻底移除它需要重写整套部署/卸载逻辑，本版不移除。

---

## 怎么确认成功

| 检查 | 怎么查 | 期望 |
|---|---|---|
| 快捷状态 | 右键 `解锁状态检查.bat` → 以管理员身份运行（只读；非管理员运行时可能把 Gen3 任务读成未注册） | 绿=解锁成功项 / 红=未解锁未达标项 / 黄=未开启未实测项；含 设备状态码 / 算力解锁 unlocked=true / PCIe 最大 Gen3 且宽度 x16 / ReBAR BAR1 8192 / Gen3 任务 / RMPcieLinkSpeed 0x5 / 算力实测（FP32≥7.0、FP16≥13、Tensor≥40、显存≥330）/ PCIe 带宽实测（H2D/D2H ≥9 GB/s）；末尾 `==== 结论 ====` 行 |
| 官方状态 | 管理员：`payload\gen3\40HXInstaller.exe -status -lang zh` | `GPU 40HX detected: true`、`PCIe Gen3 x16 (max Gen3) | BAR1 8192 MiB | dp4a=… TOPS WMMA_FP16=… TFLOPS unlocked=true` |
| 官方驱动 + DEVID | `解锁状态检查.bat` 的设备 ID/驱动行 | 设备 ID `1F07`（RTX 2070，36 SM）或 `1F06`（RTX 2060 SUPER，34 SM）；官方驱动版本；状态码 0；日志有 `devid_swap=true devid=1f07` 与 `port_tls=true` |
| ReBAR | `解锁状态检查.bat` 或 `nvidia-smi -q -d MEMORY` | BAR1 = 8192 MiB（未开是 64 MiB） |
| 开核 + RT core | ESP `\EFI\40HX\LOGS\` 最新 `L*.LOG`（或 `收集EFI日志.cmd`） | `GEN3_SHADOWS … ttu=1 ss_or=0 tpc_unlk=1 sms=36`、`DISPLAY_PROBE ran=true`；`sms=34` = 缺陷 TPC 保持 34 SM |
| Windows 侧开核/RT | `dxdiag` 看 Feature Levels；CUDA 查 `MULTIPROCESSOR_COUNT` | Feature Levels 含 `12_2`（RT/DXR）；SM 数 = 36（非缺陷芯片） |
| 开机 EFI 日志其它行 | ESP `\EFI\40HX\LOGS\L<最新>.LOG` | `CMPUNLOCKER-GEN3: RESULT Ok(())`、`CMPUNLOCKER-REBAR: RESULT Active BAR1=… attempt=N`、`SS0=Some(88888888)` |

> `nvidia-smi` 的 `pcie.link.gen.current` 空闲时可能显示 1（省电降速），**别当失败**；看最大链路、实测带宽或状态结论。
> v317 EFI 的日志 `GEN3_SHADOWS` 新增 `ttu` / `ss_or` / `tpc_unlk` / `sms` / `devid_swap` / `devid` 字段；没有这些字段或 `ttu=0` = 还是旧 EFI，
> 用选项 1/2/4/5 重新部署。
>
> **实测前请最小化 Chrome/浏览器，关闭视频、直播、游戏、渲染等 GPU 占用程序**：Chrome 开着实测会被拖低（本机曾占 GPU 33–36%）。
> v317 的 `scripts\解锁状态检查.ps1` 会检测 GPU 占用并自动等待最多 20 秒；最小化 Chrome 后本机实测 FP32 8.93 / FP16 17.18 / Tensor 71.28 TFLOPS、
> 显存 376.1 GB/s、H2D 12.29 / D2H 13.04 GB/s，全部达标。

---

## 实测机型

| 平台 | 配置 | 结果 |
|---|---|---|
| **ASUS CMP 40HX（官方驱动 + DEVID 1F07）**（2026-12-25，本包当前构建） | SUBSYS 8804；官方 621.14；v317 EFI；V19 显示覆盖；J1 DP 实测出图（支持热插拔） | `GEN3_SHADOWS … ttu=1 ss_or=0 tpc_unlk=1 sms=36 devid_swap=true devid=1f07`、`gpu_tls=true port_tls=true`、`DISPLAY_PROBE ran=true`；CUDA 36 SM / `12_2`；dp4a 34.1 TOPS / WMMA 70.2 TFLOPS；Gen3 x16、BAR1 8192 MiB；DP 冷启动正常；热插拔可识别；V19 + 16 RM 键迁移到 1F07 类键后显示正常 |
| **MSI Z370-A PRO (MS-7B48)**（2026-12-24） | BIOS `2.D3 Modified by dsanke`，Xeon E-2186G，PEG x16，驱动 621.72，VBIOS `90.06.67.00.04` | `CMPUNLOCKER-REBAR: RESULT Active … attempt=0`、`CMPUNLOCKER-GEN3: RESULT Ok(())`；`PCIe Gen3 x16 (max Gen3) | BAR1 8192 MiB | dp4a=24.7 TOPS WMMA_FP16=50.0 TFLOPS unlocked=true` |
| X99（2026-12-22，案例来源机） | 40HX + 当时版合并 EFI（sha256 `e80d4e9f…`，含 down-search 选址回退） | 该机首启在 `0xA00000000` 被仲裁拒绝（`ApertureRejected`），据此加入 down-search 回退；此行为案例来源记录，本仓库可复核的完整实机证据为上表 Z370 与 ASUS 两台 |

> Z370 的验证基于加入 +2 SM/RT/7-Gate 之前的合并 EFI（`e80d4e9f…`）；ASUS 机当前验证的是 v317（`eb73d5dd…`）。
> ASUS 旧 1F0B + 621.72 + `2fb5a8a3…` 的历史验证结果仍能在版本记录中查到；2026-12-24 的 Z370 记录在
> `archive/移出一键包-20261224/文档/Gen3+ReBAR-实机验证-20261224.md`；2026-12-25 的 ASUS 记录见 `oneclick/README.md` 版本记录与 Release 说明。

---

## 常见问题

| 现象 | 怎么办 |
|---|---|
| **开核 / RT 没生效或不显示那几行日志** | ① 看日志是否有 `GEN3_SHADOWS … ttu=1 …`：没有 = ESP 还是旧 EFI → 按当前模式重装（原生选 1/4，官方驱动选 2/5；旧手动辅助脚本仍可单独运行）；② `sms=34` = 芯片 TPC 缺陷，保持 34 SM（正常）；③ `DISPLAY_PROBE ran=true` 才是 7-Gate 已执行 |
| **ReBAR 没到 8192 MiB（BAR1 仍 64）** | ① 查 BIOS：`Above 4G memory/Crypto Currency mining` 与 `Re-Size BAR Support` 都开、CSM 关；改完完全关机再开；② 仍不行：`收集EFI日志.cmd` 看 `CMPUNLOCKER-REBAR: RESULT <原因>`（`ApertureRejected`/`NoWindow`/`XveRejected`） |
| **Gen3 任务已注册但最大链路还是 Gen2/Gen1；BIOS 看不到 `40HX Unlock`** | 部分微星固件不认自定义 UEFI 启动项（`{fwbootmgr} displayorder` 每次被改回只剩 `{bootmgr}`）。管理员执行 `bcdedit /set {bootmgr} path \EFI\40HX\40HXUNLK.EFI`（EFI 跑完自己 chainload `\EFI\Microsoft\Boot\bootmgfw.efi`）；回滚 `…path \EFI\Microsoft\Boot\bootmgfw.efi`。**当前 v317 包能识别这种启动链：BootOrder 第一项的路径是 40HXUNLK.EFI（Windows Boot Manager）即视为主链，不再要求单独的 `40HX Unlock` 项；Windows 更新/BCD 重置后需重设该 path** |
| **装完黑屏 1~2 分钟 / 设备管理器 40HX 代码 43** | `设备管理器 → 显示适配器 → 右键 40HX → 禁用设备 → 停 3~5 秒 → 启用设备` → 完全关机再开机 → 再跑 `解锁状态检查.bat` |
| **开机后算力又掉了 / ESP 没有本次开机的日志** | 这次开机解锁固件没被执行：确认 `40HX Unlock` 在启动顺序第一、Fast Boot 关、CSM 关、完全关机（不是重启） |
| **显示类键换了（换主板/换槽/换 ID/重装官方驱动后 max 只有 Gen2、任务 exit 1）** | Windows 会给新实例建新的显示类键。运行 `官方驱动收尾.cmd`（自动写新类键的 `RMPcieLinkSpeed=5`、重建任务，并把 VBIOS/16 个 RM 键迁到当前类键），最后完全关机。`EnableGpuFirmware=0/1` 都可正常解锁、Gen3、ReBAR，别反复改 |
| **7-Gate 跑了但显示器没画面 / J1 DP 没信号** | 本包 EFI 做显示探针；Windows 侧必须把用户的 V17/V19 VBIOS + 16 个 RM 键写到当前活动显示类键（换 ID/重装官方驱动后会重建）。先接回核显/备用输出，运行 `官方驱动收尾.cmd`（用你的原版 VBIOS 生成 V19 并迁移），然后完全关机。**J1 DP 实测支持热插拔**（拔掉再插上系统可识别）；若 J1 无信号，先检查显示器输入源/DP 线并等待几秒；J5 DVI→HDMI 是可用的备用输出（DVI 口输出 HDMI 2.0 信号，需 DVI→HDMI 转接头）。若换 ID 后还没有官方驱动，设备会是状态码 28，先装驱动。详见 `oneclick/README.md` 与 `cat3399/cmp40hx-display-unlock` |
| **开核 / RT 没生效或日志没有 `ttu`/`sms`** | 新包所有标准安装选项都会部署 v317；若仍没有这些字段，说明 ESP 上还是旧 v3.0.0/v315 EFI。重新运行 `一键解锁40HX.bat` 选 **1**、**2**、**4** 或 **5** 部署 v317；旧手动辅助脚本仍可单独运行 |
| **选 2/5 换 ID 后设备变成“3D 视频控制器”、代码 28** | 正常现象：旧 1F0B/魔改驱动不再绑定。先把显示器接核显/备用输出，完全关机再开机让 EFI 换 ID，然后用 **DDU 完全卸载旧 NVIDIA/魔改驱动** 再装官方驱动（本机 621.14 实测），再运行 `官方驱动收尾.cmd`，最后完全关机。`-nodevid-swap` 可回退（见下） |
| **状态检查算力/显存/带宽偏低（但解锁项是绿色）** | 先最小化 Chrome/浏览器并关闭视频、游戏、渲染等 GPU 占用程序；Chrome 开着会占 33–36% GPU，导致基准偏低。v317 状态检查会检测占用并等待最多 20 秒，仍占用时结果会提示不可按真实算力看 |
| **ACE 提示 / 游戏要“重启修复”** | 本方案不加载第三方驱动、不碰 ACE（旧 Gen2 方案才需要 ACE 修复，已归档） |
| **要远程排查/出报告** | 双击 `收集EFI日志.cmd`（只读，收 ESP 固件日志、`DEVID.CFG` 等出 zip）+ 截图 `解锁状态检查.bat` 输出发回；按现象/退出码查 `oneclick/排查指引.md` |

---

## 卸载 / 回退

双击 **`一键卸载.cmd`**（先回滚旧 ReBAR 链 / 合并 EFI，再用 `40HXInstaller.exe -uninstall` 并清理旧 Gen2 残留）；算力在下一次开机恢复
未解锁状态（本来每次开机临时写）。**官方驱动 + DEVID 模式下，卸载流程会删除 `\EFI\40HX\DEVID.CFG`**；下次开机 ID 回到 1F0B，
官方驱动不再绑定，需要重新安装 1F0B 驱动（并重新迁移显示覆盖）才能恢复显示/算力。

- 只关 ReBAR、保留算力与 Gen3：`一键解锁40HX.bat` 选 `u`。
- 恢复手动合并 EFI 之前的 v3 EFI：`恢复合并前EFI.cmd`（旧版选项 5 / 独立辅助脚本；当前 1/2/4/5 不走这层备份，重装/卸载即可）。
- 旧 ReBAR 链（旧版选项 4 / 单独运行 `启用旧ReBAR-Gen3.cmd`）回原生引导：`恢复Gen3原引导.cmd`。
- 只想改 Windows 侧 Gen3：`一键修复Gen3.cmd`。
- 关闭 DEVID 回 1F0B（官方模式回退）：管理员运行
  `payload\gen3\40HXInstaller.exe -nodevid-swap -lang zh -efi payload\gen3-custom\40HXUNLK.EFI`，完全关机再开机，
  再装回 1F0B/魔改驱动；如果用了 V17/V19 显示覆盖，需把显示补丁迁回 1F0B 类键（`显示补丁迁移.cmd` 会自动匹配当前设备）。
- 官方驱动收尾：`官方驱动收尾.cmd`（自动 Gen3 + 显示输出解锁：用你的原版 40HX VBIOS 生成/迁移 V19；底层也会调用 `显示补丁迁移.cmd`）。

---

## 仓库结构

```
README.md                       本文（项目总览）
oneclick/                       ★ 一键包（装机器只用这里）
   一键解锁40HX.bat            唯一入口：体检 + 菜单（1/2/3/4/5/r/u/x）
   解锁状态检查.bat            只读状态检查（彩色 + CUDA 实测算力/带宽）
   一键修复Gen3.cmd            只修 Windows 侧 Gen3 设置
   一键卸载.cmd                卸载（先回滚链/合并 EFI，再用 40HXInstaller -uninstall 清理）
   启用合并Gen3-ReBAR.cmd      旧版手动入口：部署 v317 合并 EFI（已不在菜单）
   启用旧ReBAR-Gen3.cmd        旧版 ReBAR 链（已不在菜单；仅旧 v3.0.0 EFI 用）
   生成显示VBIOS.cmd            用自己的原版 40HX VBIOS 生成 V19（也支持 v17/v16）
   官方驱动收尾.cmd            官方驱动装好后一键收尾：Gen3 + 显示输出解锁
   显示补丁迁移.cmd            把 V17/V19 VBIOS + 16 个 RM 键迁到当前 40HX 显示类键
   恢复合并前EFI.cmd / 恢复Gen3原引导.cmd
   收集EFI日志.cmd             收 ESP 的 EFI 日志（只读）
   MBR转GPT.cmd                MBR 系统盘转 GPT（mbr2gpt 官方工具的安全包装）
   scripts\
      一键解锁40HX.ps1        主实现：体检/菜单/安装/修复/DEVID/撤销/卸载
      解锁状态检查.ps1        只读状态检查实现
      生成显示VBIOS.ps1        PowerShell 移植的 VBIOS 生成实现
      显示补丁迁移.ps1        显示覆盖迁移实现
      启用合并Gen3-ReBAR.ps1  旧手动入口实现
      启用旧ReBAR-Gen3.ps1    旧 ReBAR 链实现
      收集EFI日志.ps1         收 ESP 日志实现
      MBR转GPT.ps1            MBR→GPT 转换实现
   payload\gen3\               v3.1.5 官方工具：40HXInstaller.exe + EFI + SHA256SUMS（SHA 校验；Check/Uninstaller 已移除）
   payload\gen3-custom\        ★ v317 自定义 EFI（eb73d5dd…，513,024 B）+ 改后源码 + copy_efi_verified.ps1
   payload\EFI\40HXUNLK-REBAR-CHAIN.EFI   旧 ReBAR EFI 链式改写版（旧版选项 4/独立旧链回退）
   README.md / 排查指引.md / LICENSE / THIRD_PARTY.md
archive/                        旧方案与历史文件（见 archive/README.md）
   oneclick-旧Gen2-20261219a/   2026-12-19 Gen2 一键包（WinRing0/inpoutx64 + PostBind）
   onlyefi-era-2026/            2026-09~10 OnlyEFI 时代资料
   移出一键包-20261224/         2026-12-24 精简移出的旧工具/文档/驱动载荷
   移出一键包-20261225/         被替换的旧合并 EFI（e80d4e9f…）及源码
scripts/make-inventory.sh       重新生成 INVENTORY.txt（md5 + 大小 + 相对路径）
INVENTORY.txt / LICENSE / THIRD_PARTY.md
```

> **发布包不包含 `archive/`**：上面的 `archive/`、**仓库根目录**的 `scripts/`、根 `README.md` 和 `INVENTORY.txt` 只存在于源码仓库；正式发布的 `40hx-oneclick-*.zip` 只打包 `oneclick/` 下的运行时文件（包括 `oneclick/scripts/` 里的 `.ps1`）。正常安装请下载 Releases 里的 `40hx-oneclick.zip`，不要用仓库页的 `Code → Download ZIP` 当一键包。

---

## 原理

- **算力**：ESP 的 `\EFI\40HX\40HXUNLK.EFI` 每次开机由固件执行（未签名，Secure Boot 必须关），把 `SS0/SS1`
  写回 `0x88888888 / 0x8` 并清理相关熔丝影子，然后 chainload `\EFI\Microsoft\Boot\bootmgfw.efi` 进 Windows。
  发生在进 Windows 之前，ACE-BOOT 等驱动加载阶段的反作弊驱动根本参与不到。
- **Gen3 x16**：EFI 清三个 Gen3 disable fuse shadow（`DEBUGCTRL_PLM` / `XVE_B_PLM` / `XP3G_PLM0`）并置
  Gen3 XVE/XP 策略；Windows 侧写 `RMPcieLinkSpeed=0x5`，登录后 15 秒的 `40HX PCIe Gen3 Bring-up`
  （SYSTEM）通过 `nvlddmkm` RM 请求链路训练到 8 GT/s。
- **RT core / +2 SM**：v317 EFI 置 `OPT_SM_TTU_EN(0x21168)=1`（RT core 数量随有效 SM 数：`sms=36` → 36 个，`sms=34` → 34 个；v3.1.5 机制），清 7 个
  `OPT_SM_SPEED_SELECT_*` 影子，并只清 GPC0..2 中 `DEFECTIVE=0 && DISABLE_CP=0` 的 TPC 禁用位
  （健康芯片 34→36 SM；缺陷 TPC 保持禁用）。未写 `FUSE_WDATA`、未发 `CMD_WRITE`。
- **官方驱动 + DEVID**：EFI 按有效 SM 数把 `FUSE_OPT_PCIE_DEVIDA/B` 写成 0x1F07（36 SM → RTX 2070）或
  0x1F06（34 SM → RTX 2060 SUPER）；`DEVID.CFG=1` 才启用。换 ID 后旧 1F0B 驱动不再绑定，官方 NVIDIA
  驱动（上游验证 621.01；本机 621.14）直接接管；冷启动后按上游流程先用 DDU 卸载旧 NVIDIA/魔改驱动，再装官方驱动；Gen3 Windows 侧策略需对新类键重跑选 3。
  本仓库的 port_tls 修复让 Gen2 身份校验接受 1F06/1F07，因此换 ID 后仍会播种端口 TLS（`port_tls=true`）。
- **7-Gate 显示**：EFI 把 Gen3 的 3 个 PLM 门扩为 7 个（加 `FLOORSWEEP`、PMGR `E5C4`/`E2B0`/`E2B4`），
  执行 `DISPLAY_PROBE`（清显示熔丝影子 + J5 GPIO 初始化）；J5 HDMI/J1 DP 的 Windows 侧 VBIOS/注册表
  部分不在 EFI 内。本包的 `官方驱动收尾.cmd` 会自动生成/迁移 V19 显示覆盖，并把 `vbios` + 16 个 RM 键写到当前活动类键；
  **J1 DP 实测支持热插拔**（拔掉再插上系统可识别）。
- **ReBAR 8 GiB**：只能在开机 EFI 阶段做。v317 EFI 用 `run_with_hook` 把 ReBAR 放到 Gen3 XVE 策略写完、
  PLM gate 尚未关闭的窗口：把 XVE sizeField 置 13（8 GiB）、重编 64 位 BAR1 与上游桥预取窗口，读 VRAM 校验通过
  才保留；首个候选失败时从桥窗口向下按 8 GiB 逐块 down-search（X99 平台用得到）。失败整体回滚，算力/Gen3 不受影响。
  选项 1/2 通过 v3.1.5 `-rebar` 写 `REBAR.CFG` 启用；旧手动合并脚本保留为高级入口。
- **为什么归档 Gen2**：Gen2 方案要在 Windows 侧加载 `WinRing0x64.sys` / `inpoutx64.sys` 直接改 PCIe 寄存器再重训，
  被 ACE / 杀软 / 易受攻击驱动策略围追堵截；Gen3 方案在 EFI 阶段完成且带宽翻倍。

---

## 来源与许可

- **Gen3 / ReBAR / +2 SM / RT core / DEVID**：`Cyridd/cmpunlocker`（MIT；v3.0.0 基线，合并 v3.1.5 的
  TPC/TTU/speed-select/DEVID 改动；https://github.com/Cyridd/cmpunlocker ，源码源自 `PZH1gdmu/CMP40HX-Unlock`）。
  本仓库的 port_tls 修复（v317）与 ReBAR 顺序修复也在 `payload\gen3-custom\source\` 中。
- **7-Gate 显示解锁补丁与 V17/V19 参数**：`cat3399/cmp40hx-display-unlock`（MIT；
  https://github.com/cat3399/cmp40hx-display-unlock）。本包不内置成品 VBIOS；`scripts\生成显示VBIOS.ps1` 从用户自己的原版 VBIOS 生成 V19，`scripts\显示补丁迁移.ps1` 把用户提供的
  V17/V19 镜像与上游 16 个 RM 键迁移到当前类键；V19 参考 SHA256 等见上游项目。
- **旧 Gen2 方案与早期 OnlyEFI**：`PZH1gdmu/CMP40HX-Unlock`、`BardKing-CN/CMP40HX-Unlock-OnlyEFI`（MIT；已归档）。
- 本仓库自己写的脚本与文档（`Copyright (c) 2026 nie2100`）：**保留所有权利**（可自用、备份、修改；未经作者书面许可
  不得再分发、二次打包或转卖）。上游部分为 MIT，边界与逐项来源见 `THIRD_PARTY.md`、`LICENSE`，以及
  `oneclick/payload/gen3-custom/source/README.txt`。

---

## 免责声明

- 解锁会改引导链 / ESP / 固件启动项 —— **有变砖风险**（包内做了备份与回滚，详见 `oneclick/排查指引.md`）。
- 只对 **CMP 40HX** 做过实测：原生 `10DE:1F0B`（魔改 621.72）与官方驱动 + DEVID `10DE:1F07`（官方 621.14）两种模式；其它卡请自担风险。
- 官方驱动模式下 1F07/1F06 与零售 RTX 2070/2060 SUPER 的设备 ID 相同；同一台机器若还有真正的 2070/2060S，请勿使用 DEVID 模式（本包按 PCI ID/类键匹配，显示迁移脚本才按 SUBSYS/CC_0302 过滤）。
- 矿卡可能有暗病（PCIe 延长线场景实测出现过 `0x124` WHEA 硬件错误），与解锁无关。
- +2 SM / RT / 显示等额外解锁属于实验性功能，可能因芯片、BIOS、驱动不同而表现不同。
- 解锁行为可能违反 NVIDIA/游戏厂商的服务条款，请自行判断用途。

## 发布 / 分发注意

分发包请**只取 `oneclick/` 里清单内的文件**（或仓库 zip）；`oneclick/logs/`、`oneclick/state/`、`oneclick/backup/`、
`oneclick/backup-EFI/`、`oneclick/backup-display-*.reg`、`oneclick/下一步-重启后看这里.txt`、
`oneclick/一键解锁40HX-上次退出码.txt` 是运行产物（含开发机本机路径/机器名或状态），不要随包分发。`INVENTORY.txt` 是仓库完整性清单
（`scripts/make-inventory.sh` 生成）。
