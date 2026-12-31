# EFI Gen2 兼容改动（基于上游 v3.2.1）

基线：`Cyridd/cmpunlocker`，tag `v3.2.1`，commit
`7fbf61127fc109cae57a8a4301a9d9c1a782abe6`。
补丁：`gen2-compat.patch`（相对上游仓库根目录，6 个文件，400 insertions / 48 deletions）。

## 改动内容

- `core/src/fuse.rs`
  - 新增 `gen2_file_policy`，读取 `\\EFI\\40HX\\GEN2.CFG` 的 `CMP40HX_GEN2_V1=1/0`。
  - 新增 `run_gen2` 入口：Gen2 模式保留原有计算、RT/TTU、+2 SM、DEVID、显示输出处理，
    **不**清三个 Gen3 disable fuse shadow，写入旧生产 EFI 的 Gen2 预埋值
    `XVE_OVR=6`、`LINK_CONFIG_0=0x80085800`、`PRIV_MISC_1=0x20342d00`、
    `CYA_0=0x068731B3`，并给 GPU/上游根口设 `LNKCTL2 TLS=2`；不重训。
  - Gen2 的最终能力检查按 Gen2 接受；Gen3 路径与校验保持不变。
  - 上游端口播种失败时不再静默：`Report` 记录 `pcie::discover` 的严格/回退错误、
    桥 BDF、PCIe 能力偏移、`LnkCap`/`LnkCap2`/`LnkCtl2` 与 `PortSeed` 结果，
    由 FULL EFI 在 `port_tls=false` 或发现异常时输出
    `CMPUNLOCKER-FUSE: PORT_DIAG ...` 行。
- `core/src/pcie.rs`
  - 严格发现的桥总线号校验由 `subordinate == GPU bus` 放宽为
    `subordinate >= GPU bus`（固件可为同一端口预留额外 bus 号）。
  - 严格发现失败时回退到「唯一父桥」发现（仍校验 GPU 叶总线 ID 与 endpoint 能力类型）；
    桥的 class/primary/subordinate 异常不再阻止上游端口播种。
- `app/src/policy.rs`、`app/src/unlock.rs`、`app/src/fuse.rs`
  - FULL EFI 读取 `GEN2.CFG`，仅在 `full && GEN2.CFG=1` 时调用 `fuse::run_gen2`。
- `core/tests/fuse.rs`
  - 新解析测试与 Gen2 模式测试（旧策略寄存器、双端 TLS、Gen3 fuse 原值保留）；
    新增超范围 subordinate、class 异常回退、端口能力/Compliance 失败上报测试。

## 构建

在上游仓库根目录使用脚本：

```bash
PATH="$HOME/.cargo/bin:$PATH" bash windows/efi-rust/build_installer_efi.sh
```

本机产物（Rust 工具链版本可能带来 PE 头与体积差异）：

- 大小：543,232 字节
- SHA-256：`f770a9653c3b45bc15f0283724badb27177b2ba75682167c81bb8feb19732b35`
- 该二进制同时嵌入 `installer/src/inst40hx/embed/40HXUNLK.EFI` 与
  `oneclick/payload/gen3/files/40HXUNLK.EFI`。

## 验证

- `cargo test --locked -p cmp40-efi-core --target x86_64-unknown-linux-gnu`：通过
  （含新增 Gen2 解析/策略/TLS 测试与端口诊断测试）。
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
