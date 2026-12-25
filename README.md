# CMP 40HX 一键解锁（算力 + PCIe Gen3 x16 + ReBAR 8 GiB + RT core + +2 SM）

> **三步**：解压 → 双击 `一键解锁40HX.bat`（先只读体检，再让你选）→ **完全关机**再开机
> → 登录后等约 15 秒 → 双击 `解锁状态检查.bat` 看结论（绿=解锁成功 / 红=未解锁未达标 / 黄=未开启未实测）。
>
> 当前合并 EFI（`oneclick/payload/gen3-custom/40HXUNLK.EFI`）：sha256
> `2fb5a8a3f4850b55920a26856d4e384dc86aff4d90ba448927b778a6840397a1`，510,464 B。
> 由 Cyridd/cmpunlocker v3.0.0 基线 + v3.1.5 的 +2 SM / RT core + cat3399 的 7-Gate 显示补丁合并编译。

---

## 下载

| 你要什么 | 怎么拿 |
|---|---|
| **一键包（装机器只用它）** | [点此下载 `40hx-oneclick.zip`](https://github.com/nie2100/40hx-unlock-recovery/releases/latest/download/40hx-oneclick.zip)（约 7 MB）→ 解压 → 双击 `一键解锁40HX.bat` |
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
| RT core | 0 | 34 个（`OPT_SM_TTU_EN=1`，DirectX 12 Ultimate / 12_2） |
| SM / CUDA cores | 34 SM / 2176 | 36 SM / 2304（**仅非缺陷芯片**；缺陷 TPC 保持禁用，仍 34 SM） |
| 显示输出（仅 ASUS CG161P 等带接口的板） | 无 | 7-Gate 显示探针 + J5 DVI-D→HDMI；J1 DP 还需 Windows 侧 V19 VBIOS/注册表覆盖 |

> `+2 SM` 是否成功取决于芯片的 TPC 缺陷位，EFI 自动判断：日志里 `tpc_unlk=1 sms=36` = 开核成功；
> `sms=34` = 这颗芯片的 TPC 有缺陷，EFI 按设计保持禁用（不是失败）。
>
> 显示解锁的 J5 HDMI 已在本机 ASUS CMP 40HX 验证（验证时已启用 V17/V19 的 Windows 侧 VBIOS 覆盖）；
> 本包只包含 EFI 里的 7-Gate 探针与 J5 初始化，不含 Windows 侧 V17/V19 VBIOS 覆盖与注册表写入——那部分见
> [cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock)。J1 原生 DP 的上游方案
> （V19）本机尚未实测。

---

## 前提

| 项 | 要求 |
|---|---|
| 系统 | 真机 Windows，UEFI + GPT；不支持 Legacy BIOS / MBR |
| Secure Boot | **必须关闭**（EFI 未签名；开着会静默不执行） |
| BIOS | **Above 4G Decoding = Enabled**；要 ReBAR 还要 **Re-Size BAR Support = Enabled**；CSM / Fast Boot 建议 Disabled；x16 槽 PCIe 速率设 Auto |
| BitLocker | 关闭或暂停（改 ESP/启动项时避免恢复密钥） |
| 显卡 | CMP 40HX（`VEN_10DE&DEV_1F0B`），NVIDIA 驱动已安装（621.72 实测） |
| GSP | 驱动默认即可（`EnableGpuFirmware=1/0` 都实测可用；本包不再强制改它） |
| 快速启动 | 安装时会自动关闭 |
| 安全软件 | 允许写 ESP/固件启动项；如被拦截，把本包目录与 `payload\gen3` 加进信任区 |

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
| **1** | 算力 + PCIe Gen3（装 v3.0.0 官方 EFI + Gen3 登录任务，不启用 ReBAR；**会覆盖 ESP 上的合并 EFI**，之后要用选项 2/5 重新部署） |
| **2** | **推荐**：算力 + Gen3 + ReBAR 8 GiB + RT core + +2 SM + 7-Gate 显示（v3 安装后自动部署合并 EFI） |
| **3** | 只修 Windows 侧 Gen3 设置（`GEN3.CFG` + `RMPcieLinkSpeed=0x5` + 登录任务）；要求 Gen3 EFI 已装，不改 EFI/启动项/ReBAR |
| **4** | 旧 ReBAR 链（回退方案；已知会把最大链路压回 Gen2） |
| **5** | 手动重新部署合并 EFI（先回滚旧链，再部署 `payload\gen3-custom\40HXUNLK.EFI`） |
| **f / r / u / x** | 强行安装 / 只体检 / 撤销 ReBAR（保留算力与 Gen3）/ 先去 BIOS 改设置 |

   直接回车 = 采纳推荐项。首次约 1 分钟，会弹管理员授权。
3. **完全关机再开机**（开始菜单 → 关机，不是“重启”，最好拔掉电源线等 10 秒）；开机会先闪一段
   40HX 解锁固件的跑码界面 → 进 Windows **等约 15 秒** → 双击 **`解锁状态检查.bat`**。

> 选项 2 会调用 `payload\gen3\40HXInstaller.exe -y`：写 `\EFI\40HX\40HXUNLK.EFI`、更新
> `\EFI\Boot\bootx64.efi` 兜底（原文件备份为 `bootx64.efi.40hx.bak`）、注册/更新 `40HX Unlock`
> 启动项并置首位、注册登录任务 `40HX PCIe Gen3 Bring-up`（登录后约 15 秒运行）、写
> `RMPcieLinkSpeed=0x5` 与 `GEN3.CFG`、关闭快速启动、清理旧 Gen2 残留；随后把 EFI 替换为合并版并设置
> `--experimental-rebar` loadoptions。选项 3 之后用 `40HXInstaller.exe -gen3-enable` 即可补设置。

---

## 怎么确认成功

| 检查 | 怎么查 | 期望 |
|---|---|---|
| 快捷状态 | 双击 `解锁状态检查.bat`（只读） | 绿=解锁成功项 / 红=未解锁未达标项 / 黄=未开启未实测项；含 设备状态码 / 算力解锁 unlocked=true / PCIe 最大 Gen3 且宽度 x16 / ReBAR BAR1 8192 / Gen3 任务 / RMPcieLinkSpeed 0x5 / 算力实测（FP32≥7.0、FP16≥13、Tensor≥40、显存≥330）/ PCIe 带宽实测（H2D/D2H ≥9 GB/s）；末尾 `==== 结论 ====` 行 |
| 官方状态 | 管理员：`payload\gen3\40HXInstaller.exe -status -lang zh` | `PCIe Gen3 x16 (max Gen3) | BAR1 8192 MiB | dp4a=… TOPS WMMA_FP16=… TFLOPS unlocked=true` |
| ReBAR | `解锁状态检查.bat` 或 `nvidia-smi -q -d MEMORY` | BAR1 = 8192 MiB（未开是 64 MiB） |
| 开核 + RT core | ESP `\EFI\40HX\LOGS\` 最新 `L*.LOG`（或 `收集EFI日志.cmd`） | `GEN3_SHADOWS … ttu=1 ss_or=0 tpc_unlk=1 sms=36`、`DISPLAY_PROBE ran=true`；`sms=34` = 缺陷 TPC 保持 34 SM |
| Windows 侧开核/RT | `dxdiag` 看 Feature Levels；CUDA 查 `MULTIPROCESSOR_COUNT` | Feature Levels 含 `12_2`（RT/DXR）；SM 数 = 36（非缺陷芯片） |
| 开机 EFI 日志其它行 | ESP `\EFI\40HX\LOGS\L<最新>.LOG` | `CMPUNLOCKER-GEN3: RESULT Ok(())`、`CMPUNLOCKER-REBAR: RESULT Active BAR1=… attempt=N`、`SS0=Some(88888888)` |

> `nvidia-smi` 的 `pcie.link.gen.current` 空闲时可能显示 1（省电降速），**别当失败**；看最大链路、实测带宽或状态结论。
> 合并 EFI 的日志 `GEN3_SHADOWS` 新增 `ttu` / `ss_or` / `tpc_unlk` / `sms` 字段；没有这些字段或 `ttu=0` = 还是旧 EFI，
> 用选项 2/5 重新部署。

---

## 实测机型

| 平台 | 配置 | 结果 |
|---|---|---|
| **ASUS CMP 40HX**（`10DE:1F0B`，SUBSYS 8804，2026-12-25） | VBIOS `90.06.67.00.04`，驱动 621.72，新合并 EFI；7-Gate 显示 | `GEN3_SHADOWS … ttu=1 ss_or=0 tpc_unlk=1 sms=36`、`DISPLAY_PROBE ran=true`、ReBAR Active、Gen3 任务 SUCCESS；CUDA 36 SM（2304 核）、`dxdiag` Feature Levels `12_2` |
| **MSI Z370-A PRO (MS-7B48)**（2026-12-24） | BIOS `2.D3 Modified by dsanke`，Xeon E-2186G，PEG x16，驱动 621.72，VBIOS `90.06.67.00.04` | `CMPUNLOCKER-REBAR: RESULT Active … attempt=0`、`CMPUNLOCKER-GEN3: RESULT Ok(())`；`PCIe Gen3 x16 (max Gen3) | BAR1 8192 MiB | dp4a=24.7 TOPS WMMA_FP16=50.0 TFLOPS unlocked=true` |
| X99（2026-12-22，案例来源机） | 40HX + 当时版合并 EFI（sha256 `e80d4e9f…`，含 down-search 选址回退） | 该机首启在 `0xA00000000` 被仲裁拒绝（`ApertureRejected`），据此加入 down-search 回退；此行为案例来源记录，本仓库可复核的完整实机证据为上表 Z370 与 ASUS 两台 |

> Z370 的验证基于加入 +2 SM/RT/7-Gate 之前的合并 EFI（`e80d4e9f…`）；ASUS 机验证的是当前 `2fb5a8a3…`。
> 2026-12-24 的 Z370 记录在 `archive/移出一键包-20261224/文档/Gen3+ReBAR-实机验证-20261224.md`；
> 2026-12-25 的 ASUS 记录见 `oneclick/README.md` 版本记录与 Release 说明。

---

## 常见问题

| 现象 | 怎么办 |
|---|---|
| **开核 / RT 没生效或不显示那几行日志** | ① 看日志是否有 `GEN3_SHADOWS … ttu=1 …`：没有 = ESP 还是旧 EFI（或跑过选项 1 把合并 EFI 覆盖了）→ 用选项 2/5 重新部署；② `sms=34` = 芯片 TPC 缺陷，保持 34 SM（正常）；③ `DISPLAY_PROBE ran=true` 才是 7-Gate 已执行 |
| **ReBAR 没到 8192 MiB（BAR1 仍 64）** | ① 查 BIOS：`Above 4G memory/Crypto Currency mining` 与 `Re-Size BAR Support` 都开、CSM 关；改完完全关机再开；② 仍不行：`收集EFI日志.cmd` 看 `CMPUNLOCKER-REBAR: RESULT <原因>`（`ApertureRejected`/`NoWindow`/`XveRejected`） |
| **Gen3 任务已注册但最大链路还是 Gen2/Gen1；BIOS 看不到 `40HX Unlock`** | 部分微星固件不认自定义 UEFI 启动项（`{fwbootmgr} displayorder` 每次被改回只剩 `{bootmgr}`）。管理员执行 `bcdedit /set {bootmgr} path \EFI\40HX\40HXUNLK.EFI`（EFI 跑完自己 chainload `\EFI\Microsoft\Boot\bootmgfw.efi`）；回滚 `…path \EFI\Microsoft\Boot\bootmgfw.efi` |
| **装完黑屏 1~2 分钟 / 设备管理器 40HX 代码 43** | `设备管理器 → 显示适配器 → 右键 40HX → 禁用设备 → 停 3~5 秒 → 启用设备` → 完全关机再开机 → 再跑 `解锁状态检查.bat` |
| **开机后算力又掉了 / ESP 没有本次开机的日志** | 这次开机解锁固件没被执行：确认 `40HX Unlock` 在启动顺序第一、Fast Boot 关、CSM 关、完全关机（不是重启） |
| **显示类键换了（换主板/换槽后 max 只有 Gen2、任务 exit 1）** | Windows 会给新实例建新的显示类键；往当前实例键写 `RMPcieLinkSpeed=5`（DWORD）后重启即可。`EnableGpuFirmware=0/1` 都可正常解锁、Gen3、ReBAR，别反复改 |
| **7-Gate 跑了但显示器没画面** | 本包的 EFI 只做 J5 最小初始化 + 显示探针；J5 HDMI 需要 Windows 侧 V17/V19 VBIOS 覆盖（`cat3399` 项目），J1 DP 还需要 V19 覆盖 + 清理 Pin 15/17 氧化并确认物理座焊接（上游作者样本验证，本机尚未实测）。详见 `cat3399/cmp40hx-display-unlock` |
| **选项 1 之后 RT / +2 SM / ReBAR / 显示没了** | 选项 1 装的是 v3.0.0 官方 EFI（会覆盖合并 EFI）。重新运行 `一键解锁40HX.bat` 选 **2** 或 **5** 部署合并 EFI |
| **ACE 提示 / 游戏要“重启修复”** | 本方案不加载第三方驱动、不碰 ACE（旧 Gen2 方案才需要 ACE 修复，已归档） |
| **要远程排查/出报告** | 双击 `收集EFI日志.cmd`（只读，收 ESP 固件日志出 zip）+ 截图 `解锁状态检查.bat` 输出发回；按现象/退出码查 `oneclick/排查指引.md` |

---

## 卸载 / 回退

双击 **`一键卸载.cmd`**（先回滚旧 ReBAR 链 / 合并 EFI，再调用 v3 卸载器并清理旧 Gen2 残留）；算力在下一次开机恢复
未解锁状态（本来每次开机临时写）。

- 只关 ReBAR、保留算力与 Gen3：`一键解锁40HX.bat` 选 `u`。
- 恢复合并 EFI 部署前的 v3 EFI：`恢复合并前EFI.cmd`。
- 走旧链（选项 4）后回原生引导：`恢复Gen3原引导.cmd`。
- 只想改 Windows 侧 Gen3：`一键修复Gen3.cmd`。

---

## 仓库结构

```
README.md                       本文（项目总览）
oneclick/                       ★ 一键包（装机器只用这里）
   一键解锁40HX.bat            唯一入口：体检 + 菜单（1/2/3/4/5/f/r/u/x）
   解锁状态检查.bat / .ps1     只读状态检查（彩色 + CUDA 实测算力/带宽）
   一键修复Gen3.cmd            只修 Windows 侧 Gen3 设置
   一键卸载.cmd                卸载（先回滚链/合并 EFI，再调 v3 卸载器）
   启用合并Gen3-ReBAR.cmd/.ps1 部署合并 EFI（选项 5；选项 2 自动调用）
   启用旧ReBAR-Gen3.cmd/.ps1   旧 ReBAR 链（选项 4，回退）
   恢复合并前EFI.cmd / 恢复Gen3原引导.cmd
   收集EFI日志.cmd/.ps1        收 ESP 的 EFI 日志（只读）
   payload\gen3\               v3.0.0 官方工具：40HXInstaller/40HXCheck/40HXUninstaller + EFI + SHA256SUMS
   payload\gen3-custom\        ★ 合并 EFI（2fb5a8a3…，510,464 B）+ 改后源码 + copy_efi_verified.ps1
   payload\EFI\40HXUNLK-REBAR-CHAIN.EFI   旧 ReBAR EFI 链式改写版（选项 4 回退）
   README.md / 排查指引.md / LICENSE / THIRD_PARTY.md
archive/                        旧方案与历史文件（见 archive/README.md）
   oneclick-旧Gen2-20261219a/   2026-12-19 Gen2 一键包（WinRing0/inpoutx64 + PostBind）
   onlyefi-era-2026/            2026-09~10 OnlyEFI 时代资料
   移出一键包-20261224/         2026-12-24 精简移出的旧工具/文档/驱动载荷
   移出一键包-20261225/         被替换的旧合并 EFI（e80d4e9f…）及源码
scripts/make-inventory.sh       重新生成 INVENTORY.txt（md5 + 大小 + 相对路径）
INVENTORY.txt / LICENSE / THIRD_PARTY.md
```

---

## 原理

- **算力**：ESP 的 `\EFI\40HX\40HXUNLK.EFI` 每次开机由固件执行（未签名，Secure Boot 必须关），把 `SS0/SS1`
  写回 `0x88888888 / 0x8` 并清理相关熔丝影子，然后 chainload `\EFI\Microsoft\Boot\bootmgfw.efi` 进 Windows。
  发生在进 Windows 之前，ACE-BOOT 等驱动加载阶段的反作弊驱动根本参与不到。
- **Gen3 x16**：EFI 清三个 Gen3 disable fuse shadow（`DEBUGCTRL_PLM` / `XVE_B_PLM` / `XP3G_PLM0`）并置
  Gen3 XVE/XP 策略；Windows 侧写 `RMPcieLinkSpeed=0x5`，登录后 15 秒的 `40HX PCIe Gen3 Bring-up`
  （SYSTEM）通过 `nvlddmkm` RM 请求链路训练到 8 GT/s。
- **RT core / +2 SM**：合并 EFI 置 `OPT_SM_TTU_EN(0x21168)=1`（34 个 RT core，v3.1.5 机制），清 7 个
  `OPT_SM_SPEED_SELECT_*` 影子，并只清 GPC0..2 中 `DEFECTIVE=0 && DISABLE_CP=0` 的 TPC 禁用位
  （健康芯片 34→36 SM；缺陷 TPC 保持禁用）。未写 `FUSE_WDATA`、未发 `CMD_WRITE`。
- **7-Gate 显示**：合并 EFI 把 Gen3 的 3 个 PLM 门扩为 7 个（加 `FLOORSWEEP`、PMGR `E5C4`/`E2B0`/`E2B4`），
  执行 `DISPLAY_PROBE`（清显示熔丝影子 + J5 GPIO 初始化）；J5 HDMI/J1 DP 的 Windows 侧 VBIOS/注册表
  部分不在 EFI 内（见 `cat3399/cmp40hx-display-unlock`）。
- **ReBAR 8 GiB**：只能在开机 EFI 阶段做。官方 v3.0.0 EFI 在 `restore_gates` 关掉 PLM gate 之后才调 ReBAR，
  XVE 写入被拒（`XveRejected`、BAR1 仍 64 MiB）。合并 EFI 用 `run_with_hook` 把 ReBAR 放到 Gen3 XVE 策略写完、
  PLM gate 尚未关闭的窗口：把 XVE sizeField 置 13（8 GiB）、重编 64 位 BAR1 与上游桥预取窗口，读 VRAM 校验通过
  才保留；首个候选失败时从桥窗口向下按 8 GiB 逐块 down-search（X99 平台用得到）。失败整体回滚，算力/Gen3 不受影响。
- **为什么归档 Gen2**：Gen2 方案要在 Windows 侧加载 `WinRing0x64.sys` / `inpoutx64.sys` 直接改 PCIe 寄存器再重训，
  被 ACE / 杀软 / 易受攻击驱动策略围追堵截；Gen3 方案在 EFI 阶段完成且带宽翻倍。

---

## 来源与许可

- **Gen3 / ReBAR / +2 SM / RT core**：`Cyridd/cmpunlocker`（MIT；v3.0.0 基线，合并 v3.1.5 的 TPC/TTU/speed-select 改动；
  https://github.com/Cyridd/cmpunlocker ，源码源自 `PZH1gdmu/CMP40HX-Unlock`）。
- **7-Gate 显示解锁补丁**：`cat3399/cmp40hx-display-unlock`（MIT；https://github.com/cat3399/cmp40hx-display-unlock）。
- **旧 Gen2 方案与早期 OnlyEFI**：`PZH1gdmu/CMP40HX-Unlock`、`BardKing-CN/CMP40HX-Unlock-OnlyEFI`（MIT；已归档）。
- 本仓库自己写的脚本与文档（`Copyright (c) 2026 nie2100`）：**保留所有权利**（可自用、备份、修改；未经作者书面许可
  不得再分发、二次打包或转卖）。上游部分为 MIT，边界与逐项来源见 `THIRD_PARTY.md`、`LICENSE`，以及
  `oneclick/payload/gen3-custom/source/README.txt`。

---

## 免责声明

- 解锁会改引导链 / ESP / 固件启动项 —— **有变砖风险**（包内做了备份与回滚，详见 `oneclick/排查指引.md`）。
- 只对 **CMP 40HX（`10DE:1F0B`）** 做过实测；其它卡请自担风险。
- 矿卡可能有暗病（PCIe 延长线场景实测出现过 `0x124` WHEA 硬件错误），与解锁无关。
- +2 SM / RT / 显示等额外解锁属于实验性功能，可能因芯片、BIOS、驱动不同而表现不同。
- 解锁行为可能违反 NVIDIA/游戏厂商的服务条款，请自行判断用途。

## 发布 / 分发注意

分发包请**只取 `oneclick/` 里清单内的文件**（或仓库 zip）；`oneclick/logs/`、`oneclick/state/`、`oneclick/backup/`、
`oneclick/backup-EFI/` 是运行产物（含开发机本机路径/机器名），不要随包分发。`INVENTORY.txt` 是仓库完整性清单
（`scripts/make-inventory.sh` 生成）。
