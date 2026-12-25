CYRIDD/CMPUNLOCKER v3.1.5 + 7-GATE 显示解锁 — 合并版 40HXUNLK.EFI 修改说明
=====================================================================

基线：Cyridd/cmpunlocker v3.0.0（tag v3.0.0，commit 00051c8d42d351955188a728adef69094799d922）
       windows/efi-rust/（MIT，原始版权/许可见该仓库及根 LICENSE）
      合并入 v3.1.5 的 +2 SM / RT core 改动
      与 cat3399/cmp40hx-display-unlock（MIT）的 7-Gate 显示解锁补丁

交付件：payload\gen3-custom\40HXUNLK.EFI
       sha256 = 2fb5a8a3f4850b55920a26856d4e384dc86aff4d90ba448927b778a6840397a1
       大小   = 510464 bytes

修改目的 / 内容：
  1) ReBAR 放到 Gen3 XVE 策略写完、PLM gate 关闭之前执行（run_with_hook），并带
     down-search 选址回退（X99 上 memory-map-top 选到 0xA00000000 不被路由时的回退）。
  2) 7-Gate 显示解锁：在 3 个 Gen3 PLM 门基础上增加 FLOORSWEEP / PMGR E5C4 / E2B0 / E2B4
     共 7 门，并执行 DISPLAY_PROBE（显示熔丝影子 + J5 GPIO 初始化）。来自
     cat3399/cmp40hx-display-unlock；J5 DVI-D→HDMI 已在 ASUS CG161P（本包实测机）验证。
     J1 原生 DP 还需要 Windows 侧 VBIOS/注册表覆盖，不在本 EFI 内完成。
  3) +2 SM：只清 GPC0..2 中非缺陷（DEFECTIVE=0）且非 CP 禁用（DISABLE_CP=0）的 TPC
     禁用位，健康芯片 34→36 SM（2304 CUDA cores）；缺陷 TPC 保持禁用（仍 34 SM）。
  4) RT core：置 OPT_SM_TTU_EN（0x21168）= 1，并清 7 个 OPT_SM_SPEED_SELECT_* 影子
     （0x217d4..0x217ec），使解锁在 TDR/FLR 后保持。
  5) 日志 GEN3_SHADOWS 行新增 ttu / ss_or / tpc_unlk / sms 字段。

修改文件（本目录只放这五个改后的文件；其余文件使用 v3.0.0 源码原样）：
  core/src/gen3.rs   —— run_with_hook() + 7-gate payload/display probe + TPC/TTU/speed-select
  core/src/rebar.rs  —— relocate_with_fallback()/down_search_base()（沿用上一版）
  app/src/gen3.rs    —— DISPLAY_PROBE 日志/J5 初始化 + ReBAR hook + GEN3_SHADOWS 新字段
  app/src/rebar.rs   —— 调用 relocate_with_fallback()
  app/src/unlock.rs  —— 7-gate payload 校验哈希/日志；Gen3 开启时 ReBAR 交给 gen3::execute，
                        去掉关门后的重复 ReBAR 调用

未并入 v3.1.5 的 DEVID swap（PCI Device ID 换 1f07/1f06）、console 改造等外围改动。

构建（WSL Linux，已验证）：
  - Rust 1.91.0 + target x86_64-unknown-uefi（rustup），Cargo 离线依赖已缓存
  - 在完整源码 windows/efi-rust/ 目录下：
      bash build_installer_efi.sh
    或
      cargo build --locked --offline --release --target x86_64-unknown-uefi \
        -p cmp40-efi --bin cmp40-unlock-full --features unlock
  - 输出：target/x86_64-unknown-uefi/release/cmp40-unlock-full.efi
  - 单测：cargo test --offline -p cmp40-efi-core（本机全部通过，含 gen3 7 项）

注意：本目录只提供改动文件；完整可构建源码请取 Cyridd/cmpunlocker v3.0.0 后覆盖这五个文件
（显示 7-Gate 补丁参考 https://github.com/cat3399/cmp40hx-display-unlock）。
MIT 许可与原始版权声明随源码/根 LICENSE 保留。
