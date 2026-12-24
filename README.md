# CMP 40HX 一键解锁 —— 算力满血 + PCIe Gen3 x16 + ReBAR 8 GiB（三合一）

> **三步**：解压 → 双击 `一键解锁40HX.bat`（先只读体检，再让你选）→ **完全关机**再开机
> → 登录后等约 15 秒 → 双击 `解锁状态检查.bat` 看结论。
>
> **2026-12-24 起本仓库只维护新方案（Gen3）**：老的 PCIe Gen2 包（WinRing0x64 / inpoutx64 / PostBind 任务）
> 已整套挪进 `archive/`（见文末「归档」）。新方案全程**不加载第三方内核驱动**，不用停腾讯 ACE、
> 不用杀 `ACE-Tray.exe`、不用加驱动信任（杀软不再报 `Exploit/Vulndriver.ad`）。

---

## ⬇ 下载（点这一条就够，不用点 Code、不用看懂 GitHub）

| 你要什么 | 怎么拿 |
|---|---|
| **一键包（推荐；装机器只用它）** | [点此直接下载 `40hx-oneclick.zip`](https://github.com/nie2100/40hx-unlock-recovery/releases/latest/download/40hx-oneclick.zip)（约 6 MB）→ 解压 → 双击 **`一键解锁40HX.bat`** |
| 整个仓库（原理文档 + 实测证据 + 旧方案归档） | 在 GitHub 首页绿色 **`Code`** → **`Download ZIP`**。这是**整个仓库**，装机器时只用里面 **`oneclick/`** 那一层目录 |
| 国内下载慢 / 超时 / 打不开 | 在链接前面加镜像前缀 `https://ghfast.top/`，例：`https://ghfast.top/https://github.com/nie2100/40hx-unlock-recovery/releases/latest/download/40hx-oneclick.zip` |

> 一键包的 **sha256 写在对应 Release 的说明里**（[所有版本](https://github.com/nie2100/40hx-unlock-recovery/releases)），下载后可自行核对。

---

## 这个包做三件事

CMP 40HX 是矿卡：出厂被人为压了算力（寄存器 SS0 锁住），PCIe 链路压到 Gen1，BAR1 被压成 64 MiB。

1. **解锁算力**（SS0 = 0x88888888，FP32 从约 1.9 TFLOPs 回到约 8.3 TFLOPs）
2. **把 PCIe 拉到 Gen3 x16**（约 15.75 GB/s 理论带宽，是老 Gen2 方案的两倍；实测链路 `LnkSta speed=3 x16`）
3. **ReBAR 8 GiB**（BAR1 从 64 MiB 变 8 GiB，显存整块映射；选做，见下面专节）

三件都**每次开机自动生效**：算力与 Gen3 熔丝影子由开机 EFI 写，登录后 15 秒内
`40HX PCIe Gen3 Bring-up` 任务把链路请求到 Gen3 x16；ReBAR 由合并 EFI 在开机阶段做。

> **锁态卡（算力被固件拒签）也想只把链路拉起来**：双击 `一键解锁40HX.bat` 选 **3**
> （只修 Windows 侧 Gen3 设置，不动 ESP/固件启动项、不解算力）。

---

## 装之前：**进一次 BIOS，把这几项一次设完**

**为什么现在设**：体检是在进 Windows 之后跑的，缺项要再关机进一次 BIOS。一次设完，只进一次。

| 项（各家叫法） | 设成 | 说明 |
|---|---|---|
| **Secure Boot**（安全启动） | **Disabled**（老华硕选 `Other OS`） | 硬门槛：解锁固件未签名，开着就不会被执行 |
| **CSM**（Launch CSM / CSM Support） | **Disabled** | 关 CSM 才能走纯 UEFI，above-4GB MMIO 也才能自动打开 |
| **Above 4G memory/Crypto Currency mining**（= Above 4G Decoding） | **Enabled**（板子没这项就跳过） | 解锁固件要在 4 GB 以上放载荷；ReBAR 也要它 |
| **Re-Size BAR Support**（与上一项相邻） | **Enabled**（要 ReBAR 时必须） | **2026-12-24 实测（MSI Z370-A PRO + BIOS 2.D3）：只开 Above 4G 时 64 位 MMIO 窗口只有约 2 GiB，放不下 8 GiB BAR1；开了它才够大**。没有这项就只开 Above 4G |
| **Fast Boot**（快速启动 / Ultra Fast） | **Disabled** | 开着可能跳过启动顺序直进 Windows，开机 EFI 那次就没跑到 |
| 该 x16 槽的 **PCIe 速率** | **Auto**（别锁 Gen1；Gen3/Gen4 也行） | 锁死 Gen1 就永远上不了 Gen3 |

位置（按关键词找）：微星 `Settings → Advanced → PCI Subsystem Settings`、华硕
`Advanced → System Agent (SA) Configuration`、技嘉 `Settings → IO Ports`、华擎
`Advanced → Chipset Configuration`；CSM / Secure Boot / Fast Boot 都在 `Boot` / `Security` 页。

**Windows 里顺手确认**：BitLocker 关掉或暂停；系统盘 = UEFI + GPT（MBR 先 `mbr2gpt`）；
NVIDIA 驱动装好（完整官方驱动包）。**杀软不用加信任区**（新方案不落内核驱动，也不再调用厂商安装器之外的驱动）。

> 不想动 BIOS 也行：直接跑"三步装"第 2 步的**只读体检**（不碰硬件、不写任何东西），它会把缺的项逐条打出来并指路；
> 菜单 `x` = "我先去 BIOS 改这些，改完重跑"。

---

## 三步装（真的只有三步）

1. **把解压出来的文件夹整个拷到那台装 40HX 的电脑上**（放在哪都行，例如 `D:\40hx-oneclick`）。
2. **双击 `一键解锁40HX.bat`**（唯一入口）→ 先跑一遍**只读体检**，然后给推荐并问你要做什么：
   - `1` 解锁算力 + PCIe Gen3（v3 EFI + 登录任务，不启用 ReBAR）
   - `2` **解锁算力 + PCIe Gen3 + ReBAR 8 GiB**（自动部署合并 Gen3+ReBAR EFI，推荐）
   - `3` 只修复 Windows 侧 Gen3 设置（`RMPcieLinkSpeed=0x5` + 登录任务；要求 Gen3 EFI 已装）
   - `4` 旧 ReBAR 链接法（回退方案；已知会把最大链路压回 Gen2）
   - `5` 单 EFI 合并 Gen3 + ReBAR（手动重新部署，同选项 2 的合并 EFI）
   - `f` 强行安装 ｜ `r` 只体检 ｜ `u` 撤销 ReBAR（算力/Gen3 保留）｜ `x` 先去 BIOS 改设置
   → 直接回车 = 采纳推荐项；首次约 1 分钟，会自己弹管理员授权。
3. **完全关机再开机**（开始菜单 → 关机，**不是"重启"**，最好拔掉电源线等 10 秒）；开机会先闪一段
   40HX 解锁固件的跑码界面 → 进 Windows **等约 15 秒** → 双击 **`解锁状态检查.bat`** → 看到
   `==== 结论 ====` 下 `全绿 -- 算力满血 + PCIe 最大 Gen3 x16 + ReBAR 8 GiB` 就是成功。

---

## 怎么判断成功

| 方法 | 怎么操作 | 看到什么算成功 |
|---|---|---|
| ① 解锁状态检查（最省事） | 双击 `解锁状态检查.bat`（只读；能管理员更好） | **绿 = 解锁成功项 / 红 = 未解锁未达标项 / 黄 = 未开启未实测项**；含 算力解锁 / PCIe 最大 Gen3 且宽度 x16 / ReBAR / Gen3 任务 / RMPcieLinkSpeed / 设备状态码 + **算力实测**（FP32≥7.0、FP16≥13、Tensor≥40、显存≥330）+ **PCIe 速度实测**（H2D/D2H ≥9 GB/s = Gen3 x16）；末尾 `==== 结论 ====` 行 `全绿 -- 算力满血 + PCIe Gen3 x16 + ReBAR 8 GiB`（只选 1 没开 ReBAR 时写 `…（ReBAR 未开，属可选功能）`） |
| ② 官方 v3 状态 | 管理员：`payload\gen3\40HXInstaller.exe -status -lang zh` | `GPU 01:00.0: PCIe Gen3 x16 (max Gen3) | BAR1 8192 MiB | dp4a=… TOPS WMMA_FP16=… TFLOPS unlocked=true` |
| ③ nvidia-smi | `nvidia-smi -q -d MEMORY` | `BAR1 Memory Usage → Total = 8192 MiB`（未开 ReBAR 是 64 MiB） |
| ④ 开机 EFI 日志 | 管理员：`收集EFI日志.cmd` 或看 ESP `\EFI\40HX\LOGS\L<最新>.LOG` | `CMPUNLOCKER-GEN3: RESULT Ok(())`、`CMPUNLOCKER-REBAR: RESULT Active BAR1=… attempt=N`、`SS0=Some(88888888)` |

小提示：`nvidia-smi` 的 `pcie.link.gen.current` 空闲时可能显示 1（省电降速）——**别被它吓到**，
看 `max`、`解锁状态检查.bat` 的结论或 `40HXInstaller -status`。

---

## 实测机型（两台，均已出证据）

| 平台 | 配置 | 结果 |
|---|---|---|
| X99（2026-12-22，案例来源机） | 40HX + 合并 EFI（`payload\gen3-custom\40HXUNLK.EFI`，sha256 `e80d4e9f…bada5`，含 down-search 选址回退） | 该机日志首启在 `0xA00000000` 被仲裁拒绝（`ApertureRejected`），据此加了 down-search 回退；最终冷启动结果以该机日志为准，**本仓库可复核的实机证据是下面那台 Z370** |
| **MSI Z370-A PRO (MS-7B48)**（2026-12-24） | BIOS `2.D3 Modified by dsanke`，Xeon E-2186G，PEG x16 槽，驱动 621.72，VBIOS `90.06.67.00.04` | `EFI`: `CMPUNLOCKER-REBAR: RESULT Active BAR1=0000000400000000 … attempt=0`、`CMPUNLOCKER-GEN3: RESULT Ok(())`；`40HXInstaller -status`：`PCIe Gen3 x16 (max Gen3) | BAR1 8192 MiB | dp4a=24.7 TOPS WMMA_FP16=50.0 TFLOPS unlocked=true`；ECAM `LnkSta 0x1103`/`0xD103` |

> 合并 EFI 在 Z370 这台是**首次选址就成功**（`attempt=0`），down-search 回退路径在 X99 那台才用到。
> 详细记录：`archive/移出一键包-20261224/文档/Gen3+ReBAR-实机验证-20261224.md`（2026-12-24 精简时从包内移出）。

---

## 常见问题（按现象查）

| 现象 | 怎么办 |
|---|---|
| **ReBAR 没到 8192 MiB（BAR1 仍 64）** | ① 先查 BIOS：`Above 4G memory/Crypto Currency mining` 与 **`Re-Size BAR Support`** 都开了、CSM 关；改完**完全关机**再开（只开 Above 4G 时窗口常只有 ~2 GiB，放不下 8 GiB）；② 仍不行：`收集EFI日志.cmd` 把 ESP 日志发回，看合并 EFI 的 `CMPUNLOCKER-REBAR: RESULT <原因>`（`ApertureRejected`/`NoWindow`/`XveRejected`） |
| **Gen3 任务已注册但最大链路还是 Gen2/Gen1；BIOS 里看不到 `40HX Unlock`** | 部分微星板固件不认自定义 UEFI 启动项（`{fwbootmgr} displayorder` 每次被重写回 `{bootmgr}`）。管理员执行 `bcdedit /set {bootmgr} path \EFI\40HX\40HXUNLK.EFI`（EFI 跑完自己 chainload `\EFI\Microsoft\Boot\bootmgfw.efi` 进 Windows）；回滚 `…path \EFI\Microsoft\Boot\bootmgfw.efi`。实测板：MSI Z370-A PRO |
| **装完黑屏 1~2 分钟 / 设备管理器 40HX 代码 43** | `设备管理器 → 显示适配器 → 右键 40HX → 禁用设备 → 停 3~5 秒 → 启用设备`（43 立刻消失）→ **完全关机再开机** → 跑 `解锁状态检查.bat` 复算力 |
| **开机后算力又掉了 / ESP 没有本次开机的日志** | 这次开机解锁固件**没被执行**：确认启动顺序里 `40HX Unlock` 第一（微星板见上一行 `bcdedit` 方案）、Fast Boot 关、CSM 关、**完全关机**（不是重启） |
| **显示类键换了（换主板/换槽后 max 只有 Gen2、任务 exit 1）** | Windows 会给新实例建新的显示类键；往**当前实例键**写 `RMPcieLinkSpeed=5`（DWORD）后重启即可。`EnableGpuFirmware=0` 在本方案里也能正常解锁+Gen3+ReBAR，别反复改 |
| **ACE 提示 / 游戏要"重启修复"** | 新方案不加载第三方驱动、不碰 ACE（老 Gen2 方案残留才需要 ACE 修复，工具已移出到仓库 archive/） |
| **要远程排查/出报告** | 双击 `收集EFI日志.cmd`（只读，收 ESP 固件日志出 zip）+ 截图 `解锁状态检查.bat` 输出发回（旧 `一键诊断.cmd` 已移出本包，在仓库 archive/ 里） |
| **任何报错** | 打开 `oneclick/排查指引.md`（Gen3 专版，按现象/退出码查） |

---

## 想卸载 / 回到没解锁的样子

双击 **`一键卸载.cmd`**（弹 UAC 提权，确认后自动卸载：先回滚旧 ReBAR 链，再调用 v3 卸载器，并清旧 Gen2 残留）。
算力在下一次开机回到未解锁状态（解锁本来每次开机临时写）。

- 只想关 ReBAR、保留算力和 Gen3：`一键解锁40HX.bat` 选 `u`。
- 只想恢复合并 EFI 之前的 v3 EFI：双击 `恢复合并前EFI.cmd`。
- 走旧链（选项 4）后想回原生引导：双击 `恢复Gen3原引导.cmd`。

---

## 仓库里都是什么

```
README.md                       ← 本文
oneclick/                       ← ★ 一键包（装机器只用这里）
   一键解锁40HX.bat             ←   唯一入口：只读体检 → 推荐 → 选 1/2/3/4/5/f/r/u/x
   解锁状态检查.bat / .ps1      ←   只读状态检查：绿=解锁成功项 / 红=未解锁未达标项 / 黄=未开启未实测项；
                                   含 算力解锁 / PCIe Gen3 / ReBAR / Gen3 任务 / 算力实测（CUDA）/ PCIe 带宽实测
   一键修复Gen3.cmd             ←   只修 Windows 侧 Gen3 设置
   一键卸载.cmd                 ←   卸载（先回滚旧链/合并 EFI，再调 v3 卸载器，清 Gen2 残留）
   启用合并Gen3-ReBAR.cmd/.ps1  ←   手动重新部署合并 Gen3+ReBAR EFI（选项 5）
   启用旧ReBAR-Gen3.cmd/.ps1    ←   旧 ReBAR 链（选项 4，回退用）
   恢复合并前EFI.cmd / 恢复Gen3原引导.cmd
   收集EFI日志.cmd/.ps1         ←   收 ESP 上 v3/合并 EFI 的日志（只读）
   payload\gen3\               ←   v3.0.0 工具：40HXInstaller/40HXCheck/40HXUninstaller + EFI + SHA256SUMS
   payload\gen3-custom\        ←   ★ 合并 Gen3+ReBAR EFI（459,776 B，sha256 e80d4e9f…）+ 改后源码 + copy_efi_verified.ps1
   payload\EFI\40HXUNLK-REBAR-CHAIN.EFI ← 旧 ReBAR EFI 链式改写版（仅选项 4 回退用）
   README.md / 排查指引.md / LICENSE / THIRD_PARTY.md
archive/                        ← 归档（旧解锁方法与旧工具，仅留档，见 archive/README.md）
   oneclick-旧Gen2-20261219a/   ←   2026-12-19 的 Gen2 一键包（WinRing0/inpoutx64 + PostBind）
   onlyefi-era-2026/            ←   2026-09~10 OnlyEFI 时代的 docs/evidence/payload/scripts
   移出一键包-20261224/         ←   2026-12-24 精简时移出包的文件：旧工具-测试与修复/、文档/、归档-旧版本/、
                                   Install-40HXUnlock.ps1（旧 Gen2 引擎）、GSP体检.cmd、一键诊断.cmd、
                                   payload/{drivers,windows,旧 EFI}、旧 排查指引.md、旧 状态自检.bat
scripts/make-inventory.sh       ← 重新生成 INVENTORY.txt（md5 + 字节数 + 相对路径）
INVENTORY.txt / LICENSE / THIRD_PARTY.md
```

---

## 原理（想搞明白再看）

- **算力**：ESP 上的 `\EFI\40HX\40HXUNLK.EFI` 每次开机由固件执行（未签名、Secure Boot 必须关），
  它把 `SS0/SS1` 写回解锁值（`SS0=0x88888888 SS1=0x8`）并清理 Gen3 相关的熔丝影子 → 交棒给 Windows Boot Manager。
  因为发生在进 Windows 之前，腾讯 ACE（含 ACE-BOOT）根本参与不到。
- **Gen3 x16**：v3.0.0 Rust FULL EFI 在开机阶段清三个 Gen3 disable fuse shadow（`DEBUGCTRL_PLM` / `XVE_B_PLM` /
  `XP3G_PLM0`）并置 Gen3 XVE/XP 策略；Windows 侧写 `RMPcieLinkSpeed=0x5`，登录后 15 秒计划任务
  `40HX PCIe Gen3 Bring-up`（SYSTEM）通过 `nvlddmkm` RM 请求链路训练到 8 GT/s → `LnkSta speed=3 x16`。
- **ReBAR 8 GiB**：只能在开机 EFI 阶段做（Windows 侧热改实测是死路）。官方 v3 EFI 在 `gen3::execute` 的
  `restore_gates` 关掉 PLM gate **之后**才调 ReBAR → XVE 写入被拒（`XveRejected`）。
  本包用**合并单 EFI**（`payload\gen3-custom\40HXUNLK.EFI`，基于 v3.0.0 源码重新编译）：在 Gen3 的 XVE 策略写完、
  PLM gate 尚未关闭的窗口里调 ReBAR（`core/src/gen3.rs::run_with_hook`），把 XVE sizeField 置 13（8 GiB）、
  64 位 BAR1 与上游桥预取窗口重编，读 VRAM 校验通过才保留；首个 memory-map-top 候选失败时用 down-search
  从桥窗口往下按 8 GiB 试 16 档（X99 平台用得到）。任一步失败 EFI 会整体回滚，BAR1 仍 64 MiB，算力/Gen3 不受影响。
- **为什么老方案进归档**：Gen2 方案要靠 Windows 侧加载 `WinRing0x64.sys` / `inpoutx64.sys` 直接改 PCIe
  寄存器再重训链路，被 ACE / 杀软 / 易受攻击驱动策略围追堵截；Gen3 方案在 EFI 阶段完成，且带宽翻倍。

**出处与致谢**：Gen3/ReBAR 的 Windows 与 UEFI 实现来自 **Cyridd/cmpunlocker v3.0.0**（MIT；
https://github.com/Cyridd/cmpunlocker ，其 `FORK_CHANGES.md` 说明源自 PZH1gdmu/CMP40HX-Unlock）；
老方案（已归档）基于 **PZH1gdmu/CMP40HX-Unlock** 与 **BardKing-CN/CMP40HX-Unlock-OnlyEFI**（均 MIT）。
逐项来源、版本与许可见 `THIRD_PARTY.md` 与 `LICENSE`。

---

## 许可

本仓库的授权**分两部分**（全文见 `LICENSE`）：
**上游部分**（`Cyridd/cmpunlocker`、`PZH1gdmu/CMP40HX-Unlock`、`BardKing-CN/CMP40HX-Unlock-OnlyEFI` 以及它们的修改版）
为 **MIT**，原始版权声明与许可全文完整保留；
**本仓库自己写的脚本与文档**（`Copyright (c) 2026 nie2100`）**保留所有权利**：可自用、备份、修改；
未经作者书面许可不得再分发、二次打包或转卖。逐项边界见 `THIRD_PARTY.md`。

---

## 免责声明

- 解锁会改引导链 / ESP / 固件启动项 —— **有变砖风险**（包内做了备份与回滚，详见 `oneclick/排查指引.md`）。
- 只对 **CMP 40HX（`10DE:1F0B`）** 做过实测；其它卡请自担风险。
- 矿卡可能有暗病（PCIe 延长线场景实测出现过 `0x124` WHEA 硬件错误），与解锁无关。
- 解锁行为可能违反 NVIDIA/游戏厂商的服务条款，请自行判断用途。

## 发布 / 分发注意（重要）

分发包请**只取 `oneclick/` 里清单内的文件**（或仓库 zip）；以下目录是运行产物，不要随包分发：
`oneclick/logs/`、`oneclick/state/`、`oneclick/backup/`、`oneclick/backup-EFI/`
（内含开发机的机器名与本地路径）。`INVENTORY.txt` 是仓库完整性清单（`scripts/make-inventory.sh` 生成）。
