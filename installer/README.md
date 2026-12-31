# 40HX Windows 安装器本地构建源

本目录是 `oneclick/payload/gen3/40HXInstaller.exe` 的本地构建源，不是完整的
Cyridd/cmpunlocker 仓库。客户包只分发构建结果，不携带本目录。当前客户包使用
CLI-only（`-tags nogui`，控制台子系统）构建，无图形界面/对话框。

- 上游：<https://github.com/Cyridd/cmpunlocker>；最新发布 tag `v3.2.1`，其原版安装器
  SHA-256 为 `ce027cf04153b1026930a8f3a6b84af4845220919a1d4210e725c2cb2904bdf9`
- 上游 `main` 源码提交：`39810652cc7bb1649be3d9a7db71ad6152051089`（v3.2.1 之后有
  `7d56b3361` J1 DP++/可选 GSP、`0c58050db` ACP=936 任务解析、`2fef6507a` comment
  filter、`39810652c` README 说明）
- 取用范围：`windows/tools/40hxcore` 与 `windows/tools/inst40hx`
- 上游许可：MIT，原文见 `LICENSE`
- 本目录当前构建结果 SHA-256：
  `3355df099154ed33f2ba0a684b09c0edeca1b4bc20cff13b14503e7e4339cfbb`
- 本目录当前构建结果大小：5,179,392 字节
- 构建工具链：Go 1.26.5

## 本地差异（CLI-only 裁剪 + 一键包扩展）

- `src/inst40hx/gui.go` 首行加 `//go:build !nogui`；`gui_stub.go` 在 `nogui` 下提供
  `runGUI`/`noArgHelpText`，`pcie_target.go` 在 `nogui` 下提供 `pcieTarget`（上游
  `gui.go` 也定义了同名函数，二者互斥）。
- 上游 `dpplus_test.go` 测的是 `gui.go` 里的 `displayChoice`（GUI 显示选择），加
  `//go:build !nogui`，避免 `-tags nogui` 编译测试时找不到符号。
- 上游 `main.go` 把 Usage 第一行内联成 “open GUI”；本仓库恢复为 `noArgHelpText()`：
  `gui.go`（`!nogui`）返回 “open GUI”，`gui_stub.go`（`nogui`）返回 “print this help
  (CLI-only build)”。客户包是 CLI-only，无参数运行会打印帮助并退出 2，不会打开 GUI。
- 原本地“中文用户名任务 XML 的 ANSI/GBK 解析修复”已被上游 `0c58050db` 的
  `ACP=936` 支持吸收：`pcie_task_windows.go` 按系统代码页解码，测试覆盖
  GBK/Windows-1251/UTF-8/UTF-16，本地不再保留独立补丁。上游问题记录：
  <https://github.com/Cyridd/cmpunlocker/issues/64>。
- 上游新增的 J1 DP++（`-display-enable-dpplus` / `-display-enable-dpplus-gsp`）与
  可选 GSP 组合已在安装器里编译，但本包一键流程仍只走
  `-display-enable`/`-display-enable-swap`（V19、GSP 关闭），未暴露新选项。
- 本地新增 `-defer-pcie`（仅安装动作有效）：`-y -defer-pcie` 只部署 EFI/REBAR，
  不写 PCIe 注册表策略、不注册登录任务；本包首次部署用它，因此 40HX 未装 NVIDIA
  驱动也能完成基础部署，收尾阶段再由 `-gen3-enable`/`-gen2-enable` 写策略和任务。

`src/inst40hx/embed/40HXUNLK.EFI` 与包内
`oneclick/payload/gen3/files/40HXUNLK.EFI` 是基于上游 v3.2.1 EFI 源码、增加了 Gen2 兼容预埋、`GEN2.CFG` 读取、上游端口父桥发现回退与 `PORT_DIAG` 诊断的本仓库构建件，不是上游原样文件。

EFI 的 Gen2 兼容源码补丁与构建说明见 `efi/README.md`。

本地另加 Gen2 兼容逻辑：`-gen2-enable` 校验所选 EFI 支持 `GEN2.CFG` 后写入 `CMP40HX_GEN2_V1=1`；若创建登录任务失败会回滚删除 `GEN2.CFG`；`-gen3-enable` 移除该文件；`-uninstall` 与安装前清理会移除 `Gen2Win Rebind` 任务、专用驱动服务和 Gen2 helper 文件；共享的 System32 `WinRing0x64.sys` / `inpoutx64.sys` 文件保留。EFI 的 Gen2 分支只保留原有的计算/RT/SM/显示处理，保持 Gen3 disable fuse 原值，写旧生产序列的 Gen2 策略和双端 TLS=2；Windows 侧由 `scripts/Gen2兼容任务.ps1` 安装的旧重训任务完成 root retrain。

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
