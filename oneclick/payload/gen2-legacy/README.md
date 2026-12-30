# Gen2 兼容模式（旧 Windows 重训）

仅 `GEN2.CFG=1` 的 Gen2-only 模式使用。Gen3 模式不会安装或运行这里的文件。

- `windows/40hx-retrain-inpout.ps1`：旧版 Windows 侧重训工具（TOOL_VER 20261015a）；在驱动就绪后恢复 `LINK_CONFIG_0` / `PRIV_MISC_1`，并由 Root Port 重新训练。带 `-AllowPrime` 时可在 EFI 预埋不完整时补写旧生产序列目标值。
- `windows/Unpack-Drivers.ps1`：把 base64 驱动解码到系统加载位置（含 SHA-256 校验）。
- `windows/RunRebind.cmd`：登录任务包装；设置 `HX_NO_STAGE2=1` 后依次执行补驱动和重训。
- `drivers/*.b64`：旧方案的 `WinRing0x64.sys`、`inpoutx64.sys`、`inpoutx64.dll`（各自作者作品，按原样 base64 分发）。

这些是 BYOVD 类内核工具，可能被 ACE、杀软或“易受攻击驱动”策略拦截。
Gen2 兼容模式需要它们；Gen3 模式不加载。ECL 等第三方安全软件的信任区由用户自行配置。
