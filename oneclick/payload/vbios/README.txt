40HX 显示 VBIOS 生成（PowerShell 移植）
=========================================
来源：cat3399/cmp40hx-display-unlock 的 poc/vbios/patch_vbios.py
原脚本版权：Copyright (c) 2026 cat3399 and contributors
移植版权：Copyright (c) 2026 nie2100
许可：MIT（全文见同目录 LICENSE）

用法：
  把用户自己的原版 40HX VBIOS 拖到 维护工具\生成显示VBIOS.cmd 上，
  或在命令行运行 scripts\生成显示VBIOS.ps1 -InputPath ... -OutputPath ...
  输入支持：
    - 327168 字节（0x4FE00）VBIOS 镜像
    - 1047040 字节（0xFFA00）整颗闪存备份（自动取 0x28600 起 327168 字节）
  默认生成 V19（上游 v3.2.0 的 -display-enable 只接受上游已知的 V19）；
  也支持 -PatchProfile v17 / v16，但 v17/v16 不被 v3.2.0 的显示启用流程接受。
  输出是 327168 字节的 Windows 显示覆盖 ROM，不是驱动，也不要刷回 SPI。
  生成 V19 后，请用 维护工具\重新启用或补做显示输出.cmd（或入口首次部署选择启用显示后再次运行自动收尾）调用上游安装器的
  -display-enable 或 -display-enable-swap（会关闭 GSP；回滚用 维护工具\关闭显示输出.cmd）。

本包不内置原版或成品 VBIOS；生成结果只在用户本机使用。
