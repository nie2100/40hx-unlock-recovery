package hxcore

import (
	"encoding/binary"
	"encoding/xml"
	"fmt"
	"path/filepath"
	"strings"
	"unicode/utf16"
	"unicode/utf8"

	"golang.org/x/sys/windows"
)

// ScheduledPCIeTarget returns zero if the task is absent, disabled or stale.
// Pass the installer path to also verify the executable used by the task.
func ScheduledPCIeTarget(exe string) uint32 {
	xml, err := RunOut("schtasks.exe", "/query", "/tn", Gen3TaskName, "/xml")
	if err != nil {
		return 0
	}
	return PCITaskTarget(xml, exe)
}

func PCITaskTarget(text, exe string) uint32 {
	// schtasks can emit UTF-16LE or console text with a UTF-16 declaration.
	if strings.HasPrefix(text, "\xff\xfe") || strings.HasPrefix(text, "<\x00") {
		if len(text)%2 != 0 {
			return 0
		}
		data := []byte(text)
		words := make([]uint16, len(data)/2)
		for i := range words {
			words[i] = binary.LittleEndian.Uint16(data[2*i:])
		}
		text = string(utf16.Decode(words))
	}
	if !utf8.ValidString(text) {
		decoded, err := decodeSystemANSI(text)
		if err != nil {
			return 0
		}
		text = decoded
	}
	text = strings.TrimSpace(strings.TrimPrefix(text, "\ufeff"))
	if strings.HasPrefix(text, "<?xml ") {
		_, rest, ok := strings.Cut(text, "?>")
		if !ok {
			return 0
		}
		text = rest
	}
	var task struct {
		XMLName xml.Name `xml:"Task"`
		Enabled *bool    `xml:"Settings>Enabled"`
		Actions struct {
			Exec  []struct{ Command, Arguments string } `xml:"Exec"`
			Other []struct{}                            `xml:",any"`
		} `xml:"Actions"`
	}
	if xml.Unmarshal([]byte(text), &task) != nil || (task.Enabled != nil && !*task.Enabled) {
		return 0
	}
	if len(task.Actions.Exec) != 1 || len(task.Actions.Other) != 0 {
		return 0
	}
	action := task.Actions.Exec[0]
	path := strings.TrimSpace(action.Command)
	if len(path) >= 2 && path[0] == '"' && path[len(path)-1] == '"' {
		path = path[1 : len(path)-1]
	}
	if !filepath.IsAbs(path) || (exe != "" && !strings.EqualFold(filepath.Clean(path), filepath.Clean(exe))) {
		return 0
	}
	switch strings.Join(strings.Fields(action.Arguments), " ") {
	case "-gen2-only -silent":
		return 2
	case "-gen3 -silent":
		return 3
	}
	return 0
}

// CP_ACP is the system ANSI code page used by console tools such as schtasks.
const cpACP = 0

// decodeSystemANSI converts legacy console output (for example GBK on a
// Chinese-locale Windows installation) to UTF-8 before XML parsing.
func decodeSystemANSI(text string) (string, error) {
	if text == "" {
		return text, nil
	}
	data := []byte(text)
	n, err := windows.MultiByteToWideChar(cpACP, 0, &data[0], int32(len(data)), nil, 0)
	if err != nil {
		return "", err
	}
	if n == 0 {
		return "", fmt.Errorf("MultiByteToWideChar returned no characters")
	}
	buf := make([]uint16, n)
	n, err = windows.MultiByteToWideChar(cpACP, 0, &data[0], int32(len(data)), &buf[0], n)
	if err != nil {
		return "", err
	}
	if n == 0 {
		return "", fmt.Errorf("MultiByteToWideChar conversion failed")
	}
	return windows.UTF16ToString(buf[:n]), nil
}
