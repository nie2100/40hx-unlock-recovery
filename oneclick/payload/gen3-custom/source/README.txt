CMP 40HX 7-Gate / DEVID EFI —— 改动源文件（参考）
=================================================

本目录只收录与本包自定义 EFI (payload\gen3-custom\40HXUNLK.EFI) 相关的改后源文件，
不是完整可构建工程。完整工作树需要从本仓库的开发源目录取得 Cargo 工程与其余模块。

产物
----
  payload\gen3-custom\40HXUNLK.EFI
  SHA-256: eb73d5ddcbb48e4f0b9f9e72e8f1f4269864340378491848dea2d16bc6b2652b
  大小:    513024 字节

基线
----
  * Cyridd/cmpunlocker v3.0.0 Rust FULL EFI（MIT）的 Gen3 + ReBAR + 算力框架；
  * 合入 v3.1.5（及此前分支）的：
      - OPT_SM_TTU_EN = 1（RT core / DirectX 12_2）；
      - 清 7 个 OPT_SM_SPEED_SELECT_* 熔丝影子；
      - 仅清非缺陷、非 CP 禁用 TPC 的 disable 影子（健康芯片 34 -> 36 SM）；
      - DEVID swap（FUSE_OPT_PCIE_DEVIDA/B，按有效 SM 切 1F07 / 1F06）；
      - v3.1.5 的 Gen3 XVE/TLS/策略代码；
  * cat3399/cmp40hx-display-unlock（MIT）的 7-Gate 显示解锁补丁：
      - GATES 扩为 7，清显示熔丝影子、执行 DISPLAY_PROBE、J5 GPIO/UPHY/PDISP 初始化；
  * 本仓库之前合并的 ReBAR hook：在 Gen3 XVE 策略写完、PLM gate 关闭前执行
    ReBAR relocation，带 down-search 选址回退。

v317 新增修改（port_tls 修复）
------------------------------
  * core/src/pci.rs：
      - 定义 CMP40_ID (0x1f0b10de) 与 CMP40_SWAPPED_IDS (0x1f0710de, 0x1f0610de)；
      - is_cmp40_id() 同时接受原 1F0B 与 DEVID 换 ID 后的 1F07/1F06。
  * core/src/gen2.rs：
      - leaf_bus / validate 的 CMP40 身份判断改用 is_cmp40_id()，不再只认 1F0B。
      - 这样 DEVID swap 后 Gen3 的 port TLS 仍会被正确播种（port_tls=true），
        修复了 1F0B 换 ID 后端口 TLS 被跳过的问题。
  * core/tests/gen3.rs：
      - Fake I/O 在写 DEVIDA 时同步 config[0] 中的设备 ID；
      - 断言 DEVID 换 ID 后 port_tls_set == true（覆盖 1F07 与 1F06 路径）。

源码文件
--------
  core/src/gen3.rs      7-Gate、TTU/RT、speed-select、TPC 解锁、DEVID swap、port TLS
  core/src/gen2.rs      CMP40 身份校验（换 ID 后仍识别）
  core/src/pci.rs       CMP40_ID / CMP40_SWAPPED_IDS / is_cmp40_id()
  core/src/rebar.rs     ReBAR BAR1 选址与校验（down-search）
  app/src/gen3.rs       Gen3 入口、ReBAR hook、DEVID/显示/日志报告
  app/src/policy.rs     Gen3 策略解析
  app/src/rebar.rs      ReBAR 策略/入口
  app/src/unlock.rs     FULL EFI 主流程（算力 / Gen3 / ReBAR / 显示）
  core/tests/gen3.rs    单元测试

构建与验证（在完整工作树中）
----------------------------
  1) 单测：cargo test --manifest-path core/Cargo.toml
     本轮验证 8/8 通过（含 1F07/1F06 port_tls、DEVID 选择、TPC/RT 判断）。
  2) 生成 EFI：
       bash build_installer_efi.sh
     该脚本调用 cargo build --locked --offline --release
       --target x86_64-unknown-uefi -p cmp40-efi --bin cmp40-unlock-full --features unlock；
     产物再按本包流程复制为 payload\gen3-custom\40HXUNLK.EFI。
  3) 部署后取证（本机 ASUS CMP 40HX，官方 621.14，V19 显示覆盖）：
       GEN3_SHADOWS ... ttu=1 ss_or=0 tpc_unlk=1 sms=36 devid_swap=true devid=1f07
       CMPUNLOCKER-GEN3: RESULT Ok(()) LCAP=... gpu_tls=true port_tls=true
       DISPLAY_PROBE ran=true
       PCIe Gen3 x16；BAR1 8192 MiB；CUDA SM=36；dp4a/WMMA 基准通过。

注意
----
  * 本目录不含完整 Cargo 工程；不要只拿这 9 个文件尝试单独构建。
  * 上游许可为 MIT；本包自写脚本/文档的许可见仓库 LICENSE 与 THIRD_PARTY.md。
  * V17/V19 VBIOS 与 16 个 RM 注册表键来自 cat3399/cmp40hx-display-unlock（MIT），
    不包含在本 EFI 中；Windows 侧用 显示补丁迁移.cmd 按用户提供的 VBIOS 迁移。
