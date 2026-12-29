# 40HX Windows 安装器本地构建源

本目录是 `oneclick/payload/gen3/40HXInstaller.exe` 的本地构建源，不是完整的
Cyridd/cmpunlocker 仓库。客户包只分发构建结果，不携带本目录。当前客户包使用
CLI-only（`-tags nogui`，控制台子系统）构建，无图形界面/对话框。

- 上游：<https://github.com/Cyridd/cmpunlocker>，tag `v3.2.1`
- 上游提交：`7fbf61127fc109cae57a8a4301a9d9c1a782abe6`
- 取用范围：`windows/tools/40hxcore` 与 `windows/tools/inst40hx`
- 上游许可：MIT，原文见 `LICENSE`
- 上游原版安装器 SHA-256：
  `ce027cf04153b1026930a8f3a6b84af4845220919a1d4210e725c2cb2904bdf9`
- 本目录当前构建结果 SHA-256：
  `5476c1c0043e078be2b5e83655d33aa1281e6dc7b4f69118d6eddc7a7ba4444d`
- 本目录当前构建结果大小：5,121,536 字节
- 构建工具链：Go 1.26.5

## 本地补丁

修改 `src/40hxcore/pcie_task_windows.go` 的 `PCITaskTarget`：

- 保留原有 UTF-16LE 路径。
- 若捕获的 `schtasks /query /xml` 输出不是合法 UTF-8，则用系统 ACP（Windows
  `MultiByteToWideChar(CP_ACP, ...)`）转成 UTF-8 后再剥离 XML 声明并解析。
- 复现问题：中文 Windows 用户名出现在计划任务 XML 的 `<Author>` 中时，
  `schtasks` 的 ANSI/GBK 输出会让安装器把 PCIe logon target 报成 0，并使
  `-y` 以 `cannot verify Gen3 logon task` 失败。
- 上游问题记录：<https://github.com/Cyridd/cmpunlocker/issues/64>
- 回归测试：`src/40hxcore/pcie_task_windows_test.go`（Windows-only）。

`src/inst40hx/embed/40HXUNLK.EFI` 与包内
`oneclick/payload/gen3/files/40HXUNLK.EFI` 仍是上游 v3.2.1 原样文件。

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
- `oneclick/payload/gen3/SHA256SUMS.txt`
- `THIRD_PARTY.md` 与 `oneclick/THIRD_PARTY.md`（两份内容保持一致）

`installer/` 不得加入客户包；它只用于本地复现和后续修复。
