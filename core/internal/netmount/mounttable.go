package netmount

import (
	"strconv"
	"strings"
)

const (
	mountinfoPath = "/proc/self/mountinfo"
	fstabPath     = "/etc/fstab"
)

type mountEntry struct {
	Path   string
	Fstype string
	Source string
}

type fstabEntry struct {
	mountEntry
	Options []string
}

func parseMountinfo(text string) []mountEntry {
	var out []mountEntry
	for line := range strings.SplitSeq(text, "\n") {
		mount, filesystem, ok := strings.Cut(line, " - ")
		fields := strings.Fields(mount)
		kind := strings.Fields(filesystem)
		if !ok || len(fields) < 5 || len(kind) < 2 {
			continue
		}
		out = append(out, mountEntry{Path: unescape(fields[4]), Fstype: kind[0], Source: unescape(kind[1])})
	}
	return out
}

func parseFstab(text string) []fstabEntry {
	var out []fstabEntry
	for line := range strings.SplitSeq(text, "\n") {
		fields := strings.Fields(line)
		if len(fields) < 3 || strings.HasPrefix(fields[0], "#") {
			continue
		}
		entry := fstabEntry{mountEntry: mountEntry{Source: unescape(fields[0]), Path: unescape(fields[1]), Fstype: mountedFstype(fields[2])}}
		if len(fields) > 3 {
			entry.Options = strings.Split(fields[3], ",")
		}
		out = append(out, entry)
	}
	return out
}

func mountedFstype(fstabType string) string {
	switch fstabType {
	case "sshfs", "rclone":
		return "fuse." + fstabType
	}
	return fstabType
}

func unescape(field string) string {
	if !strings.Contains(field, `\`) {
		return field
	}
	var out strings.Builder
	for index := 0; index < len(field); index++ {
		if char, ok := octalEscape(field[index:]); ok {
			out.WriteByte(char)
			index += 3
			continue
		}
		out.WriteByte(field[index])
	}
	return out.String()
}

func octalEscape(text string) (byte, bool) {
	if len(text) < 4 || text[0] != '\\' {
		return 0, false
	}
	char, err := strconv.ParseUint(text[1:4], 8, 8)
	return byte(char), err == nil
}

func optionValue(options []string, key string) (string, bool) {
	for _, option := range options {
		name, value, _ := strings.Cut(strings.TrimPrefix(option, "comment="), "=")
		if name == key {
			return value, true
		}
	}
	return "", false
}
