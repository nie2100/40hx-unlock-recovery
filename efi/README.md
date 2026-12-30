# EFI Gen2 兼容改动（基于上游 v3.2.1）

基线：`Cyridd/cmpunlocker`，tag `v3.2.1`，commit
`7fbf61127fc109cae57a8a4301a9d9c1a782abe6`。
补丁：`gen2-compat.patch`（相对上游仓库根目录，5 个文件，185 insertions / 28 deletions）。

## 改动内容

- `core/src/fuse.rs`
  - 新增 `gen2_file_policy`，读取 `\\EFI\\40HX\\GEN2.CFG` 的 `CMP40HX_GEN2_V1=1/0`。
  - 新增 `run_gen2` 入口：Gen2 模式保留原有计算、RT/TTU、+2 SM、DEVID、显示输出处理，
    **不**清三个 Gen3 disable fuse shadow，写入旧生产 EFI 的 Gen2 预埋值
    `XVE_OVR=6`、`LINK_CONFIG_0=0x80085800`、`PRIV_MISC_1=0x20342d00`、
    `CYA_0=0x068731B3`，并给 GPU/上游根口设 `LNKCTL2 TLS=2`；不重训。
  - Gen2 的最终能力检查按 Gen2 接受；Gen3 路径与校验保持不变。
- `app/src/policy.rs`、`app/src/unlock.rs`、`app/src/fuse.rs`
  - FULL EFI 读取 `GEN2.CFG`，仅在 `full && GEN2.CFG=1` 时调用 `fuse::run_gen2`。
- `core/tests/fuse.rs`
  - 新解析测试与 Gen2 模式测试（旧策略寄存器、双端 TLS、Gen3 fuse 原值保留）。

## 构建

在 `windows/efi-rust` 下使用上游脚本：

```bash
PATH="$HOME/.cargo/bin:$PATH" bash windows/efi-rust/build_installer_efi.sh
```

本机产物（Rust 工具链版本可能带来 PE 头与体积差异）：

- 大小：541,696 字节
- SHA-256：`f3a88fd18346e20875b9109d456da8e202c6c7325b757c9738d2446b5f94e506`
- 该二进制同时嵌入 `installer/src/inst40hx/embed/40HXUNLK.EFI` 与
  `oneclick/payload/gen3/files/40HXUNLK.EFI`。

## 验证

- `cargo test --locked -p cmp40-efi-core --target x86_64-unknown-linux-gnu`：通过
  （含新增 Gen2 解析/策略/TLS 测试）。
- Hermes QEMU/OVMF 无显卡冒烟，EFI 分别在无 `GEN2.CFG` 和
  `CMP40HX_GEN2_V1=1` 下启动：
  - `Exception count = 0`
  - 无配置：`CMPUNLOCKER-GEN2: POLICY file=Err(NOT_FOUND) requested=false`
  - 有配置：`CMPUNLOCKER-GEN2: POLICY file=Ok(Some(true)) requested=true`
  - 无 GPU 时均走到 `GPU_NOT_FOUND`，未执行 Fuse/Gen2 写入。
- QEMU 的 root port 不接受 target-link-speed 写，且无法模拟 CMP40HX GPU；
  因此 Gen2 寄存器预埋与 Windows 重训任务仍需在 issue #18 的主板上实机确认。
  虚拟机只验证 EFI 构建、配置读取、引导失败路径和日志。

## Windows 侧配套

Gen2-only 模式由 `scripts/Gen2兼容任务.ps1` 安装 `Gen2Win Rebind` 登录任务：
`payload/gen2-legacy/` 中的旧重训工具在驱动就绪后补驱动、恢复策略并触发
Root Port retrain。Gen3 模式不安装或运行该任务。
