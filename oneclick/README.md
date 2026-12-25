# CMP 40HX 一键解锁（算力 + PCIe Gen3 + ReBAR 8 GiB + RT core + +2 SM）

> **三步**：解压 → 双击 `一键解锁40HX.bat`（先只读体检，再让你选）→ **完全关机**再开机
> → 登录后等约 15 秒 → 双击 `解锁状态检查.bat` 看结论（绿=解锁成功 / 红=未解锁未达标 / 黄=未开启未实测）。
>
> **2026-12-22 变更**：本包原来的 PCIe **Gen2** 方案（WinRing0x64 / inpoutx64 直写 PCIe 寄存器 +
> `CMP40HX Gen2 PostBind` 开机任务）已整套替换为 **CMP40HX-Windows-v3.0.0 的 Gen3 方案**：
>
> 1. **v3 Rust FULL EFI**：开机清掉三个 Gen3 disable fuse shadow，同时继续解锁算力
> 2. **Windows 侧**：`RMPcieLinkSpeed=0x5` + 计划任务 `40HX PCIe Gen3 Bring-up`
>    （登录后 15 秒由 `nvlddmkm` RM 把链路切到 Gen3 x16）
> 3. **ReBAR**：官方 v3.0.0 的 `app/src/unlock.rs` 在 Gen3 完成、`restore_gates` 关闭三个 PLM gate
>    之后才调用 ReBAR；此时 ReBAR 的 XVE 配置写入会失败（`XveRejected`），BAR1 保持 64 MiB。
>    本包选项 2 在安装 v3 后自动部署**单 EFI 合并版**，在 Gen3 XVE 策略后、PLM 关门之前执行
>    ReBAR，并带 down-search 选址回退（处理 X99 上 0xA00000000 不被路由的 `ApertureRejected`）；
>    选项 5 可手动重新部署。选项 4 是旧完整 EFI 链的回退方案（会覆盖 Gen3，不建议作为最终方案）。
>
> 全程**不加载第三方内核驱动**，不再需要停 ACE、不再部署 WinRing0/ThrottleStop/inpoutx64。
>
> **算力解锁**和 **ReBAR 8 GiB** 两个功能仍然保留（菜单里的选项 1 / 2 / 4 / 5），
> Gen3 解锁必须用带 Gen3 熔丝影子的 v3 EFI，原来的 OnlyEFI 没有这个能力；选项 2 会自动部署
> 合并版，选项 5 可手动重新部署；合并版是把 ReBAR 合进 v3 EFI 本体，不是把启动项换回旧 EFI。
> 旧 Gen2 / OnlyEFI 的入口、工具、文档、旧驱动载荷已**移出本包**（放仓库 `archive/`：`oneclick-旧Gen2-20261219a/`、
> `onlyefi-era-2026/`、`移出一键包-20261224/`）；本包根目录只留新方案真正用到的脚本与 `payload\`。
>
> **2026-12-24 更新**：ReBAR 8 GiB 的 BIOS 前提补全 —— 除了 `Above 4G Decoding`，还要把
> **`Re-Size BAR Support` 打开**（微星 Z370-A PRO + BIOS 2.D3 + 驱动 621.72 实测：只开 Above 4G 时
> 64 位 MMIO 窗口只有约 2 GiB，8 GiB BAR1 放不下；打开后合并 EFI 首次选址 `0x400000000` 直接成功，
> 算力 + Gen3 x16 + ReBAR 8 GiB 三全）。`解锁状态检查.bat` 会按颜色输出各项，并在末尾给出一行 `==== 结论 ====`。
>
> **2026-12-25 更新**：`payload\gen3-custom\40HXUNLK.EFI` 升级为 **7-Gate 显示解锁 + v3.1.5 的 +2 SM / RT core**
> （sha256 `2fb5a8a3…`，510,464 B）：非缺陷芯片 34→36 SM（2304 CUDA cores）、RT core（DirectX 12 Ultimate / 12_2）打开，
> 同时保留算力、Gen3 x16 与 ReBAR 8 GiB。是否开核看 EFI 日志 `GEN3_SHADOWS … ttu=1 ss_or=0 tpc_unlk=1 sms=36`
> （`sms=34` = 缺陷 TPC，保持 34 SM，不是失败）。
> **选项 1 会装 v3.0.0 官方 EFI 并覆盖 ESP 上的合并 EFI（丢掉 RT / +2SM / 显示解锁 / ReBAR 合并）；要这些功能请用选项 2 或 5 重新部署。**

---

## 下载 / 安装

本包已经包含 v3 工具（`payload\gen3\`），不需要另外下载：

```
payload\gen3\40HXInstaller.exe     v3.0.0 安装器（EFI + Gen3 策略 + 登录任务）
payload\gen3\40HXCheck.exe         v3.0.0 官方图形自检（算力 / PCIe / GSP / ReBAR）
payload\gen3\40HXUninstaller.exe   v3.0.0 卸载器
payload\gen3\EFI\40HXUNLK.EFI      v3 官方解锁固件（Gen3 + 算力；ReBAR 需合并版）
```

校验值见 `payload\gen3\SHA256SUMS.txt`；主脚本每次安装前都会校验工具和固件哈希。

---

## 前提

| 项 | 要求 |
|---|---|
| 系统 | 真机 Windows，UEFI + GPT；不支持 Legacy BIOS / MBR |
| Secure Boot | **必须关闭**（v3 EFI 未签名；开着会静默不执行） |
| BIOS | **`Above 4G memory/Crypto Currency mining`（= Above 4G Decoding）= Enabled**；**要 ReBAR 还要 `Re-Size BAR Support` = Enabled**（没有这项就只开 Above 4G）；CSM / Fast Boot 建议 Disabled；x16 槽 PCIe 速率设 Auto |
| BitLocker | 关闭或暂停（改 ESP/启动项时避免恢复密钥） |
| 显卡 | CMP 40HX（`VEN_10DE&DEV_1F0B`），NVIDIA 驱动已安装 |
| GSP | 驱动默认即可（本包不检查/不写 GSP；`EnableGpuFirmware=1/0` 都实测可用） |
| 快速启动 | 安装时会自动关闭 |
| 安全软件 | 允许写 ESP/固件启动项；厂商安装器需要管理员。如被拦截，把本包目录、`payload\gen3`、`C:\ProgramData\CMP40HXGen3` 加进信任区 |

> BIOS 里没有 Above 4G Decoding 的主板可以跳过该项；但 ReBAR 8 GiB 需要它。**微星 Z370-A PRO + BIOS 2.D3 实测：
> 只开 Above 4G 时 64 位 MMIO 窗口只有约 2 GiB（`0x2F90000000..0x3000000000`），放不下 8 GiB BAR1（还要求 8 GiB 对齐）；
> 把 `Re-Size BAR Support` 也设 Enabled 之后窗口才够大（EFI 首次选址 `0x400000000`，`attempt=0` 直接 Active）。**
> 第一次开机时 EFI 会自证，失败会整体回滚，系统照常启动，只是 ReBAR 没开。
>
> Gen3 / ReBAR 都是易失的硬件行为，依赖平台、BIOS 和 NVIDIA 驱动。v3.0.0 上游只在特定显卡/平台/驱动
> （文档记录为 NVIDIA 621.01）做过完整验证；本包不能保证所有主板/驱动组合都成功。若失败，请保留
> `logs\Gen3-*.log` 和 `%LOCALAPPDATA%\40HXUnlock\logs\` 里的官方日志。

---

## v3 安装器会改哪些引导项

为了和官方 v3.0.0 的 Gen3 方案保持一致，选项 1/2 会调用 `40HXInstaller.exe -y`，它通常会：

- 写 `\EFI\40HX\40HXUNLK.EFI`，并按 v3 的 dual-path 方式更新 `\EFI\Boot\bootx64.efi` 兜底（原文件备份为
  `bootx64.efi.40hx.bak`；卸载器会处理）；
- 创建/更新固件启动项 `40HX Unlock`，并把它放到第一位（本包脚本随后核对并修正 BootOrder）；
- 注册登录任务 `40HX PCIe Gen3 Bring-up`（SYSTEM，登录后约 15 秒运行）；
- 写入 `RMPcieLinkSpeed=0x5`、`\EFI\40HX\GEN3.CFG`，并关闭快速启动；
- 清理旧的 Gen2 任务/驱动残留。
- 选项 2 在安装器完成后还会自动把 `40HXUNLK.EFI` / `bootx64.efi` 替换为合并 EFI，并设置
  `40HX Unlock` 的 ReBAR loadoptions（见下文“合并 Gen3 + ReBAR 单 EFI”）。

> 只运行 `payload\gen3\40HXInstaller.exe -rebar` 不会让默认 Gen3 开机的 ReBAR 真正执行：
> 该安装器内嵌的 v3.0.0 EFI 在 Gen3 的 PLM gate 关闭之后才调用 ReBAR，XVE 写入会失败。
> 请用选项 2 或 5 部署本包的合并 EFI。

本包脚本另外会删除旧的 `40HX Unlock + ReBAR` / `40HX REBAR TEST` 固件启动项（避免误进旧 EFI），
并把旧 Gen2 的 `CMP40HX Gen2 PostBind` 等任务清掉。具体以安装器自己的日志为准。

## 用法

双击 `一键解锁40HX.bat`。脚本先做只读体检，然后让你选：

| 选项 | 做什么 |
|---|---|
| **1** | 解锁算力 + PCIe Gen3（安装 v3.0.0 官方 EFI + Gen3 登录任务，不启用 ReBAR）；**会覆盖 ESP 上的合并 EFI**（丢 RT / +2SM / 显示 / ReBAR 合并），之后要选 2 或 5 重新部署 |
| **2** | 解锁算力 + PCIe Gen3 + ReBAR 8 GiB + RT core + +2 SM + 7-Gate 显示（v3.1.5 合并 EFI；安装 v3 后自动部署合并 EFI） |
| **3** | 只修复 Gen3 的 Windows 侧设置（`GEN3.CFG` + `RMPcieLinkSpeed=0x5` + 登录任务）；**要求 Gen3 EFI 已装**，不改算力 EFI/启动项/ReBAR |
| **4** | 改用**旧 ReBAR EFI**（链式：v3 Gen3 → 旧 ReBAR → Windows）；**要求先装好 v3 Gen3**，详见下面“旧 ReBAR 链”（回退方案） |
| **5** | **单 EFI 合并版**（手动重新部署：先回滚旧链，再部署 `payload\gen3-custom\40HXUNLK.EFI`，含 Gen3 + ReBAR + RT core + +2 SM + 7-Gate 显示 + 算力） |
| **f** | 强行安装（跳过本脚本的体检劝退；由 v3 安装器执行） |
| **r** | 只体检，什么都不改 |
| **u** | 撤销 ReBAR（选项 2/3 关 v3 策略；选项 4 会先回滚旧 ReBAR 链；选项 5 仍是 v3 `-norebar`；算力和 Gen3 保留） |
| **x** | 先去 BIOS 改设置，本次什么都不改 |

也可以带参数直跑：

```bat
一键解锁40HX.bat 1
一键解锁40HX.bat 2
一键解锁40HX.bat 3
一键解锁40HX.bat 4
一键解锁40HX.bat 5
一键解锁40HX.bat f
一键解锁40HX.bat r
一键解锁40HX.bat u
```

### 安装后必须做

1. **完全关机再开机**（开始菜单 → 关机，最好拔电 10 秒再开）。**不是“重启”**。
   算力解锁和 Gen3 熔丝影子清除都在开机 EFI 阶段完成。
2. 开机时若看到 `40HX Unlock` 跑码界面，属正常现象。
3. 进入 Windows 后**等待约 15 秒**，让 `40HX PCIe Gen3 Bring-up` 任务把链路切到 Gen3 x16。
4. 双击 `解锁状态检查.bat`（只读；绿/红/黄 + 末尾「结论」），或运行 `payload\gen3\40HXCheck.exe` 复核。

> 安装后执行 `RMPcieLinkSpeed=0x5` 和 `40HX PCIe Gen3 Bring-up` 是 v3 的 Windows 侧 Gen3 激活方式；
> 如果任务还没跑完，`nvidia-smi` 的 `pcie.link.gen.current` 可能仍显示 Gen1（省电降速），以 `40HXCheck.exe`
> 或 `解锁状态检查.bat` 读到的 Gen3 状态为准。

### 合并单 EFI（选项 2 自动 / 选项 5 手动，含 Gen3 + ReBAR + RT core + +2 SM + 7-Gate 显示）

官方 v3.0.0 在 `app/src/unlock.rs` 先调用 `gen3::execute`，Gen3 内部的 `restore_gates` 关闭
三个 PLM gate 之后才调用 `rebar::execute`；此时 ReBAR 对 XVE/BAR 的配置写入不再可靠，本机日志
表现为 ReBAR 的 `RESULT XveRejected`，BAR1 仍是 64 MiB。旧链选项 4 又把旧完整 ReBAR EFI
接在后面，旧算力/Gen2 预置会把 Gen3 覆盖，最终只能 BAR1 8192 但最大 Gen2。

合并 EFI 在 v3.0.0 Rust EFI 源码基础上做了三组修改：上一版的 ReBAR hook、cat3399 的
7-Gate 显示解锁补丁、以及 v3.1.5 的 TPC +2 SM / RT core（TTU）：

- `core/src/gen3.rs`：新增 `run_with_hook`，在 Gen3 XVE 策略已经设置、PLM gate
  **尚未关闭** 时调用 hook；GATES 扩为 7 门（加 FLOORSWEEP / PMGR E5C4 / E2B0 / E2B4），
  并执行 `run_display_probe`；按 v3.1.5 置 `OPT_SM_TTU_EN=1`、清 7 个 `OPT_SM_SPEED_SELECT_*`、
  只清非缺陷且非 CP 的 TPC 禁用位（+2 SM）；
- `app/src/gen3.rs`：hook 里执行 ReBAR relocation；`DISPLAY_PROBE` 日志与 J5 GPIO 初始化；
  `GEN3_SHADOWS` 日志新增 `ttu` / `ss_or` / `tpc_unlk` / `sms` 字段；
- `app/src/unlock.rs`：Gen3 开启时 ReBAR 由 Gen3 内部完成，不再在关门后再跑一次；payload 校验哈希为 7-Gate 版。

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
  `2fb5a8a3f4850b55920a26856d4e384dc86aff4d90ba448927b778a6840397a1`，510,464 B）

部署入口：

- 选项 **2** 安装 v3 后会自动调用本部署；也可以选 **5**，或双击 `启用合并Gen3-ReBAR.cmd`
  手动重新部署。
- 脚本会先把选项 4 的旧链回滚（恢复原生 Windows Boot Manager），备份当前
  `40HXUNLK.EFI` / `bootx64.efi` 到 `.pre-merge.bak`，再替换成合并 EFI，并写
  `GEN3.CFG=1`、`REBAR.CFG=1`，同时把 `40HX Unlock` 启动项的 loadoptions 设为
  `40HXUNLK.EFI --experimental-rebar`（清掉选项 1 可能留下的 `norebar`）。
- 不改 v3 的 Gen3/REBAR 任务和注册表；不改 `bootmgfw.efi`。
- 回退：`恢复合并前EFI.cmd`（恢复部署前 v3 EFI；旧链可再选 4）。

注意：

- 若之前用选项 1 覆盖过合并 EFI，需要重新选 2/5 部署；选项 1 会覆盖合并 EFI（装 v3.0.0 官方 EFI，没有 RT / +2SM / 显示 / ReBAR 合并）。
- 新合并 EFI（2026-12-25）在旧版基础上：**+2 SM**（只对非缺陷芯片生效，34→36 SM）、**RT core**
  （`OPT_SM_TTU_EN=1`，DirectX 12 Ultimate / 12_2）、**7-Gate 显示解锁**（含 J5 GPIO 初始化；ASUS CG161P 的
  J1 原生 DP 还需 Windows 侧 V19 VBIOS/注册表覆盖，不在 EFI 内）；不包含 v3.1.5 的 DEVID swap。
- 验证是否开核/RT（看 ESP `\EFI\40HX\LOGS\` 最新日志，或 `收集EFI日志.cmd`）：
  `GEN3_SHADOWS restored=… ttu=1 ss_or=0 tpc_unlk=1 sms=36` → 36 SM + RT 已开；
  `sms=34` → 芯片的 TPC 有缺陷，EFI 保持禁用（34 SM，正常现象）；
  `DISPLAY_PROBE ran=true` → 7-Gate 显示探针已执行。
  Windows 侧可用 `dxdiag` 看 Feature Levels 是否含 `12_2`。
- 2026-12-22 16:25 的合并 EFI 已加入 down-search，处理 X99 上 `0xA00000000` 不被路由导致的
  `ApertureRejected`：从当前桥窗口基址向下按 8 GiB 逐块尝试，每个候选都实际做 aperture 校验。
  若日志里仍是其它失败原因（`XveRejected` / `NoWindow` / `NoBridge`），请运行
  `收集EFI日志.cmd` 把 `logs\ESP-*.zip` 发回，根据日志继续调整。
- 该合并 EFI 由 v3.0.0 源码（MIT，Cyridd/cmpunlocker）重新编译，采用其中的 C
  ReBAR/BAR1 relocation 逻辑，并合并 v3.1.5 的 +2 SM / RT core 与 cat3399/cmp40hx-display-unlock
  （MIT）的 7-Gate 显示补丁；不是旧 `40HXUNLK-REBAR.EFI` 的完整副本。

### 旧 ReBAR 链（选项 4，2026-12-22 新增，回退方案）

本机 v3 EFI 自带的实验性 ReBAR 没有把 BAR1 拉到 8192 MiB，但旧包的 C 版
`40HXUNLK-REBAR.EFI` 在这台机器上可以。**不能直接把启动项换成旧 ReBAR EFI**：
那样会丢掉 v3 EFI 在开机阶段清除的 Gen3 fuse shadow，Gen3 会失效。

选项 4 的做法是把旧 ReBAR EFI **接在 v3 Gen3 EFI 后面**，链是：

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
- Windows 更新可能重新覆盖 `bootmgfw.efi`，使旧 ReBAR 链失效（Gen3 通常仍在）；重跑
  `一键解锁40HX.bat` 选 `4` 或 `启用旧ReBAR-Gen3.cmd` 即可恢复链。
- 回滚：`恢复Gen3原引导.cmd`；`一键卸载.cmd` 也会在卸载前自动尝试回滚旧 ReBAR 链。
- 不要把已归档的旧 `试跑REBAR.cmd` 当成这个链来用；它还是旧 Gen2 的直接部署工具。
- **选项 4 已实测会把最大链路压回 Gen2（BAR1 8192 但 Gen3 失效）**；它只作为回退方案。
  要真正的 Gen3 + ReBAR，请用选项 5 的单 EFI 合并版；选项 5 部署时会自动回滚掉旧链。

## 怎么算成功

| 检查 | 怎么查 | 期望 |
|---|---|---|
| 快捷状态 | 双击 `解锁状态检查.bat`（只读） | 颜色：绿=解锁成功项 / 红=未解锁未达标项 / 黄=未开启未实测项；逐项见 设备状态码 / 算力解锁 unlocked=true / PCIe 最大 Gen3 且宽度 x16 / ReBAR BAR1 8192 / Gen3 任务 / RMPcieLinkSpeed 0x5 / **算力检查实测**（FP32≥7.0、FP16≥13、Tensor≥40、显存≥330）/ **PCIe 速度检测实测**（H2D/D2H ≥9 GB/s = Gen3 x16）；末尾 `==== 结论 ====` 行 `全绿 -- 算力满血 + PCIe Gen3 x16 + ReBAR 8 GiB`（只选 1 没开 ReBAR 时为 `…（ReBAR 未开，属可选功能）`） |
| 官方图形自检 | 管理员运行 `payload\gen3\40HXCheck.exe` | dp4a / WMMA FP16 正常、PCIe Gen3 x16、GSP 正常、没有代码 43 |
| 状态命令行 | `40HXInstaller.exe -status -lang zh` | `GPU ... PCIe Gen3 x16 (max Gen3)` + `unlocked=true` |
| ReBAR（选了 2 / 4 / 5） | `解锁状态检查.bat` 或 `40HXCheck.exe` | BAR1 从 64 MiB 变为 8192 MiB（检查里显示绿色）；选项 5 应同时保持 PCIe Gen3 x16 |
| 开核 +2 SM / RT core（合并 EFI） | ESP `\EFI\40HX\LOGS\` 最新日志（或 `收集EFI日志.cmd`） | `GEN3_SHADOWS … ttu=1 ss_or=0 tpc_unlk=1 sms=36`、`DISPLAY_PROBE ran=true`；`sms=34` = 该芯片 TPC 缺陷，保持 34 SM；Windows `dxdiag` Feature Levels 含 `12_2` 即 RT 生效 |

> 选项 2 实际部署的是**合并 EFI**（选项 5 的同款），ReBAR 仍是**实验性**功能，需要平台支持；失败会回滚为 64 MiB，不会影响算力和 Gen3。
> 选项 4 是旧完整 C 版 ReBAR EFI 的链式回退（见上），已知会让最大链路退回 Gen2。
> 退回 ReBAR：选项 2/5 可在 `一键解锁40HX.bat` 里选 `u`；选项 4 用 `恢复Gen3原引导.cmd`（菜单选 `u` 也会先回滚旧链）。
> 合并 EFI 回退用 `恢复合并前EFI.cmd`；这些退回都不会移除算力/Gen3。

---

## 文件说明

```
一键解锁40HX.bat              唯一入口：提权、传参、体检、菜单（1/2/3/4/5/f/r/u/x）
一键解锁40HX.ps1              主实现：体检、菜单、调用 v3 工具 / 合并 EFI 部署
解锁状态检查.bat / .ps1        只读状态检查：算力解锁 / PCIe Gen3 / ReBAR / 实测 算力 + PCIe 带宽
                              （绿=解锁成功项，红=未解锁未达标项，黄=未开启未实测项；末尾「结论」）
一键修复Gen3.cmd              只修复 Windows 侧 Gen3 设置（RMPcieLinkSpeed + 登录任务）
一键卸载.cmd                  先回滚旧 ReBAR 链 / 合并 EFI，再调用 v3 卸载器并清理旧 Gen2 遗留
启用合并Gen3-ReBAR.cmd/.ps1    部署选项 5 的单 EFI 合并版（选项 2 自动调用；先回滚旧链）
启用旧ReBAR-Gen3.cmd/.ps1      启用选项 4 的旧 ReBAR + Gen3 链（回退用；已知会把最大链路压回 Gen2）
恢复合并前EFI.cmd             恢复部署合并 EFI 之前的 v3 EFI
恢复Gen3原引导.cmd            回滚旧 ReBAR 链（不卸载 v3/算力/Gen3）
收集EFI日志.cmd/.ps1           收 ESP 上的 v3/合并 EFI 日志与配置（只读，出 zip）
README.md / 排查指引.md        说明 / 按现象与退出码排查（Gen3 版）
payload\gen3\                  v3.0.0：40HXInstaller.exe / 40HXUninstaller.exe / 40HXCheck.exe / EFI / SHA256SUMS
payload\gen3-custom\            合并 EFI（40HXUNLK.EFI，510,464 B，sha256 2fb5a8a3…；Gen3 + ReBAR + RT core + +2 SM + 7-Gate 显示）+ 改后源码 + copy_efi_verified.ps1
payload\EFI\40HXUNLK-REBAR-CHAIN.EFI  旧 ReBAR EFI 的链式改写版（仅选项 4 回退用）
```

> 旧 Gen2 的 `Install-40HXUnlock.ps1`、`工具-测试与修复\`、`归档-旧版本\`、`文档\`、`GSP体检.cmd`、`一键诊断.cmd`、
> `payload\drivers\`、`payload\windows\` 等已移到仓库 `archive/移出一键包-20261224/`（本包不再携带）。
> 旧方案的完整包在 `archive/oneclick-旧Gen2-20261219a/`。

---

## 卸载

双击 `一键卸载.cmd` → 先确认 → UAC。它会先自动回滚选项 4 的旧 ReBAR 链（如果启用），
再调用 `payload\gen3\40HXUninstaller.exe`，并清理旧的 `CMP40HX Gen2 PostBind` /
`40HX PCIe Gen2 Bring-up` 任务和旧 Gen2 ReBAR 启动项。卸载后建议重启一次。
如果部署过选项 5 的合并 EFI，建议先用 `恢复合并前EFI.cmd` 恢复原 v3 EFI，再卸载。

> 旧 Gen2 的静态文件（例如 ESP 上的 `\EFI\40HX\40HXUNLK-REBAR.EFI` 和 `\EFI\40HX\drv`）可能仍留在磁盘上；
> 新入口已不再有启动项指向它们，也不加载它们，属无害残留。需要彻底清盘时请自行删除。

如果只想关掉 ReBAR 但保留算力和 Gen3：双击 `一键解锁40HX.bat` 选 `u`（选项 4 的旧链会先被回滚到原生 Windows 启动）。选项 5 的合并 EFI 会继续保留，只是 v3 ReBAR 策略被关。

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
7. 仍不行时，在管理员命令行运行：

```bat
payload\gen3\40HXInstaller.exe -gen3-enable -lang zh
payload\gen3\40HXInstaller.exe -gen3 -lang zh
```

然后看 `解锁状态检查.bat`。`-gen3-enable` 不会改 EFI。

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
官方 v3.0.0 的 ReBAR 在 `gen3::execute` 返回后才调用，此时 Gen3 的 `restore_gates` 已关闭
三个 PLM gate，ReBAR 的 XVE/BAR 配置写入失败（本机日志为 `RESULT XveRejected`），BAR1 仍是
64 MiB；这不是 BAR1 窗口不够。请用选项 **2**（安装后自动部署合并 EFI）或选项 **5** 手动重新部署，
并检查 BIOS Above 4G Decoding、CSM 是否关闭、有没有空闲的 64 位 MMIO 窗口。
仍失败时运行 `收集EFI日志.cmd`，合并 EFI 的日志里会有 ReBAR 的 BEGIN/RESULT 和具体失败原因。
不要用旧 `试跑REBAR.cmd` 或 `验证REBAR.ps1` 去测试新 v3 Gen3 方案——它们是旧 Gen2/ReBAR 架构；
选项 4 已经封装好链式流程，但会让最大链路回到 Gen2，只作为回退。

---

## 来源与许可

- **Gen3 安装器 / EFI / ReBAR**：`CMP40HX-Windows-v3.0.0`（Cyridd/cmpunlocker fork；MIT 源码，
  见 `payload\gen3\README.md`、`payload\gen3\FORK_CHANGES.md` 与 `THIRD_PARTY.md`）。
- **合并版单 EFI**：`payload\gen3-custom\40HXUNLK.EFI` 由 v3.0.0 Rust 源码重新编译，修改了
  `app/src/gen3.rs`、`app/src/unlock.rs`、`core/src/gen3.rs`、`core/src/rebar.rs`、`app/src/rebar.rs`：
  使 ReBAR 在 Gen3 XVE 策略后、PLM gate 关闭前执行；合并 Cyridd/cmpunlocker v3.1.5 的 +2 SM / RT core
  与 cat3399/cmp40hx-display-unlock（MIT）的 7-Gate 显示补丁；源码为 MIT，见 `THIRD_PARTY.md`。
- **旧 Gen2 方案与早期 OnlyEFI**：`PZH1gdmu/CMP40HX-Unlock`、`BardKing-CN/CMP40HX-Unlock-OnlyEFI`
  （MIT；历史保留，新入口不再使用）。
- **旧 ReBAR 链**：`payload\EFI\40HXUNLK-REBAR-CHAIN.EFI` 由旧
  `40HXUNLK-REBAR.EFI` 派生（MIT；只做了文件名等长替换），`启用旧ReBAR-Gen3.ps1` 是链式切换工具。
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
  `状态自检.bat` 重写并改名 **`解锁状态检查.bat` / `解锁状态检查.ps1`**：
  - 彩色输出：绿 = 解锁成功项 / 红 = 未解锁未达标项 / 黄 = 未开启未实测项；末尾一行「结论」；
  - 恢复**算力检查（实测）**（CUDA：FP32/FP16/Tensor/显存带宽，判据 FP32≥7.0、FP16≥13、Tensor≥40、显存≥330）
    与 **PCIe 速度检测（实测）**（H2D/D2H 实测带宽：≥9 GB/s = Gen3 x16 达标；Gen2 约 5.7–6.2、Gen1 约 3.5）；
    实测本机 Gen3 x16：FP32 8.47 TFLOPS / FP16 15.57 / Tensor 67.8 / 显存 382.5 GB/s，H2D 11.9 / D2H 12.7 GB/s；
  - 退出码：0 全绿 / 2 有红色项 / 3 核心通过但实测未完成（缺 csc.exe 等）。
  安装流程不再检查/不再写 GSP（`Ensure-GspEnabled` 已移除；GSP 开关保持驱动默认 —— Z370 实测 `EnableGpuFirmware=0` 也能三全）。
- **2026-12-25**：`payload\gen3-custom\40HXUNLK.EFI` 升级为 **7-Gate 显示 + v3.1.5 的 +2 SM / RT core 合并版**
  （sha256 `2fb5a8a3…`，510,464 B；旧版 `e80d4e9f…` 移入 `archive/移出一键包-20261225/`）。本机 ASUS CMP 40HX
  （`10DE:1F0B`、VBIOS `90.06.67.00.04`、驱动 621.72）实测：`GEN3_SHADOWS … ttu=1 ss_or=0 tpc_unlk=1 sms=36`，
  CUDA 读到 36 SM、`dxdiag` Feature Levels `12_2`、Gen3 任务 SUCCESS、ReBAR Active。注意选项 1 会覆盖合并 EFI。
