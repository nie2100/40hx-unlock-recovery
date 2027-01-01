package main

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"

	hxcore "40hxcore"
)

// configureGen2Special enables the local CMP 40HX Gen2 compatibility mode:
// \EFI\40HX\GEN2.CFG=1 (EFI boot-time Gen2 pre-seed) and a SYSTEM logon task
// that requests up to Gen2. It clears the legacy Gen3 policy/task first.
func configureGen2Special() bool {
	owned, release := gen3AcquireSingleInstance()
	if !owned {
		fmt.Println("[Gen2] Another PCIe operation is running")
		return false
	}
	defer release()
	unlock, err := hxcore.LockDisplayPolicy()
	if err != nil {
		fmt.Println("  [Gen2]", err)
		return false
	}
	defer unlock()
	esp := hxcore.MountESP()
	if esp == "" {
		fmt.Println(tr(
			"  [Gen2] Cannot mount the ESP to verify the installed EFI.",
			"  [Gen2] Не удалось подключить ESP для проверки установленного EFI.",
			"  [Gen2] 无法挂载 ESP 以验证已安装的 EFI。",
		))
		return false
	}
	defer hxcore.UnmountESP(esp)
	if err := verifyInstalledFuse(esp); err != nil {
		fmt.Println("  [Gen2]", err)
		return false
	}
	if err := verifyInstalledGen2Fuse(); err != nil {
		fmt.Println("  [Gen2]", err)
		return false
	}
	gen2Original, gen2Existed, gen2ReadErr := readGen2Policy(esp)
	if gen2ReadErr != nil {
		fmt.Println("  [Gen2] cannot read existing GEN2.CFG:", gen2ReadErr)
		return false
	}
	rollbackGen2 := func(stage string) {
		if err := restoreGen2Policy(esp, gen2Original, gen2Existed); err != nil {
			fmt.Printf("  [Gen2] GEN2.CFG rollback failed after %s: %v\n", stage, err)
		}
	}
	if err := removeGen3Task(hxcore.RunOut); err != nil {
		fmt.Println("[Gen2]", err)
		return false
	}
	if err := hxcore.DisablePcieGen3Registry(); err != nil {
		fmt.Println("[Gen2]", err)
		return false
	}
	if err := applyGen2Policy(esp, true); err != nil {
		fmt.Println("  [Gen2] GEN2.CFG write/readback failed:", err)
		rollbackGen2("write")
		return false
	}
	if err := setupGen2Task(); err != nil {
		fmt.Println("[Gen2]", err)
		rollbackGen2("task setup")
		return false
	}
	fmt.Println(tr(
		"  [Gen2] GEN2.CFG=1 and the Gen2 logon task are set. Power off fully before the next boot.",
		"  [Gen2] Установлены GEN2.CFG=1 и задача входа Gen2. Полностью выключите компьютер перед следующей загрузкой.",
		"  [Gen2] 已写入 GEN2.CFG=1 并注册 Gen2 登录任务。请完全关机后再开机。",
	))
	return true
}

func setupGen2Task() error {
	exe, err := os.Executable()
	if err != nil {
		return fmt.Errorf("failed to resolve executable path: %w", err)
	}
	abs, _ := filepath.Abs(exe)
	var lastErr string
	for attempt := 1; attempt <= 3; attempt++ {
		out, cerr := hxcore.RunOut("schtasks.exe", "/create", "/tn", hxcore.Gen3TaskName,
			"/tr", fmt.Sprintf("\"%s\" -gen2-only -silent", abs),
			"/sc", "onlogon", "/ru", "SYSTEM", "/delay", "0000:15", "/f")
		if cerr == nil {
			if hxcore.LegacyPCIeTarget() != 2 {
				if cleanupErr := removeGen3Task(hxcore.RunOut); cleanupErr != nil {
					return fmt.Errorf("cannot verify Gen2 logon task; cleanup failed: %v", cleanupErr)
				}
				return errors.New("cannot verify Gen2 logon task")
			}
			fmt.Println(tr(
				"  [Gen2] SYSTEM task registered (15s logon delay, silent): ",
				"  [Gen2] Задача SYSTEM зарегистрирована (задержка 15с при входе, тихо): ",
				"  [Gen2] SYSTEM 任务已注册(登录延迟15s，静默): ",
			) + abs + " -gen2-only")
			return nil
		}
		lastErr = strings.TrimSpace(out)
		if attempt < 3 {
			time.Sleep(800 * time.Millisecond)
		}
	}
	return fmt.Errorf("Gen2 scheduled task creation failed: %s", lastErr)
}

// clearGen2PolicyForInstall removes \\EFI\\40HX\\GEN2.CFG before a default
// installation so an old Gen2 compatibility policy cannot survive an upgrade.
func clearGen2PolicyForInstall() error {
	unlock, err := hxcore.LockDisplayPolicy()
	if err != nil {
		return err
	}
	defer unlock()
	esp := hxcore.MountESP()
	if esp == "" {
		return errors.New("cannot mount the ESP to remove GEN2.CFG")
	}
	defer hxcore.UnmountESP(esp)
	return applyGen2Policy(esp, false)
}

// disableGen2Special removes GEN2.CFG and the Gen2 logon task, restoring the
// default FULL EFI path used by the new upstream PCIe mode.
func disableGen2Special() bool {
	owned, release := gen3AcquireSingleInstance()
	if !owned {
		fmt.Println("[Gen2] Another PCIe operation is running")
		return false
	}
	defer release()
	unlock, err := hxcore.LockDisplayPolicy()
	if err != nil {
		fmt.Println("  [Gen2]", err)
		return false
	}
	defer unlock()
	esp := hxcore.MountESP()
	if esp == "" {
		fmt.Println(tr(
			"  [Gen2] Cannot mount the ESP to remove GEN2.CFG; no setting changed.",
			"  [Gen2] Не удалось подключить ESP для удаления GEN2.CFG; настройки не изменены.",
			"  [Gen2] 无法挂载 ESP 以移除 GEN2.CFG；未更改设置。",
		))
		return false
	}
	defer hxcore.UnmountESP(esp)
	if err := applyGen2Policy(esp, false); err != nil {
		fmt.Println("  [Gen2]", err)
		return false
	}
	if err := removeGen3Task(hxcore.RunOut); err != nil {
		fmt.Println("[Gen2]", err)
		return false
	}
	removeLegacyGen2Artifacts()
	fmt.Println(tr(
		"  [Gen2] GEN2.CFG removed and the Gen2 logon task cleared. The default FULL EFI path is restored.",
		"  [Gen2] GEN2.CFG удалён, задача входа Gen2 очищена. Восстановлен стандартный путь FULL EFI.",
		"  [Gen2] 已移除 GEN2.CFG 并清除 Gen2 登录任务，恢复默认 FULL EFI 流程。",
	))
	return true
}
