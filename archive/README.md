# 归档（旧解锁方法，仅留档参考）

这里放的是**已经被替代**的旧方案与它们的资料。新装机器**不要用这里的任何东西**。

| 目录 | 是什么 | 替代它的 |
|---|---|---|
| `oneclick-旧Gen2-20261219a/` | 2026-12-19 的一键包（**PCIe Gen2 方案**：OnlyEFI 解锁固件 + 自写 ReBAR r11 EFI + WinRing0x64 / inpoutx64 在 Windows 侧重训链路 + 开机任务 `CMP40HX Gen2 PostBind`） | 现在 `oneclick/` 是 **Gen3 方案**（v3.0.0 Rust EFI + 登录任务 `40HX PCIe Gen3 Bring-up`） |
| `移出一键包-20261224/` | 2026-12-24 给一键包瘦身时移出的文件：`工具-测试与修复/`（老修复工具）、`文档/`（旧版详细说明与验证记录）、`归档-旧版本/`、`Install-40HXUnlock.ps1`（旧 Gen2 引擎）、`GSP体检.cmd`、`一键诊断.cmd`、`payload/{drivers,windows,旧 EFI}`、旧 `排查指引.md`、旧 `状态自检.bat` | 新包里只留 Gen3 方案真正用到的脚本与 `payload/gen3` + `payload/gen3-custom`；新状态检查是 `oneclick/解锁状态检查.bat` |
| `移出一键包-20261225/` | 被替换的旧合并 EFI（`gen3-custom-20261224b/`：`40HXUNLK.EFI` sha256 `e80d4e9f…bada5`，459,776 B，v3.0.0 + ReBAR hook + 3-gate Gen3，不含 +2 SM / RT / 7-Gate 显示）及其源码 | 现在 `oneclick/payload/gen3-custom/` 是 `2fb5a8a3…`（510,464 B，7-Gate 显示 + v3.1.5 +2 SM / RT core） |
| `onlyefi-era-2026/` | 2026-09 ~ 10 的早期资料：`docs/`（OnlyEFI 原理 / ACE-BOOT / 恢复手册 / 踩坑记录）、`evidence/`（当时开机日志与取证）、`payload/`（OnlyEFI 固件 / NVRAM 备份 / 驱动）、`scripts/`（NVRAM 读写、ESP 快照等工具） | 新增说明都并入现在的 `oneclick/文档/` 与 `oneclick/排查指引.md` |

## 为什么归档

- 新方案把链路从 **Gen2** 升到 **Gen3 x16**（带宽翻倍，~15.75 GB/s 理论），
  并且 **不再加载任何第三方内核驱动**（老的 `WinRing0x64` / `inpoutx64` / `ThrottleStop` 全部退役），
  也就不再有"停 ACE-BOOT / 杀 ACE-Tray / 杀软隔离驱动"这些麻烦。
- ReBAR 8 GiB 的实现也换了：从"自写 OnlyEFI 系 ReBAR 固件（r11）"换成
  **合并 Gen3+ReBAR 单 EFI**（在 Gen3 策略后、PLM gate 关闭前执行 ReBAR）。
- 旧包只保留作**历史 / 回滚参考**；升级/回滚命令仍写在新包 `oneclick/排查指引.md` 里。

> 归档目录里的文件按原样保存（包括 GBK 编码的 `.bat` / `.cmd`、二进制 EFI 等），
> 想复现当时环境再看；不要把它们和现在的 `oneclick/` 混用。
