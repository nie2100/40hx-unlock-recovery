# 40HX Windows 安装器本地构建源

本目录是 `oneclick/payload/gen3/40HXInstaller.exe` 的本地构建源，不是完整的
Cyridd/cmpunlocker 仓库。客户包只分发构建结果，不携带本目录。当前客户包使用
CLI-only（`-tags nogui`，控制台子系统）构建，无图形界面/对话框。

- 上游：<https://github.com/Cyridd/cmpunlocker>
- 上游 `main` 源码提交：`5318e787156b2e2404bbddfcc698de1bba5e6f4e`（2027-01-01；含 HDA 音频
  `-audio/-noaudio`、新 PCIe 模式、RTX 2070 VBIOS profile、退役 Gen3 登录任务）
- 取用范围：`windows/tools/40hxcore` 与 `windows/tools/inst40hx`
- 上游许可：MIT，原文见 `LICENSE`
- 本目录当前构建结果 SHA-256：
  `05fbad710982b0d22c809aa2b02384b1d64cc1362ec6e8bd4f96a68adeb84bdb`
- 本目录当前构建结果大小：5,260,288 字节
- 构建工具链：Go 1.26.5

## 本地差异（CLI-only 裁剪 + 一键包扩展）

- `src/inst40hx/gui.go` 首行加 `//go:build !nogui`；`gui_stub.go`（`nogui`）提供
  `runGUI`/`noArgHelpText`；`gui_help.go`（`!nogui`）提供 `noArgHelpText`。
  上游 `main.go` 把 Usage 第一行内联成 “open GUI”；本仓库恢复为 `noArgHelpText()`：
  CLI-only 构建无参数运行会打印帮助并退出 2，不会打开 GUI。
- 上游 `dpplus_test.go`、`retail_display_test.go` 测 GUI 里的 `displayChoice`，加
  `//go:build !nogui`，避免 `-tags nogui` 编译测试时找不到符号。
- **保留本地 Gen2 兼容特殊模式**（上游最新已删除旧 Gen2/Gen3 登录任务与
  `-gen3-enable/-gen2-enable`）：
  - `gen2_boot.go`/`gen2_boot_test.go`：`GEN2.CFG` 读写与 EFI 支持检测；
  - `gen2_special.go`：`-gen2-enable`（`GEN2.CFG=1` + `-gen2-only` 登录任务，先清旧
    Gen3 任务/0x5，失败回滚 `GEN2.CFG`）与 `-gen2-disable`（移除 `GEN2.CFG` 与任务）；
  - `uninstall_ops.go`/`gen3_boot.go`/`main.go`：卸载与安装前清理 `Gen2Win Rebind`、
    `GEN2.CFG`、专用服务与项目自有驱动副本（共享 `System32` 文件保留）。
  - Gen2 重训任务本体由 `scripts/Gen2兼容任务.ps1` 安装，不由安装器安装。
- 上游最新已删除 `-gen3-enable/-gen2-enable` 与 `RMPcieLinkSpeed=0x5`/Gen3 登录任务；
  本地不再保留这些旧 Gen3 持久模式，`-gen3/-gen2-only/-gen3-status/-gen3-disable`
  维持上游语义（一次性请求/只读/清理旧策略）。安装动作不再写 PCIe 策略，因此本地
  `-defer-pcie` 已删除。
- 显示输出沿用上游最新 CLI（`-display-enable`/`-display-enable-swap`/`-display-enable-dpplus` 等），并新增本地旧版 V20 J1 DP++ 动作：`-display-enable-v20`/`-display-enable-v20-gsp`（V20 = V19 + DCB[4] TMDS 双模 + Conn[0].dp=2；镜像按结构还原为已知 V19 哈希校验，旧基 V20 自动补 LPWR_PCIE 0xF8）；
  本地 V19/DP++ 哈希更新为带 `LPWR_PCIE` 表 `byte8` `0xFB→0xF8` 的构建
  （V19 `81b9af9d…`/`50e310d5…`，DP++ `aee65592…`/`17c460a8…`；旧版 V19 仅作回退）。
  Windows 621.47 实测该 0xF8 不足以让旧版 V19/V20 自动升速；自动 Gen3 仅随包零售 222744 profile 实测成立。
- **新增默认零售显示模式**：`src/40hxcore/display/profile.go` 增加
  `RTX2070DisplayKeys = RTX2070Minimal | 16`，`registrySettings()` 返回 V19 同款 16 个
  显示 RM 键 + `DevicesConnected=nil`（`profile`），备份 `$profile=rtx2070-display-keys`，
  恢复/读取备份按该标记映射回模式；旧 `RTX2070VBIOSOnly`（只写 `$vbios`、不写 RM 键）
  与 `rtx2070-vbios-only` 备份解析保持兼容。`retailMode` 对零售 Option ROM 的
  `displayAuto`/`displayStock`/`displaySwap` 返回 `RTX2070DisplayKeys`，GSP/noGSP 旧分支不变。
  零售 Option ROM（328,192 B，SHA256 `a8285770…`）随包放在
  `oneclick/payload/gen3/files/RTX2070-222744.optrom`，不是上游原样文件。
- 测试：`src/40hxcore/display/display_keys_test.go` 覆盖新模式的 16 键写入、删除
  `DevicesConnected`、备份标记、冲突拒绝与还原；`src/inst40hx/retail_display_test.go`
  覆盖 `-display-enable`/`-display-enable-swap` 对零售 ROM 返回新默认模式。测试从包内
  Option ROM 读取夹具（`CMP40HX_TEST_RTX2070_ROM` 可覆盖）；无夹具时跳过。

`src/inst40hx/embed/40HXUNLK.EFI` 与包内
`oneclick/payload/gen3/files/40HXUNLK.EFI` 是基于上游 main EFI 源码、增加了 Gen2
兼容预埋、`GEN2.CFG` 读取、上游端口父桥发现回退与 `PORT_DIAG` 诊断的本仓库构建件
（含上游 HDA 音频 `AUDIO.CFG`），不是上游原样文件。

EFI 的本地补丁与构建说明见 `efi/README.md`。

## 构建

需要 Go 1.26.5。当前已验证：Go 1.26.5、`CGO_ENABLED=0`、`GOOS=windows`、
`GOARCH=amd64`、`-tags nogui`、`-a -trimpath -buildvcs=false -ldflags="-s -w"`（不设置 `-H=windowsgui`）。

在仓库根目录执行：

```bash
./installer/build.sh
```

脚本会覆盖 `oneclick/payload/gen3/40HXInstaller.exe` 并打印 SHA-256。若新哈希与
包内预期不一致，脚本会给出警告。重新构建后必须同步以下位置的安装器哈希：

- `oneclick/scripts/一键解锁40HX.ps1`（`$script:Expected.Installer`）
- `oneclick/scripts/显示补丁迁移.ps1`
- `oneclick/scripts/降级到GEN2.ps1`
- `oneclick/scripts/切换到GEN3.ps1`
- `oneclick/payload/gen3/SHA256SUMS.txt`
- `THIRD_PARTY.md` 与 `oneclick/THIRD_PARTY.md`（两份内容保持一致）
- `LICENSE` 与 `oneclick/LICENSE`
- `oneclick/payload/gen3/README.md`

`installer/` 不得加入客户包；它只用于本地复现和后续修复。
