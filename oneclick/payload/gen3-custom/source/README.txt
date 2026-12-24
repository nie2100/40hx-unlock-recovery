CYRIDD/CMPUNLOCKER v3.0.0 — 合并版 40HXUNLK.EFI 修改说明
=========================================================

基线：Cyridd/cmpunlocker v3.0.0（tag v3.0.0，commit 00051c8d42d351955188a728adef69094799d922）
       windows/efi-rust/  （MIT，原始版权/许可见该仓库及根 LICENSE）

交付件：payload\gen3-custom\40HXUNLK.EFI
       sha256 = e80d4e9fdc3426c2bbf8ca14e3b1193f261f81a65b3b3709940d8bd2221bada5
       大小   = 459776 bytes

修改目的：
  1) v3.0.0 原版在 Gen3 结束、restore_gates 关闭 PLM gate 之后才调用 ReBAR，此时 ReBAR 的
     XVE 配置写入失败（BAR1 保持 64 MiB）。本合并版把 ReBAR 放到 Gen3 XVE 策略已经写完
     之后、restore_gates 关闭 PLM gate 之前，让 Gen3 与 ReBAR 在同一次开机中完成。
  2) v3.0.0 的 ReBAR 选址只从 EFI memory map 顶端向上找 8 GiB 窗口。在 X99 这类
     64 位 MMIO 孔径位于 56 TiB 的平台上会选到 0xA00000000（40 GiB），该地址不被路由，
     VRAM 读回全 FF，最终 ApertureRejected 并回滚。本版保留原 memory-map-top 优先，
     首次尝试失败后用 down-search 回退：
       window = align_down(当前桥窗口基址 - 4 GiB - need, 8 GiB)
     然后每次向下 8 GiB 逐块检查冲突/内存图并实际做 aperture 校验，命中即保留。

修改文件（本目录只放这五个改后的文件；其余文件使用 v3.0.0 源码原样）：
  core/src/gen3.rs   —— 新增 run_with_hook()，先 execute_body()，再调用 hook，
                        然后才 restore_gates()。
  core/src/rebar.rs  —— 新增 relocate_with_fallback()/down_search_base()；保留原
                        relocate() 行为，原 memory-map-top 失败时逐块向下重试并做
                        aperture 验证。
  app/src/gen3.rs    —— execute(..., rebar: bool)；rebar=true 时用 run_with_hook()
                        调用 crate::rebar::execute()。
  app/src/rebar.rs   —— 调用 relocate_with_fallback()。
  app/src/unlock.rs  —— Gen3 开启时把 options.rebar 交给 gen3::execute()；
                        去掉 Gen3 关门后的重复 ReBAR 调用（仅保留
                        Gen3 未启用时的独立 ReBAR 回退）。

构建（Windows，已测试的组合）：
  - Rust 1.91.0 + target x86_64-unknown-uefi（rustup）
  - 一个能链接 host build-script 的 MinGW-w64（本次用 w64devkit 2.12.1 / GCC 16.2）。
    如果 link 报找不到 -lgcc_eh，把 Rust 工具链自带的
    lib\rustlib\x86_64-pc-windows-gnu\lib\self-contained 加入 LIBRARY_PATH。
  - Python 3（build.rs 会运行 app/prepare_assets.py 校验并生成嵌入资产）
  - 在 Cargo 能访问 crates.io 的网络下，无需 --offline：
      cargo build --locked --release --target x86_64-unknown-uefi ^
        -p cmp40-efi --bin cmp40-unlock-full --features unlock
  - 输出：target/x86_64-unknown-uefi/release/cmp40-unlock-full.efi

注意：本目录只提供改动文件；完整可构建源码请取 Cyridd/cmpunlocker v3.0.0 后覆盖这五个文件。
MIT 许可与原始版权声明随源码/根 LICENSE 保留。
