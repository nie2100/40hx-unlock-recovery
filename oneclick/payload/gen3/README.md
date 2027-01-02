> **本一键包裁剪/集成说明**：本包只带 `40HXInstaller.exe`（上游 main（`5318e787`，2027-01-01，含 HDA 音频、新 PCIe 模式、RTX 2070 VBIOS profile）+ CLI-only 精简重建；sha256 `05fbad71…`；上游 v3.2.1 原版 sha256 `ce027cf0…`）。上游的 `40HXCheck.exe` 与 `40HXUninstaller.exe` 已移除（自检请用一键包的 `解锁状态检查.bat`，卸载请用 `维护工具\一键卸载.cmd`，内部调用 `40HXInstaller.exe -uninstall`）。安装器内置英文成功总结仍可能提到 `40HXCheck.exe`；本包已移除该程序，请以 `解锁状态检查.bat` 为准。本包 EFI 加入父桥发现回退与 `CMPUNLOCKER-FUSE: PORT_DIAG` 诊断（`port_tls=false` 或严格父桥发现报错时输出，见 `排查指引.md` §3）；
> **零驱动首次部署（本包）**：首次部署调用 `40HXInstaller.exe -y ...`（上游新安装器不再写 PCIe 策略/登录任务）；只写 EFI/DEVID/REBAR/音频开关；装好驱动后再次运行入口完成收尾。Gen2 兼容特殊模式在收尾时调用 `-gen2-enable`；Gen3 默认新机制不需要 `-gen3-enable`。
> **PCIe Gen3 新机制 / Gen2 兼容特殊模式（v20270101）**：首次部署选单先选路线，再勾选 PCIe Gen3（新机制）、ReBAR、显示输出与 J1 无源项。Gen3 由 EFI 每次启动解锁，Windows 侧无 `RMPcieLinkSpeed=0x5`/登录任务；自动升速依赖随包零售 RTX 2070 显示 profile（零售 222744 Option ROM，`LPWR_PCIE` `byte8=0xF8`）；旧版 V19/V20 的 `0xFB→0xF8` 补丁在 Windows 621.47 下实测不足以触发自动升速（P8 空闲仍 Gen1、max Gen2），仅作回退。Gen2 兼容特殊模式保留 `GEN2.CFG` + Gen2 登录任务 + `Gen2Win Rebind` 重训；切换到 Gen2 用 `维护工具\切换PCIe模式为GEN2.cmd`。音频默认开启（`AUDIO.CFG=1`）。
> **显示输出（v3.2.0 起 opt-in）**：默认使用随包零售 ASUS RTX 2070 EVO V2 Option ROM（`files\RTX2070-222744.optrom`，328,192 字节，SHA256 `a8285770…`）+ 16 个显示 RM 键；`显示补丁迁移.ps1 -Profile rtx2070` 不再读取当前 VBIOS 生成 V19。安装器新增 `RTX2070DisplayKeys` 模式（`EnableGpuFirmware=0`、`RmDisableGspLoad=1`、删除 `DevicesConnected`）；旧 `RTX2070VBIOSOnly` 仅用于兼容旧备份。需要 DP/DVI 输出时，用本包 `一键解锁40HX.bat` 首次部署时的显示选择 + 再次运行自动收尾，或运行 `维护工具\重新启用或补做显示输出.cmd`（会关闭 GSP；`-Profile standard`/`dpplus`/`v20` 仍保留旧版 V19/V20 回退；回滚用 `维护工具\关闭显示输出.cmd` / `-display-disable`）。`display\*.py` 是上游参考脚本，可选，需要 Python。
> **J1 被动式 DP→HDMI 转接头**：随包零售 profile 原生含 J1 DP++ TMDS（DCB[1]）；运行 `维护工具\切换DP接口有源或无源模式.cmd` 选 1 使用零售 profile（推荐，原生支持 J1 DP++ / J5 / 自动 Gen3），选 2 旧版 V19 J1 DP++（回退），选 3 切回旧版 V19（回退），选 4 旧版 V20 J1 DP++（回退）；只改显示 profile，不改 EFI/DEVID/ReBAR，会关闭 GSP。
> 下文源自上游说明；指向已移除工具的步骤已替换为本包入口；历史变更见 `FORK_CHANGES.md`。

# CMP 40HX Windows Unlock - Release Package

This package is for NVIDIA CMP 40HX (TU106, PCI ID `10de:1f0b`). It restores
compute, Tensor and RT cores. The FULL EFI enables PCIe Gen3 support.
This one-click package offers Gen3 and Gen2-only modes. Gen2-only writes
`GEN2.CFG` for the EFI Gen2 pre-burial and installs the legacy Windows retrain
task (WinRing0x64/inpoutx64); Gen3 mode does not install or load those drivers.

## Quick Start

1. In BIOS, enable **Above 4G Decoding** and disable **Secure Boot**, **CSM**,
   and **Fast Boot** while testing. Use UEFI/GPT.
2. Extract the ZIP to a permanent folder writable only by administrators.
   This one-click package drives the CLI installer through the
   `一键解锁40HX.bat` entry; the terminal menu chooses the route and display
   choice. Direct CLI: `40HXInstaller.exe -y -lang zh -efi
   files\40HXUNLK.EFI`; add `-rebar`/`-norebar`, `-gen2-enable` for
   Gen2-only, `-devid-swap`/`-nodevid-swap`, and `-display-enable ...` as
   required. The installer is CLI-only and has no GUI. In this one-click
   package, options 1/2 use Gen3 and options 3/4 use Gen2-only.
3. Shut down fully, power on and choose **40HX Unlock**.
4. After login, give the PCIe task about 15 seconds to run, then run
   `解锁状态检查.bat` as Administrator (in this one-click package).

The installer CLI and logs support `-lang en`, `-lang ru`, and `-lang zh`.
English is the default. The same choice can be made with
`CMP40HX_LANG=en|ru|zh`.

The package includes the Rust FULL EFI with a 960 KiB Booter heap.
The default Gen3 mode creates no logon task: the EFI unlocks the capability at
each boot and automatic Gen3 scaling comes from the retail RTX 2070 Option ROM
(222744) bundled as `files/RTX2070-222744.optrom`; the legacy V19 LPWR_PCIE
profile is kept only for rollback.
Only the Gen2 compatibility mode creates a SYSTEM task running
`40HXInstaller.exe -gen2-only -silent`. After moving the installer, rerun a
full install (`-y`) or `-gen2-enable` for Gen2 compatibility from the new folder
as Administrator; the CLI detects outdated task paths.
Upgrades remove old Gen2 tasks and project-specific drivers. Shared WinRing0
and ThrottleStop services and files stay in place.

## Files

- `40HXInstaller.exe` - install and configure the components.
- `维护工具\一键卸载.cmd` - not included as a separate exe; calls `40HXInstaller.exe -uninstall` to remove the components and restore the boot entry.
- `解锁状态检查.bat` - verify compute throughput, GSP, ReBAR, and PCIe status (provided by this one-click package).
- `维护工具\切换PCIe模式为GEN2.cmd` - switch an installed Gen3 policy to Gen2-only from a normal Windows boot (clears `0x5`, task action `-gen2-only`; does not change the EFI, DEVID, ReBAR or display settings).
- `维护工具\恢复GEN2或GEN3.cmd` - restore the current Gen3 or Gen2-only Windows policy without switching modes.
- `files/40HXUNLK.EFI` - UEFI unlock application.
- `files/RTX2070-222744.optrom` - bundled retail ASUS RTX 2070 EVO V2 Option ROM (328,192 bytes, SHA256 `a8285770…`), used as a software VBIOS override only; never flash it.
- `display/` - software VBIOS generator, Windows diagnostics and MIT license.
- `make_usb_efi.bat` and `copy_efi_verified.ps1` - prepare a FAT32 unlock USB.
- [EFI_RECOVERY.md](EFI_RECOVERY.md) - restore Windows boot after an EFI failure.

No benchmark is bundled. For an independent compute check, use a third-party
tool such as [clpeak](https://github.com/krrishnarraj/clpeak) (CUDA backend) or
[OpenCL-Benchmark](https://github.com/ProjectPhysX/OpenCL-Benchmark).

The unlock is volatile. POST, a driver reset, FLR, or a power cycle can clear
it. No VBIOS flash is required or recommended.

## Experimental ASUS display output

Display output is off by default. This fork defaults to the bundled retail
ASUS RTX 2070 EVO V2 Option ROM (222744, `files/RTX2070-222744.optrom`) with
the 16 display RM keys (`RTX2070DisplayKeys`); it natively supports J1 DP++,
J5 and automatic Gen3. The legacy V19 profile is retained for rollback
(`显示补丁迁移.ps1 -Profile standard`/`dpplus`/`v20`). The display profile requires
one ASUS CG161P REV. 2.00 (original `10de:1f0b`, `SUBSYS_88041043`) with J5
or J1 populated and the current FULL EFI. Keep a backup GPU and a working
recovery boot entry. Both profiles change HDCP settings and can cause a black
screen. The default retail profile needs no downloaded ROM or V19 generation;
the original-dump steps below apply to the legacy V19 rollback profile.

1. Install the current FULL EFI, disable Fast Startup and boot through
   **40HX Unlock**. Confirm the NVIDIA driver starts. If using DEVID swap,
   [finish the swap](#after-enabling-devid-swap) first.
2. In GPU-Z, select the ASUS card and save its original BIOS outside the
   package folder. **Never flash the generated image.**
3. Run `维护工具\重新启用或补做显示输出.cmd` as Administrator, or
   `40HXInstaller.exe -display-enable <original.rom>`; the installer checks
   the ROM hash and builds V19 in memory. No Python installation is needed.
   An existing supported V19 also works.
4. Wait for **Status rescan complete** and check the log for errors.
   Shut down fully. Connect one monitor to J1 (DisplayPort) or J5 (passive
   DVI-D to HDMI adapter), select that input and boot through **40HX Unlock**.
   Start at 1080p60. The V19 generator log names the profile
   `V19 (J5 HDMI 2.0b + J1 Native DP 1.4a)`. **J5 is physically a DVI
   connector but carries HDMI 2.0b signaling in V19**; a DVI monitor
   connected directly to J5 normally shows no picture, which is expected.
   For a DVI monitor use J1 (native DisplayPort) with an active DP-to-DVI
   adapter, or DP-to-VGA (verified working); if J1 DP-to-VGA shows a picture,
   the display unlock is working even when a DVI monitor connected directly
   to J5 shows nothing. J5 is intended for HDMI displays/TVs through a
   passive DVI-to-HDMI adapter. J5 is a single-link HDMI output; do not assume
   every adapter supports high resolution or high refresh rates. Do not flash
   V19 to the GPU SPI.
5. Run `.\40HXInstaller.exe -display-status` to check EFI, the NVIDIA driver
   and the V19 settings. Confirm the picture on the monitor separately.

V19 switches GSP off by default. For an active `1F06` or `1F07`, **V19 with
GSP on** is optional. A [community report](https://github.com/Cyridd/cmpunlocker/issues/55)
describes output on `1F07` with GSP enabled. The monitor connection sequence
also changed. Physical output on `1F06` remains unverified.

For command-line setup, pass the original dump to `-display-enable` on
`1F0B`. Use `-display-enable-swap` or `-display-enable-swap-gsp` on an
already swapped card. To change profiles, IDs or drivers, run `维护工具\关闭显示输出.cmd` or
`.\40HXInstaller.exe -display-disable` as Administrator and cold-boot. For an
EFI-only update, do not pass `-devid-swap`/`-display-enable`; keep `-rebar` if
already in use.

If the screen stays black, use the backup GPU and original Windows entry
to restore the profile. The [setup and recovery guide](https://github.com/Cyridd/cmpunlocker/blob/main/windows/README.md#experimental-asus-display-output)
covers EFI logs and optional Python diagnostics.

The display tools and EFI sequence adapt [cat3399's work](https://github.com/cat3399/cmp40hx-display-unlock/tree/4312b98896bf1a982a5256d29884c97b0601764b)
under the MIT license included in `display/LICENSE`.

## After enabling DEVID swap

The optional swap changes the PCI Device ID (36 SM: `1f07`, RTX 2070; 34 SM: `1f06`, RTX 2060 SUPER). The driver installed for CMP 40HX (`1f0b`) does not attach to the new ID, and the card shows up as "3D Video Controller".

1. Enable the swap with `.\40HXInstaller.exe -devid-swap` (or the one-click official-driver entry). Shut down completely, then power on and select **40HX Unlock**.
2. Remove the NVIDIA driver with DDU.
3. Install the official, unmodified NVIDIA driver. With the DEVID swap enabled, the card identifies itself as an RTX 2070 (`1f07`) or RTX 2060 SUPER (`1f06`), so the standard NVIDIA driver can recognize it. RainCandy/dartraiden-modified drivers, previously used for CMP 40HX (`1f0b`), are no longer required.
4. Gen3 needs no extra command: the EFI unlocks it at each boot and the bundled
   retail RTX 2070 display profile provides automatic Gen3 scaling (legacy V19
   is rollback only). For Gen2 compatibility run
   `40HXInstaller.exe -gen2-enable` and `scripts\Gen2兼容任务.ps1 -Action Install`
   as Administrator (removes `RMPcieLinkSpeed=0x5`). If Gen3 causes a blue
   screen or the GPU disappears, boot the original Windows entry and run
   `维护工具\切换PCIe模式为GEN2.cmd`.
5. Shut down completely. Power on, choose **40HX Unlock**, and run
   `解锁状态检查.bat` about 15 seconds after signing in.

If the task adds a missing registry value at logon, the driver picks it up
on the next boot. Reapply the display option with GSP off after installing the driver if needed.

## ReBAR

ReBAR relocation is **experimental and disabled by default**. Compute unlock
keeps working with the firmware-assigned BARs. Boots without an
explicit command-line or ESP-policy opt-in retain stock BARs.

Deploy the current FULL EFI together with `40HXInstaller.exe -rebar` (or the
one-click ReBAR option). Later, `40HXInstaller.exe -rebar` can enable it as
Administrator. The installer verifies BCD loadoptions and writes
`\EFI\40HX\REBAR.CFG` on the ESP; the EFI reads and caches this policy before
GPU mutation. This also covers fallback launches on the same ESP, where BCD
loadoptions may not reach the image. Both deployed EFI images must match the
selected policy-aware build before enabling.

`40HXInstaller.exe -norebar` clears the file opt-in and saves the BCD opt-out.
Another boot manager can still pass `--experimental-rebar` explicitly;
literal `norebar` overrides both opt-in sources. Installer success confirms
saved configuration. Confirm activation through the EFI resize result and
actual Windows BAR1 size after a cold boot.

For AMD systems affected by [issue #25](https://github.com/Cyridd/cmpunlocker/issues/25),
install the new FULL EFI before enabling ReBAR. On supported AMD bridges,
the EFI asks the firmware to reserve MMIO space. `RESULT Configured` with
`VRAM_PROBE=skipped` confirms register readback only. Check that the driver
starts and that `解锁状态检查.bat` or GPU-Z shows an 8 GiB BAR1 after a cold boot.
If the firmware refuses the reservation, compute can still work with stock BARs.
Memory map and VRAM checks on other platforms cannot guarantee that the
root complex routes the chosen address or that ACPI grants the range. Keep a separate Windows boot
entry available because relocation can still fail or hang on some systems.

## Verification and Logs

Verify the ZIP against the SHA-256 published with the release. After extraction,
run `.\verify_source.ps1` in PowerShell to check the files listed in the
package's own `SHA256SUMS.txt`.

Check the `dp4a` and WMMA FP16 measurements in `解锁状态检查.bat`.
The EFI reports `ss_or=0` and `ttu=1` in `FUSE_SHADOWS` on success. Rust EFI writes numbered logs under `EFI/40HX/LOGS/` on
its boot volume. On the mounted ESP, the checker selects the newest matching
record, even if that run was interrupted. It looks for the old C EFI log
`40hx_log.txt` only when no matching Rust log exists. For a failure report,
include `diagnose.txt` and the EFI log it names from
`%LOCALAPPDATA%\40HXUnlock\logs\`.

### PCIe troubleshooting

Run `40HXInstaller.exe -gen3-status` to read the link, task target and saved
pauses. Read `%TEMP%\40HX_installer.log` before the next command or add
`-log .\pcie-status.txt` for a separate file. The task name includes Gen3
in both modes.

If Gen3 causes a bluescreen or the GPU disappears while entering Windows, boot
the original Windows entry (do not run the 40HX EFI) and run `维护工具\切换PCIe模式为GEN2.cmd`
at the package root. It clears `RMPcieLinkSpeed=0x5` and switches the logon
task to `-gen2-only` without changing the EFI, DEVID, ReBAR or display settings.

- For a driver crash, a missing GPU or a paused slot (`0x0f`, `0x10`,
  `0x40` or an interrupted request), stop retries. Boot the original Windows
  entry, run `-gen3-disable` as Administrator and save the task log and
  `nvlddmkm` events. Power off the GPU, including the external PSU on an
  OcuLink setup. Resolve Code 43 or boot crashes first.
- Once the card is stable, use the exact `-pcie-resume` command printed
  by `-gen3-status` to clear that slot's pause. It sends no speed request.
  `-gen2-only` requests up to Gen2 once. `-gen2-enable` replaces the logon
  task and removes the installer value `RMPcieLinkSpeed=0x5`. Neither
  forces a faster link down.
- On a stable Gen3 setup, check the speed under load first. A `0x56` refusal
  can occur even when the link reaches Gen3. See the
  [correction to #50](https://github.com/Cyridd/cmpunlocker/issues/50#issuecomment-8084055720).
  If RM reports only Gen1 or Gen2 capability, check the newest EFI log,
  `gpu_tls`, `port_tls` and `RMPcieLinkSpeed=0x5` after a full shutdown and
  power-on through **40HX Unlock**.

The FULL EFI always runs Fuse. There is no `-gen3-enable` or persistent Gen3
task in this version. `-gen3-disable` removes the legacy PCIe task,
`RMPcieLinkSpeed=0x5` and the Gen2 compatibility task/artifacts; it preserves
display settings and saved pauses. Gen2 compatibility is enabled with
`-gen2-enable` (plus `scripts\Gen2兼容任务.ps1 -Action Install`) and disabled
with `-gen2-disable`. Older `GEN3.CFG` files have no effect.

For full BIOS, recovery, boot-manager handoff, build, and limitation
documentation, see the
[Windows guide](https://github.com/Cyridd/cmpunlocker/blob/main/windows/README.md).

The PCIe Gen3 unlock depends on the platform and the NVIDIA driver.
Do not use this package on another GPU family without independent hardware validation.

> **Gen2 兼容补充（2027-01-01）**：`files\40HXUNLK.EFI` 基于上游 main（`5318e787`）EFI 源码，含 HDA 音频，并增加 `GEN2.CFG` 分支与旧生产序列的 Gen2 预埋；Gen2 兼容特殊模式会在 Windows 登录后运行旧 `Gen2Win Rebind` 重训任务；Gen3 新机制不加载该任务。上文若仍提到 `-gen3-enable`、Gen3 的 `RMPcieLinkSpeed=0x5` 或 Gen3 登录任务，均为上游旧版说明，本包已不采用；`-gen2-enable` 仅用于 Gen2 兼容特殊模式。
