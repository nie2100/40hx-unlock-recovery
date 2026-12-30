package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"os"
)

const (
	gen2PolicyFile     = "GEN2.CFG"
	gen2PolicyEnabled  = "CMP40HX_GEN2_V1=1\n"
	gen2PolicyDisabled = "CMP40HX_GEN2_V1=0\n"
)

func gen2PolicySupported(image []byte) bool {
	var path []byte
	for _, c := range efiDir + "\\" + gen2PolicyFile + "\x00" {
		path = binary.LittleEndian.AppendUint16(path, uint16(c))
	}
	return bytes.Contains(image, path) &&
		bytes.Contains(image, []byte("CMPUNLOCKER-GEN2: POLICY file="))
}

func verifyInstalledGen2Fuse() error {
	selected, _, err := resolveEFIPayload()
	if err != nil {
		return err
	}
	if !gen2PolicySupported(selected) {
		return errors.New(tr(
			"Selected EFI does not support the Gen2 compatibility policy.",
			"Выбранный EFI не поддерживает политику совместимости Gen2.",
			"所选 EFI 不支持 Gen2 兼容模式策略。",
		))
	}
	return nil
}

func applyGen2Policy(esp string, enable bool) error {
	path := gen2PolicyPath(esp)
	if enable {
		return writeVerified(path, []byte(gen2PolicyEnabled))
	}
	if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
		return fmt.Errorf("remove %s: %w", path, err)
	}
	return nil
}

func gen2PolicyPath(esp string) string {
	return esp + ":" + efiDir + "\\" + gen2PolicyFile
}

func readGen2Policy(esp string) ([]byte, bool, error) {
	data, err := os.ReadFile(gen2PolicyPath(esp))
	if err == nil {
		return data, true, nil
	}
	if os.IsNotExist(err) {
		return nil, false, nil
	}
	return nil, false, err
}

func restoreGen2Policy(esp string, data []byte, existed bool) error {
	if existed {
		return writeVerified(gen2PolicyPath(esp), data)
	}
	if err := os.Remove(gen2PolicyPath(esp)); err != nil && !os.IsNotExist(err) {
		return err
	}
	return nil
}
