# CMP 40HX 一键解锁（算力 + PCIe Gen3/Gen2 x16 + ReBAR 8 GiB + RT core + +2 SM + DP/DVI显示输出解锁 + 官方驱动 DEVID）

> **一个入口**：解压 → 双击 `一键解锁40HX.bat`（首次部署先选路线，再勾选项目；已有部署自动沿用路线）→ **完全关机再开机**（不是重启）→ 装好驱动后再次运行**同一个入口**（自动收尾）→ **完全关机再开机** → 双击 `解锁状态检查.bat`。
> 首次部署在终端菜单里一次决定是否启用显示输出；部署阶段不写 `DISPLAY.CFG`、不关 GSP，收尾时按首次选择自动生效。快速上手见 [`oneclick/使用说明.txt`](oneclick/使用说明.txt)；完整技术说明见 [`oneclick/详细说明.md`](oneclick/详细说明.md)。
> **未装驱动也能先部署**：首次部署使用 `40HXInstaller.exe -y -defer-pcie`，只写 EFI/DEVID/ReBAR，不写 PCIe 策略/登录任务；设备状态码 28 不影响首次部署。冷启动后装好匹配驱动，再次运行入口时再配置 PCIe 策略与显示输出。
> **官方驱动路线不需要下载 DDU**：首次部署时 40HX 仍为 `1F0B` 的话，入口会在末尾自动卸载本机 NVIDIA 显示驱动（不重启），冷启动后直接装官方驱动；已经是 `1F06/1F07` 的机器不会自动卸载现有官方驱动。旧 v317 显示键残留、已换 ID 后仍有旧驱动残留，或自动卸载失败时才用 DDU 兜底。
> **Gen3 蓝屏/掉卡恢复**：Gen3 请求在部分卡/平台会 `SET_PCIE_SPEED(3)` 返回 `0x40` 并掉驱动，甚至进系统蓝屏。若遇到：开机按启动菜单键（常见 F11）选标准 `Windows Boot Manager`（不跑码；**不要选** `UEFI: <磁盘名>` 设备项或 `40HX Unlock`，这两者都会执行 40HX EFI）进入系统，再运行 `维护工具\切换PCIe模式为GEN2.cmd`；它写入 `GEN2.CFG`、清 `RMPcieLinkSpeed=0x5`、把登录任务切到 `-gen2-only`，并安装旧 Gen2 重训任务（不改 EFI 文件本体/DEVID/ReBAR/显示）。降级需要管理员，且 ESP 需已是本包 v3.2.1 EFI（旧版 EFI 会校验失败，先用 `一键解锁40HX.bat` 重新部署）。

> **解锁显示输出后直连显示器闪屏 / 调功耗、频率、风扇 / 查看显示接口**：推荐使用独立的 [40HX Control Panel](https://github.com/nie2100/40hx-control-panel)（**不随一键包分发**，当前 v1.2.2）：管理员运行 → “核心频率下限 (MHz)”保持默认 900 → 点“应用”；需要登录后自动应用就勾“开机保持”。新版还支持核心固定频率、风扇下限/固定转速、显存频率与实时 RPM、显示接口诊断（J1/J5 表格、EDID、分辨率/刷新率、DP 链路、AUX）和连接日志（`40hx-display.log`），以及可选的 V19 显存恒频 7001 MHz 补丁（默认不应用）。**切换 DEVID、运行一键解锁包、升级驱动前，必须先点“撤销补丁”并重启。** 控制面板只做设置/诊断，不是解锁工具；详见下文常见问题。

## 一个入口，选择解锁路线

解压后运行 `一键解锁40HX.bat`。首次部署（或卸载后）先在终端里选路线：

| 路线 | 效果 | 准备 |
|---|---|---|
| **1F0B 魔改驱动（原生）** | 保持 1F0B，不换型号；算力 + 光追 + 开核 SM | 1F0B 魔改驱动 |
| **官方驱动（DEVID 换 ID）** | 改为 1F07/1F06；冷启动后安装官方 NVIDIA 驱动 | 显示器先接核显/备用输出；官方 NVIDIA 驱动（621.01+，本机复验 621.47）；40HX 仍为 `1F0B` 时本路线会在末尾自动卸载旧 NVIDIA 显示驱动（不需要 DDU） |

- 已有部署再次运行会自动沿用 `state\unlock-state.json` 里的路线；要换路线请先运行 `维护工具\一键卸载.cmd` → **完全关机** → 重新运行本入口并选另一条路线。
- 终端操作：`↑↓` 移动、空格 勾选/选择、`Enter` 下一步；确认页的“返回上一步”/`Esc` 会回到勾选页，路线和勾选页按 `Esc` 退出。流程是：选路线 → 勾选项目 → 第 2/2 步确认（可返回上一步修改）。
- 终端不可用（或显式传 `-Display yes/no` 且未加 `-Yes`）时，项目勾选回退旧编号菜单，勾选显示会问一次 J1；首次部署/卸载后还没有 state 时，路线选择需直接调用 ps1 并显式传 `-Route`（已有 state 自动沿用）。
- 首次部署的勾选项目：

| 项目 | 说明 |
|---|---|
| **算力 + 光追 + 开核 SM** | 固定项：EFI 一体解锁，不能单独取消（缺陷芯片自动保持 34 SM） |
| **PCIe 高速 Gen3** | 默认勾选；取消勾选 = Gen2-only（更稳）。Gen3 若遇 0x40/蓝屏请取消 |
| **显存窗口 ReBAR 8 GiB** | 默认按体检（Above 4G 已开或当前 BAR1=8192 MiB 时勾选）；体检不满足仍勾选会要求输入 `FORCE` |
| **显示输出 DP / DVI** | 默认不勾选；接 40HX 显示器 / DP / DVI 时勾选，收尾时自动启用（会关闭 GSP） |
| **J1 无源转接头（J1 DP++）** | 默认不勾选；仅当勾选显示输出且检测到非 40HX 显示链路不是 DP 时可勾选。勾上 = J1 DP++（无源/被动式 DP→HDMI 转接头），不勾 = 标准 V19 |

> 终端菜单用方向键/空格/Enter/Esc；旧编号输入菜单只在终端不可用或显式传 `-Display yes/no`（未加 `-Yes`）时出现（此时勾选显示会问一次 J1）。ps1 仍保留 `-Choice 1-4`（1/2 = Gen3±ReBAR，3/4 = Gen2±ReBAR）和 `-Display yes/no` 高级用法。
>
> 显示接口初判只统计非 40HX 显示器（主板核显/亮机卡，已排除 40HX 自身显示器）：检测到 DP → J1 无源项禁用、自动标准 V19；检测到 HDMI/DVI/混合/读不到 → J1 项可选。Windows 不能识别转接头有没有芯片，选错用 `维护工具\切换DP接口有源或无源模式.cmd`。

> Gen3 若在你这张卡/平台上出现 `0x40` 掉驱动或进系统蓝屏，取消勾选 Gen3（改用 Gen2-only）；当前模式若仍是 Gen3，不要再用 `-gen3` 或 `维护工具\恢复GEN2或GEN3.cmd` 请求 Gen3，先按“不跑码 → `维护工具\切换PCIe模式为GEN2.cmd`”降级；降级后 `维护工具\恢复GEN2或GEN3.cmd` 只按 Gen2-only 修，不会切回 Gen3。确认平台支持 Gen3、需要切回时，运行 `维护工具\切换PCIe模式为GEN3.cmd`（要求输入 GEN3 确认；写 0x5 + 登录任务并移除 `GEN2.CFG`/旧重训任务，不改 EFI 文件本体/DEVID/ReBAR/显示；写入后需完全关机再开机）。已被证实 Gen3 会 0x40/蓝屏的卡不要切回。
> 7-Gate 显示探针和显示输出随首次部署时的“是否启用显示输出”选择一起生效（需要 V19 和关闭 GSP）；不启用显示时使用默认 4-gate。不接显示器不影响算力、PCIe、RT/开核。

> **结果页**：部署成功或收尾成功后，会清屏显示任务清单——`√` 绿色=成功，`!` 黄色=可继续但有注意项；最后单独用“★ 接下来你需要做”列出简短用户步骤。遇到阻断性失败时不进入任务清单，而用红色 `×` 行给出原因并退出。完整执行日志在 `logs\`。

## 下载

| 你要什么 | 怎么拿 |
|---|---|
| **一键包（装机器只用它）** | [点此下载 `40hx-oneclick.zip`](https://github.com/nie2100/40hx-unlock-recovery/releases/latest/download/40hx-oneclick.zip)（约 2.5 MB）→ 解压 → 双击 `一键解锁40HX.bat` |
| 整个仓库（原理、证据、旧方案归档） | GitHub 首页绿色 `Code` → `Download ZIP`；装机器只用其中 `oneclick/` 这一层 |
| 国内下载慢 | 链接前加镜像前缀 `https://ghfast.top/`，如 `https://ghfast.top/https://github.com/nie2100/40hx-unlock-recovery/releases/latest/download/40hx-oneclick.zip` |

> 一键包 sha256 写在对应 Release 说明里，下载后可自行核对。

## 解锁什么

以下修改都由 ESP 上的 `\EFI\40HX\40HXUNLK.EFI` 在**每次开机时**临时写入（易失；不刷 VBIOS、不写 fuse；Gen3 模式不加载第三方内核驱动，Gen2-only 兼容模式会在 Windows 侧按旧方案加载 WinRing0/inpout）：

| 功能 | 解锁前 | 解锁后 |
|---|---|---|
| 算力（SS0/SS1） | 矿卡锁态 | `SS0=0x88888888`，FP32 约 1.9 → 8.3 TFLOPS |
| PCIe 链路 | Gen1 x16 | Gen2 x16（Gen2 模式；登录任务只请求 Gen2）或 Gen3 x16（Gen3 模式；部分卡/平台会 0x40 掉驱动或进系统蓝屏） |
| ReBAR | BAR1 64 MiB | 8 GiB（实验性；体检满足时自动开启） |
| RT core | 0 | 与有效 SM 数一致：`sms=36` → 36 个、`sms=34` → 34 个（`OPT_SM_TTU_EN=1`，DirectX 12 Ultimate / 12_2） |
| SM / CUDA cores | 34 SM / 2176 | 36 SM / 2304（**仅非缺陷芯片**；缺陷 TPC 保持禁用，仍 34 SM） |
| 显示输出（仅 ASUS CG161P 等带接口的板；v3.2.0 起 opt-in） | 无 | 显示输出（可选）+ J5 物理 DVI（实际输出 HDMI 2.0b 信号）/ J1 原生 DP；首次部署选择启用后，收尾生成并写入 V19、关闭 GSP 才生效 |
| 官方驱动 + DEVID | 1F0B / 魔改驱动 | 换 ID 为 1F07（RTX 2070，36 SM）或 1F06（RTX 2060 SUPER，34 SM），装官方 NVIDIA 驱动 + 算力 + PCIe Gen3 或 Gen2-only（ReBAR 按体检自动）；先接核显/备用显示再冷启动，换 ID 后装官方驱动（40HX 仍为 `1F0B` 时首次部署已自动卸载旧 NVIDIA 显示驱动） |

> `+2 SM` 是否成功取决于芯片的 TPC 缺陷位，EFI 自动判断：日志里 `tpc_unlk=1 sms=36` = 开核成功；`sms=34` = 这颗芯片的 TPC 有缺陷，EFI 按设计保持禁用（不是失败）。
> **RT core 数量与 SM 数一一对应**：Turing 每个 SM 配 1 个 RT core；`sms=36` 时应有 36 个 RT core，`sms=34` 时 34 个。
> **光追与 DX12 Feature Level 12_2**：RT core 提供硬件光线追踪；DX12 Feature Level 12_2（DX12 Ultimate）包含光追以及 Mesh Shader、VRS 等。两者相关但不等同。
> **显示输出（v3.2.0 起 opt-in）**：需要 `DISPLAY.CFG` + V19 + 关闭 GSP；默认 EFI 只用 4-gate，不启用显示。首次部署只记录客户选择（含 `displayProfile`：标准 V19 或 J1 DP++），收尾阶段才调用 `显示补丁迁移.ps1`（生成 V19 + `-display-enable`/`-display-enable-swap`，或 `-Profile dpplus`，写入 V19/16 个 RM 键和 `DISPLAY.CFG`）。
> **显示接口初判**：首次勾选显示输出后，脚本按“显示器→父显示卡”的 PnP 关系排除 40HX 自己的显示器（`Get-40HXDevices`），只统计主板核显或亮机卡（NVIDIA 亮机卡也保留）上的活动显示器；检测到非 DP（HDMI/DVI/混合/未检测到）→ 终端菜单里的 J1 无源项可选，由用户按空格勾选（勾上=J1 DP++，不勾=标准 V19；走旧编号项目菜单时会再问一次 1/2）；检测到 DP → 自动标准 V19 且 J1 项禁用。实测同一主板 DP 口：无源转接头系统报 HDMI(5)，有源报 DP(10)。此判断只看链路类型，不能识别转接头有没有芯片；选错/后续换接头用 `维护工具\切换DP接口有源或无源模式.cmd` 纠正。（显示器→显示卡映射失败、有显示器无法识别所属显示卡，或只剩 40HX 自身显示器时，回退为全部活动显示器并仍按链路类型判定。）
> 回滚用 `维护工具\关闭显示输出.cmd`（`-display-disable`）。旧版 v317 启用过显示的机器需先 DDU 重装当前驱动。
> 本机 ASUS 在迁移前（v3.1.5 + v317 EFI）验证过 J5 DVI→HDMI 4K60（特定转接头、v317 历史实测；V19+v3.2.1 下先按 1080p60 验证，不保证所有转接头高分辨率/高刷新率）、J1 原生 DP 4K60 与热插拔；**2026-12-26 用 v3.2.0 #51 复验了 J1 DP 出图/热插拔、J5 DVI 口→HDMI 输出、Gen3、ReBAR、DEVID（保持 1F07）和算力**（热插拔/J5 为现场确认）。上游资料见 [cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock) 与 Cyridd/cmpunlocker v3.2.1 发布说明。
> **J5 物理 DVI 口实际输出 HDMI 2.0b 信号**（V19 生成日志：`V19 (J5 HDMI 2.0b + J1 Native DP 1.4a)`）；把 DVI 显示器直插 J5 通常无画面，这是预期，不是板卡/解锁故障（J1 DP→VGA 能出图即证明显示解锁已生效）。DVI 显示器请用 **J1 原生 DP → DVI-D 主动式转接**，或继续用 J1 DP→VGA；J5 请接 **DVI→HDMI 无源转接头** 后连 HDMI 显示器/电视。J5 是单链路 HDMI，测试先设 1080p60；不保证高分辨率/高刷新率在所有转接头上稳定；不要刷 V19 到显卡 SPI。

## 前提

| 项 | 要求 |
|---|---|
| 系统 | 真机 Windows，UEFI + GPT；系统盘若为 MBR，先用 `维护工具\MBR转GPT.cmd` 转 GPT |
| Secure Boot | **必须关闭**（v3 EFI 未签名；开着会静默不执行） |
| BIOS | **`Above 4G memory/Crypto Currency mining`（= Above 4G Decoding）= Enabled**；要 ReBAR 还要 **`Re-Size BAR Support` = Enabled**；CSM / Fast Boot 建议 Disabled；x16 槽 PCIe 速率设 Auto |
| BitLocker | 关闭或暂停（改 ESP/启动项时避免恢复密钥） |
| 显卡 | CMP 40HX。原生路线：`10DE:1F0B` + 1F0B 魔改驱动；官方路线：`10DE:1F07`/`1F06` + 官方 NVIDIA 驱动 621.01+ |
| 显示（官方路线） | 换 ID 前先把显示器接主板核显/备用输出；换 ID 后装官方驱动前 40HX 是状态码 28，不能出图；显示在收尾时按首次选择启用 |
| GSP | 安装/PCIe 不强制改 GSP；**启用显示输出会按上游要求关闭 GSP**，恢复显示设置/卸载会恢复 |
| 快速启动 | 安装时会自动关闭 |
| 安全软件 | 允许写 ESP/固件启动项；厂商安装器需要管理员。如被拦截，把本包目录、`payload\gen3`、`C:\ProgramData\CMP40HXGen3` 加进信任区 |

> **MBR 系统盘怎么办？** 当前解锁要求系统盘 GPT + UEFI 引导。体检发现 MBR 会阻塞安装，并显示 `维护工具\MBR转GPT.cmd` 的使用指引和风险提示。先备份重要数据、暂停/关闭 BitLocker；转换后重启进 BIOS 把引导模式从 Legacy/CSM 改成 UEFI，能进 Windows 后再跑一键解锁40HX.bat。
> PCIe Gen3/Gen2 / ReBAR / RT / +2 SM 依赖平台、BIOS 和驱动，本包不能保证所有组合都成功。失败时请保留 `logs\Gen3-*.log` 和 `%LOCALAPPDATA%\40HXUnlock\logs\`。

## 安装

1. 把解压出来的文件夹整个拷到装 40HX 的电脑上（例如 `D:\40hx-oneclick`）。
2. 双击 `一键解锁40HX.bat`。首次部署在终端里先选路线（原生 1F0B 魔改驱动 / 官方驱动 DEVID），再勾选要解锁的项目；确认页可按 `Esc` 返回上一步。
   - 首次部署不要求先装 NVIDIA 驱动；未装驱动时 40HX 显示状态码 28 属正常。
   - 原生路线冷启动后安装 1F0B 魔改驱动；官方路线按提示输入 `DEVID` 确认，40HX 仍为 `1F0B` 时脚本会在部署末尾自动卸载旧 NVIDIA 显示驱动，显示器先接核显/备用输出。
3. **完全关机再开机**，再按“下一步”提示装好驱动；然后**再次运行同一入口**自动收尾（不再问显示；路线自动沿用）。
4. 收尾后**完全关机再开机**；进 Windows 等约 15 秒 → 双击 `解锁状态检查.bat`。

> 首次部署（任意路线）都调用 `payload\gen3\40HXInstaller.exe -y -defer-pcie -efi payload\gen3\files\40HXUNLK.EFI`：写 `\EFI\40HX\40HXUNLK.EFI`、更新 `\EFI\Boot\bootx64.efi` 兜底、注册 `40HX Unlock`、关闭快速启动、清理旧 Gen2 残留；首次部署**不写** `RMPcieLinkSpeed`、**不注册** PCIe 登录任务，因此不需要先装 NVIDIA 驱动。随后 ReBAR 自动开启时传 `-rebar`，否则传 `-norebar`；官方路线再传 `-devid-swap`，原生路线传 `-nodevid-swap`。装好驱动后再次运行入口，收尾阶段按所选模式调用 `-gen3-enable`（Gen3，写 `RMPcieLinkSpeed=0x5`）或 `-gen2-enable`（Gen2-only，写 `GEN2.CFG`、清 `0x5`、任务动作 `-gen2-only`，并安装旧重训任务），此时才需要 40HX 显示类键。
>
> 安装器注册的 BCD `40HX Unlock` 项保留作兼容入口；主脚本另建/复用 40HX 直启项。标准 Windows Boot Manager 固件项保持原样，BCD `{bootmgr}` path 保持 Windows 路径，作为不跑码回退。默认自动跑码由 40HX 直启项和设备项 `\EFI\Boot\bootx64.efi`（安装器设为 40HX）负责；部分固件会把设备项排在 BootOrder 前面。安装后核对直启项、文件级 Windows Boot Manager 回退项和 BootOrder。
>
> 官方路线首次部署时 40HX 仍为 `1F0B` 的话，主脚本在上述写入和安装后验证通过之后，用 `pnputil /enum-drivers /class Display /format csv` 找到 `Provider=NVIDIA` 的显示驱动包，逐个 `pnputil /delete-driver <oem>.inf /uninstall /force`（不重启）；只删 NVIDIA 显示驱动包，不动 Intel/其它厂商驱动。自动卸载会移除本机全部 NVIDIA 显示驱动包（不只 40HX）；机器上还有别的 NVIDIA 显卡在带显示器时，先把显示器接核显/备用输出，装官方驱动后一并恢复。自动卸载失败或旧 v317 显示键残留时用 DDU 兜底。
> 显示输出不随首次部署写入：收尾按首次选择调用 `-display-enable`/`-display-enable-swap`（会关闭 GSP）。显示已启用或检测到上游显示备份时，重新部署会在写 DEVID 前先自动 `-display-disable`。
> **官方驱动状态码 28 是中间状态，不是失败**；装好官方驱动后再次运行同一入口自动收尾。已收尾再运行只读确认，不重写 EFI/ReBAR/显示。
> 入口的可选参数：`1`（Gen3+ReBAR）/ `2`（Gen3，不启用 ReBAR）/ `3`（Gen2-only+ReBAR）/ `4`（Gen2-only，不启用 ReBAR）/ `force`；`force` 只跳过体检劝退，不绕过残留阻止/跨路线门禁/安装后验证。维护命令 `-Choice undo` 可撤销 ReBAR（保留算力/PCIe）。

## 怎么确认成功

| 检查 | 怎么查 | 期望 |
|---|---|---|
| 快捷状态 | 双击 `解锁状态检查.bat`（自动请求 UAC 提权；只读） | 绿=解锁成功项 / 红=未解锁未达标项 / 黄=未开启未实测项；含 设备状态码 / 算力解锁 unlocked=true / NVAPI 输出能力 / PCIe 当前模式达标（Gen2 或 Gen3）且宽度 x16 / ReBAR BAR1 8192 / PCIe 登录任务（Gen3 或 Gen2-only）/ RMPcieLinkSpeed（Gen3=0x5，Gen2-only 非 0x5）/ 算力实测 / PCIe 带宽实测；末尾 `==== 结论 ====` |
| 官方状态 | 管理员：`payload\gen3\40HXInstaller.exe -status -lang zh` | `GPU 40HX detected: true`、`PCIe Gen2 x16 (max Gen2)`（Gen2-only）或 `PCIe Gen3 x16 (max Gen3)`（Gen3）、`BAR1 8192 MiB | dp4a=… TOPS WMMA_FP16=… TFLOPS unlocked=true` |
| 官方驱动 + DEVID | `解锁状态检查.bat` 的设备 ID/驱动行 | 设备 ID `1F07`（RTX 2070，36 SM）或 `1F06`（RTX 2060 SUPER，34 SM）；官方驱动版本；状态码 0；日志有 `devid_swap=true devid=1f07` 与 `port_tls=true` |
| ReBAR | `解锁状态检查.bat` 或 `nvidia-smi -q -d MEMORY` | BAR1 = 8192 MiB（未开是 64 MiB） |
| 开核 + RT core | ESP `\EFI\40HX\LOGS\` 最新 `L*.LOG`（或 `维护工具\收集EFI日志.cmd`） | `FUSE_SHADOWS … ttu=1 ss_or=0 tpc_unlk=1 sms=36`、`FUSE_DISPLAY ran=true`（仅启用显示后）；`sms=34` = 缺陷 TPC 保持 34 SM |
| Windows 侧开核/RT | `dxdiag` 看 Feature Levels；CUDA 查 `MULTIPROCESSOR_COUNT` | Feature Levels 含 `12_2`（RT/DXR）；SM 数 = 36（非缺陷芯片） |
| 开机 EFI 日志其它行 | ESP `\EFI\40HX\LOGS\L<最新>.LOG` | `CMPUNLOCKER-FUSE: RESULT Ok(())`、`CMPUNLOCKER-REBAR: RESULT Active BAR1=… attempt=N`、`SS0=Some(88888888)` |

> `nvidia-smi` 的 `pcie.link.gen.current` 空闲时可能显示 1（省电降速），**别当失败**；看最大链路、实测带宽或状态结论。v3.2.1 EFI 日志有 `ttu` / `ss_or` / `tpc_unlk` / `sms` / `devid_swap` / `devid` 字段；没有或 `ttu=0` = 还是旧 EFI，需用 `一键解锁40HX.bat` 重新部署。
> **实测前先最小化 Chrome/浏览器，关闭视频、直播、游戏、渲染等 GPU 占用程序**；状态检查会检测占用并最多等待 20 秒。

## 实测机型

| 平台 | 配置 | 结果 |
|---|---|---|
| **ASUS CMP 40HX（官方驱动 + DEVID 1F07，v3.2.0 #51）**（2026-12-26） | 官方 621.47；先 DDU 清旧 v317 显示键并重装当前驱动，完全冷启动；V19 `b295…`（#51 变体） | `FUSE_SHADOWS … ttu=1 ss_or=0 tpc_unlk=1 sms=36 devid_swap=true devid=1f07`、`CMPUNLOCKER-FUSE: RESULT Ok(())`、`CMPUNLOCKER-REBAR: RESULT Active`、`FUSE_PAYLOAD 7gate=true`、`FUSE_DISPLAY ran=true`；Gen3 x16（H2D 12.29 / D2H 13.02 GB/s）、BAR1 8192 MiB、FP32 8.97 / FP16 16.49 / Tensor 71.78 TFLOPS、显存 378.7 GB/s；J1 DP 出图/热插拔、J5 DVI 口→HDMI 输出（热插拔与 J5 为现场确认，无独立日志）、`-display-status` exit 0、GSP off |
| **ASUS CMP 40HX（官方驱动 + DEVID 1F07）**（2026-12-25，v3.1.5 工具 + v317 自定义 EFI） | SUBSYS 8804；官方 621.14；v317 EFI；V19 显示覆盖；J1 DP 实测出图（支持热插拔） | `GEN3_SHADOWS … ttu=1 ss_or=0 tpc_unlk=1 sms=36 devid_swap=true devid=1f07`、`gpu_tls=true port_tls=true`、`DISPLAY_PROBE ran=true`；CUDA 36 SM / `12_2`；dp4a 34.1 TOPS / WMMA 70.2 TFLOPS；Gen3 x16、BAR1 8192 MiB；DP 冷启动正常；热插拔可识别；V19 + 16 RM 键迁移到 1F07 类键后显示正常 |
| **MSI Z370-A PRO (MS-7B48)**（2026-12-24） | BIOS `2.D3 Modified by dsanke`，Xeon E-2186G，PEG x16，驱动 621.72，VBIOS `90.06.67.00.04` | `CMPUNLOCKER-REBAR: RESULT Active … attempt=0`、`CMPUNLOCKER-GEN3: RESULT Ok(())`；`PCIe Gen3 x16 (max Gen3) | BAR1 8192 MiB | dp4a=24.7 TOPS WMMA_FP16=50.0 TFLOPS unlocked=true` |
| X99（2026-12-22，案例来源机） | 40HX + 当时版合并 EFI（sha256 `e80d4e9f…`，含 down-search 选址回退） | 该机首启在 `0xA00000000` 被仲裁拒绝（`ApertureRejected`），据此加入 down-search 回退；此行为案例来源记录 |

> 2026-12-26 的 ASUS 行是 v3.2.0 #51 复验：测试前旧 v317 显示补丁仍在，Gen3 任务/手动 `-gen3` 返回 `0x56`；随后 DDU 清掉显示键并重装官方 621.47，只重启时 RM 曾报 `max=Gen2`；**完全关机再开机**后恢复 SUCCESS。此次未重新走完整 1F0B→1F07 换 ID 流程；J1 DP 出图/热插拔与 J5 DVI 口→HDMI 输出已另行验证（热插拔与 J5 为现场确认，无独立采集日志）。算力/带宽数值来自最终 `解锁状态检查.bat` 输出；其余 ASUS/Z370/X99 行是迁移到上游 v3.2.0 之前的实测。
> **2026-12-27 起 v3.2.1 提供 Gen2-only 选项**：表中 Gen3 数据是此前 v3.2.0/历史测试。客户实机（官方 621.47 + RTX 2070/1F07）单独请求 Gen3 时 `SET_PCIE_SPEED(3)` 返回 `0x40` 并立即 GPU is lost，部分系统会进系统蓝屏；现场遇到时按顶部的“不跑码 → `维护工具\切换PCIe模式为GEN2.cmd`”处理，不要继续修 Gen3。

## 常见问题

| 现象 | 怎么办 |
|---|---|
| **Gen3 进系统蓝屏 / 掉卡（GPU is lost）** | 启动时按启动菜单键（常见 F11）选标准 `Windows Boot Manager`（不跑码；**不要选** `UEFI: <磁盘名>` 设备项或 `40HX Unlock`，这两者都会执行 40HX EFI）进入系统；运行 `维护工具\切换PCIe模式为GEN2.cmd`（需管理员且 ESP 已是本包 v3.2.1 EFI）。它写入 `GEN2.CFG`、清 `RMPcieLinkSpeed=0x5`、把登录任务改成 `-gen2-only` 并安装旧 Gen2 重训任务（不改 EFI 文件本体/DEVID/ReBAR/显示）；之后完全关机，再开机让默认启动链跑码（不需要手动选 40HX Unlock）。不要再请求 Gen3。 |
| **部署到一半想切换另一个路线** | 入口检测到已有部署会**自动沿用 `state\unlock-state.json` 里的路线**。要换路线：`维护工具\一键卸载.cmd` → **完全关机** → 重新运行入口，在路线选择里选另一条（两条路线都要重装匹配驱动）。同路线 `phase=deploying` 再次运行会重新部署；直接调用 ps1 显式传另一条 `-Route` 时仍会被 `switch-blocked` 阻止，高级维护可用 `-AllowRouteSwitch`；同一次启动内第二次切换会被 `switch-same-boot` 阻止。 |
| **主机上有旧解锁脚本/第三方工具残留** | 入口会先做残留体检（不扫描全盘）。已知自研旧项在部署、收尾或卸载时自动清理并备份（备份失败会中止安装/卸载）；第三方自动运行项列清单，输入 `y` 后才禁用（只禁用、不删除，备份和恢复说明在 `backup-residue\`）；旧显示键/旧 ReBAR 链/自定义 BCD 会阻止并给指引。只放硬盘的旧文件不影响。详见 `oneclick/排查指引.md` §3.2。 |
| **开核 / RT 没生效或不显示那几行日志** | ① 看日志是否有 `FUSE_SHADOWS … ttu=1 …`：没有 = ESP 还是旧 EFI → 用一键解锁40HX.bat重新部署 v3.2.1；② `sms=34` = 芯片 TPC 缺陷，保持 34 SM（正常）；③ `FUSE_DISPLAY ran=true` 表示显示输出 profile 已执行（需首次部署选择启用显示并完成收尾） |
| **ReBAR 没到 8192 MiB（BAR1 仍 64）** | ① 查 BIOS：`Above 4G memory/Crypto Currency mining` 与 `Re-Size BAR Support` 都开、CSM 关；改完完全关机再开；② 首次部署终端菜单里默认按体检勾选 ReBAR（Above 4G 已开或当前 BAR1 已是 8192 MiB 时勾选）；要强制可勾上 ReBAR 并输入 `FORCE`，或传 `-Choice 1/3`；③ 仍不行：`维护工具\收集EFI日志.cmd` 看 `CMPUNLOCKER-REBAR: RESULT <原因>`（`ApertureRejected`/`NoWindow`/`XveRejected`） |
| **PCIe 登录任务已注册但链路没到所选模式；BIOS 看不到 `40HX Unlock`** | Gen2-only 应到 Gen2，Gen3 应到 Gen3。先确认任务动作（Gen2-only=`-gen2-only`，Gen3=`-gen3`）和 `RMPcieLinkSpeed`（Gen2-only 非 0x5，Gen3=0x5）。部分微星固件不显示/不执行自定义启动项：本包会创建/复用 40HX 直启项，安装器同时把 `\EFI\Boot\bootx64.efi` 设为 40HX，默认冷启动由设备项或直启项跑码；标准 Windows Boot Manager 不改写，保留作回退。不需要手工改 BootOrder。F11 中的 `UEFI: <磁盘名>` 是设备项，会走 bootx64=40HX，不能当 Windows 回退；回退选 `Windows Boot Manager`。旧版手工 `bcdedit /set {bootmgr} path \EFI\40HX\40HXUNLK.EFI` 只改 BCD 路径，不能单独替代当前自写链；手动回退只把该 path 设回 `\EFI\Microsoft\Boot\bootmgfw.efi`。验收看本次 EFI 日志有新增记录，不要只看 BIOS 是否显示 `40HX Unlock` |
| **日志/安装器提示 `PCIe paused`，或 `SET_PCIE_SPEED ... 0x40 (NV_ERR_INVALID_STATE)`、`LastTaskResult=1`** | 先读第一现场：这是 `HKLM\SOFTWARE\CMP40HX\PCIePaused` 里该槽位的持久化暂停记录，重启、完全关机、重装 NVIDIA 驱动都不会清；安装器见到它会拒绝发出任何速率请求（Gen2/Gen3 一样），只提示恢复命令。按提示先彻底断电；恢复后（管理员）运行 `payload\gen3\40HXInstaller.exe -pcie-resume 0000:01:00.0`（槽位以实际设备为准，该命令只清暂停记录、不发送速率请求），再运行 `维护工具\恢复GEN2或GEN3.cmd`（按当前模式）并看 `C:\ProgramData\40HXUnlock\gen3_status.txt` 是否 SUCCESS。不要先 DDU、重装驱动或重刷 EFI。 |
| **登录任务 `LastTaskResult=1`，日志 `FAILED: nvlddmkm not running`** | 任务抢跑：刚装驱动、换槽或冷启动后的前几十秒驱动还没就绪，任务已执行过一次并失败（任务本身仍已注册，`State=Ready`）。等 `nvidia-smi` 正常、驱动就绪后，手动运行 `维护工具\恢复GEN2或GEN3.cmd`（按当前模式）或在任务计划程序里重跑 `40HX PCIe Gen3 Bring-up`，确认 `LastTaskResult=0`、`C:\ProgramData\40HXUnlock\gen3_status.txt` 为 SUCCESS。任务已注册不等于本次开机已请求成功。 |
| **装完黑屏 1~2 分钟 / 设备管理器 40HX 代码 43** | `设备管理器 → 显示适配器 → 右键 40HX → 禁用设备 → 停 3~5 秒 → 启用设备` → 完全关机再开机 → 再跑 `解锁状态检查.bat` |
| **开机后算力又掉了 / ESP 没有本次开机的日志** | 这次开机解锁固件没被执行：检查本包启动链是否在（`40HX Unlock` 直启项、标准 `Windows Boot Manager` 回退项）、Fast Boot 关、CSM 关、**完全关机**（不是重启）；Windows 更新/BCD 重置后不会自动修复，请先一键卸载→完全关机→重新部署 |
| **驱动重装后第一次修 Gen3 模式，当场仍 max=Gen2（下一次启动才生效）** | 驱动重装后 `-status` 可能显示 `RMPcieLinkSpeed: absent`、`Gen1 x16 (max Gen2)`。运行 `维护工具\恢复GEN2或GEN3.cmd`（按当前模式）或自动收尾：Gen3 模式会写回 `0x5` + 登录任务，但当前已加载的驱动/RM 还没加载它，当场 `-gen3` 仍可能报 `max=Gen2, cap=Gen2`。这不是 EFI/修复失败，不要反复 DDU 或重复点修复；按提示**完全关机再开机**，登录后等约 15 秒，下一次启动应为 `Gen3 x16 (max Gen3)`、任务 `LastTaskResult=0`。Gen2-only 模式不需要 0x5。`0x56` 是更早的旧 v317 显示键问题，两者不要混在一起 |
| **从 v3.2.0 升级 / 旧 v317 显示键残留导致 Gen3 报 `0x56` 或 `max=Gen2`** | 若机器此前用过旧 v317 显示补丁，先 DDU 重装当前 NVIDIA 驱动清掉旧显示键（显示器接核显/备用输出），再**完全关机再开机**（不要只重启）。如果这张卡/平台已被证实 Gen3 会 0x40 掉驱动或进系统蓝屏：不要继续修 Gen3，启动时按启动菜单键（常见 F11）选标准 `Windows Boot Manager`（不跑码；**不要选** `UEFI: <磁盘名>` 设备项或 `40HX Unlock`，这两者都会执行 40HX EFI）进系统后运行 `维护工具\切换PCIe模式为GEN2.cmd`。 |
| **显示类键换了（换主板/换槽/换 ID/重装官方驱动后 max 只有 Gen2、任务 exit 1）** | Windows 会给新实例建新的显示类键。运行 `维护工具\恢复GEN2或GEN3.cmd`（按当前模式修复）；显示输出用 `维护工具\重新启用或补做显示输出.cmd` 重新启用（会关闭 GSP），最后完全关机。 |
| **显示输出 跑了但显示器没画面 / J1 DP 没信号** | 先确认 ESP EFI 是 v3.2.1，且首次部署时选择了启用显示、收尾成功；需要重做时运行 `维护工具\重新启用或补做显示输出.cmd`（生成 V19 + 上游 `-display-enable`/`-display-enable-swap`；会关闭 GSP），然后完全关机。**如果 J1 接的是被动式（无芯片）DP→HDMI 转接头/线**：运行 `维护工具\切换DP接口有源或无源模式.cmd` 选 1 启用 J1 DP++，原生 DP 显示器/有源转换器/J5 选 2 切回标准 V19；切换后完全关机。若换 ID 后还没有官方驱动，设备会是状态码 28。 |
| **启用显示报 `refusing to overwrite existing vbios` / 体检提示“旧版显示配置”** | 旧版 v317 在驱动类键里留下 `vbios`（可能还有旧 RM 键），v3.2.1 不会覆盖旧值。先用 DDU 卸载并重装当前 NVIDIA 驱动（显示器接核显/备用输出），再运行 `维护工具\重新启用或补做显示输出.cmd`。 |
| **解锁显示输出后直连显示器闪屏** | 用独立的 [40HX Control Panel](https://github.com/nie2100/40hx-control-panel)（v1.2.2，不随一键包分发，需另行下载）：管理员运行 → “核心频率下限 (MHz)”设为 900（面板默认值）→ 点“应用”；需要登录后自动保持可勾“开机保持”。面板支持功耗、核心频率下限/固定、风扇下限/固定转速、显存频率/实时 RPM、显示接口诊断与连接日志，以及可选的 V19 显存恒频 7001 MHz 补丁（默认不应用；切换 DEVID、重跑一键包或升级驱动前先撤销并重启）。面板提示把核心下限 900 用于缓解低功耗档位切换造成的闪屏/顿挫；控制面板不是解锁工具。 |
| **换 ID 后设备变成“3D 视频控制器”、代码 28** | 正常现象：旧 1F0B/魔改驱动不再绑定。先把显示器接核显/备用输出，完全关机再开机让 EFI 换 ID，然后装官方驱动（40HX 仍为 `1F0B` 时首次部署末尾已自动卸载旧 NVIDIA 显示驱动；自动卸载失败或旧 v317 显示键残留时用 DDU 兜底）；装好后再次运行 `一键解锁40HX.bat` 自动收尾（路线自动沿用官方）。 |
| **状态检查算力/显存/带宽偏低（但解锁项是绿色）** | 先最小化 Chrome/浏览器并关闭视频、游戏、渲染等 GPU 占用程序；状态检查会检测占用并等待最多 20 秒。 |
| **状态检查显示 `NVIDIA 驱动: 没起来（nvidia-smi 报告 No devices were found）`，但设备状态码 0** | 先卸干净（40HX 仍为 `1F0B` 时，官方路线首次部署会自动卸载显示驱动；已换 ID 或自动卸载失败时用 DDU 兜底），再只装一种匹配当前设备 ID 的驱动，确认 `nvidia-smi` 能看到卡；在此之前 `算力解锁`、`PCIe 链路` 读不到不能作为判断依据。 |
| **体检提示 `ESP EFI: [注意] 与包内 v3.2.1 不一致`** | 停用/卸载其他工具，删掉旧包；用一键解锁40HX.bat重新部署覆盖两条路径；只跑 `维护工具\恢复GEN2或GEN3.cmd` 会因 EFI 校验不一致而失败。 |
| **ACE 提示 / 游戏要“重启修复”** | Gen3 模式不加载第三方驱动、不碰 ACE；Gen2-only 兼容模式会安装旧 Windows 重训任务（WinRing0/inpout）并在需要时补写策略。 |
| **要远程排查/出报告** | 双击 `维护工具\收集EFI日志.cmd` + 截图 `解锁状态检查.bat` 输出发回；按现象/退出码查 `oneclick/排查指引.md`。 |

## 卸载 / 回退

双击 `维护工具\一键卸载.cmd` → UAC → 输入 YES 确认：调用 `40HXInstaller.exe -uninstall` 并清理旧 Gen2 残留；卸载成功会写入 `state\uninstalled.marker`（下次**完全关机再开机**后才允许重装/跨路线；同一启动内重装会被 `uninstall-coldboot` 阻止）。算力在下一次开机恢复未解锁状态。**官方驱动 + DEVID 模式下卸载会删除 `\EFI\40HX\DEVID.CFG`**；下次开机 ID 回到 1F0B，官方驱动不再绑定，需要重新安装 1F0B 驱动（并重新启用显示输出）。上游卸载器会移除 `DISPLAY.CFG` 并恢复显示备份（GSP/HDCP 等）。

- 只关 ReBAR、保留算力与 PCIe：维护命令 `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\一键解锁40HX.ps1 -Choice undo`（在 `oneclick` 目录）；或一键卸载后重装。
- 关闭显示输出：`维护工具\关闭显示输出.cmd`（等价 `-display-disable`；会恢复 GSP/HDCP 设置）。
- 只想修当前 PCIe 模式：`维护工具\恢复GEN2或GEN3.cmd`；要降到 Gen2-only：`维护工具\切换PCIe模式为GEN2.cmd`；要切回 Gen3：`维护工具\切换PCIe模式为GEN3.cmd`（Gen2/Gen3 入口会写/清 `GEN2.CFG`；Gen2 会安装旧重训任务，Gen3 会移除。不改 EFI 文件本体/DEVID/ReBAR/显示；Gen3 风险确认见前文）。
- 重做 / 补开显示：`维护工具\重新启用或补做显示输出.cmd`（V19 + `-display-enable`/`-display-enable-swap`；会关闭 GSP）。
- 关闭 DEVID 回 1F0B：先运行 `维护工具\一键卸载.cmd` → **完全关机** → 再运行 `一键解锁40HX.bat`，在路线选择里选“1F0B 魔改驱动（原生）”重新部署；卸载会删除 `DEVID.CFG`，冷启动后设备回到 1F0B，入口不会要求输入 `NATIVE`。只有高级维护显式传 ps1 的 `-Route native -AllowRouteSwitch` 时才直接切换；无论哪种方式，之后都要完全关机再开机并装回 1F0B 魔改驱动。
- **旧 ReBAR 链 / 旧合并 EFI 不再支持**：使用过旧链或旧合并 EFI 的用户，请先 `维护工具\一键卸载.cmd`，**完全关机**后解压重装新包；本包不再提供旧链回滚脚本。若旧链改写过 Windows Boot Manager 导致卸载/重装后仍异常，需要旧包的回滚脚本或手动修复引导（不在新包支持范围）。

## 仓库结构

```
README.md                       本文（项目总览）
oneclick/                       ★ 一键包（装机器只用这里）
   一键解锁40HX.bat            唯一入口：首次部署在终端选路线（原生 1F0B / 官方 DEVID）；已有部署自动沿用
   解锁状态检查.bat            只读状态检查（自动提权；彩色 + 显示输出 + CUDA 实测算力/带宽）
   使用说明.txt                快速上手 + 每个脚本的用途（纯文本，记事本可读）
   README.md                   短索引
   详细说明.md                 完整技术说明（原 README 的详细内容）
   排查指引.md                 按现象与退出码排查
   维护工具\
      一键卸载.cmd                  卸载 v3 解锁 + 清理旧 Gen2 残留与兼容任务
      恢复GEN2或GEN3.cmd            只修当前 PCIe（Gen3 或 Gen2-only），不切换模式
      切换PCIe模式为GEN2.cmd        写 GEN2.CFG + 清 0x5 + 登录任务改 -gen2-only + 安装 Gen2 兼容重训任务（Gen3 蓝屏/掉卡后）
      切换PCIe模式为GEN3.cmd        写 0x5 + 登录任务改 -gen3（从 Gen2-only 回 Gen3；需输入 GEN3 确认）
      重新启用或补做显示输出.cmd    单独启用/重做显示输出（V19；会关闭 GSP）
      切换DP接口有源或无源模式.cmd  标准 V19 与 J1 DP++（被动式 DP→HDMI 转接头）互切（会关闭 GSP）
      关闭显示输出.cmd              关闭显示输出（-display-disable；恢复 GSP/HDCP）
      生成显示VBIOS.cmd             用原版 40HX VBIOS 生成 V19（也支持 v17/v16）
      收集EFI日志.cmd               收 ESP 的 EFI 日志、driver.txt、display-status.txt（只读）
      MBR转GPT.cmd                  MBR 系统盘转 GPT（mbr2gpt 官方工具的安全包装）
      使用说明.txt                  维护工具用法
   scripts\
      一键解锁40HX.ps1        双路线引擎：体检/残留体检/切换门禁/部署/自动卸载 NVIDIA 显示驱动/安装后验证/收尾/状态文件/修复/撤销/卸载
      终端菜单.ps1            维护工具共用的终端菜单：↑↓/Enter/Esc、数字键、原位重绘
      降级到GEN2.ps1          降级到 Gen2-only 的独立实现（正常 Windows 启动即可运行）
      切换到GEN3.ps1          从 Gen2-only 切回 Gen3 的独立实现（需输入 GEN3 确认）
      Gen2兼容任务.ps1       安装/移除旧 Gen2 Windows 重训任务与驱动副本
      解锁状态检查.ps1        只读状态检查实现（含 NVAPI 输出能力检测）
      显示补丁迁移.ps1        显示输出启用/恢复实现（调用上游安装器）
      切换被动转接头.ps1     J1 DP++/标准 V19 切换实现（调用 显示补丁迁移.ps1 -Profile）
      生成显示VBIOS.ps1       PowerShell 移植的 VBIOS 生成实现
      收集EFI日志.ps1         收 ESP 日志实现
      MBR转GPT.ps1            MBR→GPT 转换实现
   payload\gen3\               Gen2 兼容 EFI + 40HXInstaller.exe（CLI-only）/ files\40HXUNLK.EFI + display\ + EFI_RECOVERY.md + SHA256SUMS（Check/Uninstaller 已移除）
   payload\gen2-legacy\        Gen2 兼容模式的旧 Windows 重训工具与 WinRing0/inpout 驱动
   LICENSE / THIRD_PARTY.md
installer/                      40HXInstaller.exe 本地构建源（CLI-only/nogui，Go 1.26.5；不随发布包）
archive/                        旧方案与历史文件（见 archive/README.md）
   oneclick-旧Gen2-20261219a/   2026-12-19 Gen2 一键包（历史来源；WinRing0/inpoutx64 已按 Gen2 兼容模式回流）
   onlyefi-era-2026/            2026-09~10 OnlyEFI 时代资料
   移出一键包-20261224/         2026-12-24 精简移出的旧工具/文档/驱动载荷
   移出一键包-20261225/         被替换的旧合并 EFI（e80d4e9f…）及源码
scripts/make-inventory.sh       重新生成 INVENTORY.txt（md5 + 大小 + 相对路径）
INVENTORY.txt / LICENSE / THIRD_PARTY.md
```

> **发布包不包含 `archive/`、`installer/` 与 `efi/`**：上面的 `archive/`、`installer/`、`efi/`、**仓库根目录**的 `scripts/`、根 `README.md` 和 `INVENTORY.txt` 只存在于源码仓库；正式发布的 `40hx-oneclick-*.zip` 只打包 `oneclick/` 下的运行时文件。正常安装请下载 Releases 里的 `40hx-oneclick.zip`。

## 原理

- **算力**：ESP 的 `\EFI\40HX\40HXUNLK.EFI` 每次开机由固件执行（未签名，Secure Boot 必须关），把 `SS0/SS1` 写回 `0x88888888 / 0x8` 并清理相关熔丝影子，然后 chainload `\EFI\Microsoft\Boot\bootmgfw.efi` 进 Windows。
- **PCIe Gen3 / Gen2-only x16**：Gen3 路径由 EFI 置 Gen3 XVE/XP 策略，Windows 侧写 `RMPcieLinkSpeed=0x5`，登录后 15 秒的 `40HX PCIe Gen3 Bring-up`（SYSTEM）通过 `nvlddmkm` RM 请求 Gen3。Gen2-only 兼容路径在 EFI 里写 `GEN2.CFG`，保留原始 Gen3 disable fuse 并写入旧生产序列的 Gen2 策略/双端 TLS=2；Windows 侧旧 `Gen2Win Rebind` 任务（WinRing0/inpout）在驱动就绪后恢复两个策略寄存器并重训。Gen3 请求在部分卡/平台会 `SET_PCIE_SPEED(3)` 返回 `0x40` 并掉驱动/蓝屏，遇到时用 `维护工具\切换PCIe模式为GEN2.cmd`。
- **RT core / +2 SM**：v3.2.1 EFI 置 `OPT_SM_TTU_EN(0x21168)=1`（RT core 数量随有效 SM 数），清 7 个 `OPT_SM_SPEED_SELECT_*` 影子，并只清 GPC0..2 中 `DEFECTIVE=0 && DISABLE_CP=0` 的 TPC 禁用位（健康芯片 34→36 SM；缺陷 TPC 保持禁用）。未写 `FUSE_WDATA`、未发 `CMD_WRITE`。
- **官方驱动 + DEVID**：EFI 按有效 SM 数把 `FUSE_OPT_PCIE_DEVIDA/B` 写成 0x1F07（36 SM → RTX 2070）或 0x1F06（34 SM → RTX 2060 SUPER）；`DEVID.CFG=1` 才启用。换 ID 后旧 1F0B 驱动不再绑定，官方 NVIDIA 驱动直接接管；40HX 仍为 `1F0B` 时首次部署末尾脚本会自动卸载旧 NVIDIA 显示驱动（不重启），冷启动后直接装官方驱动，DDU 仅作兜底。上游 v3.2.0 起已修复换 ID 后的端口发现（#47）。
- **显示输出**：v3.2.0 起 opt-in：EFI 读 `\EFI\40HX\DISPLAY.CFG`，才使用 7-gate/显示 profile 并执行 `FUSE_DISPLAY`；默认 4-gate、不启用显示。显示需要 V19 和关闭 GSP；本包收尾在首次选择启用后，用 `显示补丁迁移.ps1` 生成 V19、先 `-display-disable` 清除旧 profile，再调用上游 `-display-enable`/`-display-enable-swap`，写入 V19/16 个 RM 键和 `DISPLAY.CFG`；回滚用 `维护工具\关闭显示输出.cmd`。
- **ReBAR 8 GiB**：上游 v3.2.1 的 opt-in 实验性重定位只在开机 EFI 阶段做；`-rebar` 写 `REBAR.CFG` 启用，失败整体回滚，算力/PCIe 不受影响。
- **Gen2 兼容模式（旧 Windows 重训）**：仅 Gen2-only 模式会在登录后运行旧的 `40hx-retrain-inpout.ps1`，使用 `WinRing0x64.sys` / `inpoutx64.sys` 直接恢复策略寄存器并触发 root retrain，以兼容部分新版 EFI 拉不起 Gen2 的主板。旧驱动可能被 ACE / 杀软 / 易受攻击驱动策略拦截；Gen3 模式不会安装或运行它。兼容任务名 `Gen2Win Rebind`，日志在 `C:\ProgramData\CMP40HXGen2\windows\logs\gen2win-rebind.log` 与 `retrain-last.log`。Gen2 兼容链需要 issue #18 实机确认；VM 里只能验证 EFI 引导和无显卡路径。

## 来源与许可

- **Gen3/Gen2 / ReBAR / +2 SM / RT core / DEVID / 显示输出**：`Cyridd/cmpunlocker`（MIT；本包在 **CMP40HX-Windows v3.2.1** 的内置 EFI 源码上增加 Gen2 兼容预埋；安装器按上游 v3.2.1 之后的 main 源码本地重建并加本地改动（CLI-only；见 `installer/` 与 `THIRD_PARTY.md`）；https://github.com/Cyridd/cmpunlocker ，源码源自 `PZH1gdmu/CMP40HX-Unlock`）。自定义 v317 EFI 已退役。
- **显示输出解锁补丁与 V19 参数**：`cat3399/cmp40hx-display-unlock`（MIT；上游 v3.2.0 起已集成其 7-gate/V19 方案）；https://github.com/cat3399/cmp40hx-display-unlock。本包不内置成品 VBIOS；`scripts\显示补丁迁移.ps1` 通过 NvAPI 读取当前运行映像，交给 `scripts\生成显示VBIOS.ps1` 生成 V19（含 #51 变体支持），或由用户提供原版 327KB/1MB 文件。上游 `display\` 参考脚本也随包附带（MIT）。
- **旧 Gen2 Windows 侧重训与早期 OnlyEFI**：`BardKing-CN/CMP40HX-Unlock-OnlyEFI`（MIT；旧 OnlyEFI 仍归档）与本仓库自写的 `40hx-retrain-inpout.ps1`（`Copyright (c) 2026 nie2100`）；`WinRing0x64.sys` / `inpoutx64.sys` / `inpoutx64.dll` 归各自原作者。
- 本仓库自己写的脚本与文档（`Copyright (c) 2026 nie2100`）：**保留所有权利**（可自用、备份、修改；未经作者书面许可不得再分发、二次打包或转卖）。上游部分为 MIT，边界与逐项来源见 `THIRD_PARTY.md`、`LICENSE`。

## 免责声明

- 解锁会改引导链 / ESP / 固件启动项 —— **有变砖风险**（包内做了备份与回滚，详见 `oneclick/排查指引.md`）。
- 只对 **CMP 40HX** 做过实测：原生 `10DE:1F0B`（魔改 621.72）与官方驱动 + DEVID `10DE:1F07`（官方 621.14 历史验证；v3.2.0/3.2.1 用 621.47）两种模式；其它卡请自担风险。
- 官方驱动模式下 1F07/1F06 与零售 RTX 2070/2060 SUPER 的设备 ID 相同；同一台机器若还有真正的 2070/2060S，请勿使用 DEVID 模式（本包主脚本/显示脚本按 `SUBSYS_88041043` / `CC_0302` 定位 40HX）。
- 矿卡可能有暗病（PCIe 延长线场景实测出现过 `0x124` WHEA 硬件错误），与解锁无关。
- +2 SM / RT / 显示等额外解锁属于实验性功能，可能因芯片、BIOS、驱动不同而表现不同。
- 解锁行为可能违反 NVIDIA/游戏厂商的服务条款，请自行判断用途。

## 发布 / 分发注意

分发包请**只取 `oneclick/` 里清单内的文件**（或仓库 zip）；`oneclick/logs/`、`oneclick/state/`、`oneclick/backup/`、`oneclick/backup-EFI/`、`oneclick/backup-residue/`、`oneclick/backup-display-*.reg`、`oneclick/下一步-重启后看这里.txt`、`oneclick/一键解锁40HX-上次退出码.txt` 是运行产物（含开发机本机路径/机器名或状态），不要随包分发。`INVENTORY.txt` 是仓库完整性清单（`scripts/make-inventory.sh` 生成）。
