package netmount

import (
	"context"
	"net/url"
	"os"
	"os/exec"
	"os/user"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"github.com/duxlabs-dev/dux-files/core/internal/pathutil"
	"github.com/duxlabs-dev/dux-files/core/internal/wire"
	"github.com/duxlabs-dev/dux-go/files"
)

const (
	kernelPrefix        = "kernel:"
	gvfsFuseFstype      = "fuse.gvfsd-fuse"
	mountCommandTimeout = time.Minute
)

var networkFstypes = []string{
	"nfs", "nfs4", "cifs", "smb3", "smbfs", "9p", "afs", "ceph", "glusterfs", "davfs",
	"fuse.sshfs", "fuse.rclone", "fuse.ceph",
}

var slowFstypes = []string{"autofs", gvfsFuseFstype}

var systemFstypes = []string{
	"autofs", "cgroup", "cgroup2", "configfs", "debugfs", "devpts", "devtmpfs", "ecryptfs",
	gvfsFuseFstype, "fuse.portal", "fusectl", "hugetlbfs", "mqueue", "nfsd", "overlay", "proc",
	"pstore", "rpc_pipefs", "securityfs", "selinuxfs", "sysfs", "tmpfs",
}

var systemPaths = []string{
	"/", "/bin", "/boot", "/dev", "/etc", "/home", "/lib", "/lib64", "/libexec", "/media", "/mnt", "/net",
	"/opt", "/proc", "/root", "/run", "/sbin", "/srv", "/sys", "/tmp", "/usr", "/usr/local",
	"/var", "/var/crash", "/var/local", "/var/log", "/var/log/audit", "/var/mail", "/var/run", "/var/tmp",
}

var blockSources = []string{"/dev/", "UUID=", "LABEL=", "PARTUUID=", "PARTLABEL="}

type viewer struct {
	home string
	name string
}

func currentViewer() viewer {
	home, _ := os.UserHomeDir()
	account, err := user.Current()
	if err != nil {
		return viewer{home: home}
	}
	return viewer{home: home, name: account.Username}
}

func (v viewer) livesOn(path string) bool {
	return v.home != "" && pathutil.Within(v.home, path)
}

func (v viewer) owns(path string) bool {
	if v.home != "" && pathutil.Under(path, v.home) {
		return true
	}
	rest, ok := strings.CutPrefix(strings.TrimPrefix(path, "/run"), "/media/")
	if !ok || rest == "" {
		return false
	}
	return !strings.Contains(rest, "/") || (v.name != "" && strings.HasPrefix(rest, v.name+"/"))
}

func MountedNetworkPaths(mountinfo string) []string {
	var out []string
	for _, entry := range parseMountinfo(mountinfo) {
		if networkFs(entry) || slices.Contains(slowFstypes, entry.Fstype) {
			out = append(out, entry.Path)
		}
	}
	return out
}

func GvfsRoots(mountinfo string) []string {
	var out []string
	for _, entry := range parseMountinfo(mountinfo) {
		if entry.Fstype == gvfsFuseFstype {
			out = append(out, entry.Path)
		}
	}
	return out
}

func kernelMounts(mounted []mountEntry, configured []fstabEntry, who viewer) []Mount {
	active := map[string]mountEntry{}
	automounts := map[string]bool{}
	for _, entry := range mounted {
		if entry.Fstype == "autofs" {
			automounts[entry.Path] = true
			continue
		}
		active[entry.Path] = entry
	}

	seen := map[string]bool{}
	var out []Mount
	for _, entry := range configured {
		if seen[entry.Path] {
			continue
		}
		seen[entry.Path] = true
		if !listed(entry.mountEntry, entry.Options, who) {
			continue
		}
		mount := kernelMount(entry.mountEntry, entry.Options)
		mount.automount = automounts[entry.Path]
		_, mount.Mounted = active[entry.Path]
		out = append(out, mount)
	}

	for _, entry := range mounted {
		if seen[entry.Path] || active[entry.Path] != entry || !listed(entry, nil, who) {
			continue
		}
		seen[entry.Path] = true
		mount := kernelMount(entry, nil)
		mount.Mounted = true
		out = append(out, mount)
	}
	return out
}

func listed(entry mountEntry, options []string, who viewer) bool {
	_, shown := optionValue(options, "x-gvfs-show")
	_, hidden := optionValue(options, "x-gvfs-hide")

	switch {
	case !filepath.IsAbs(entry.Path), blockBacked(entry.Source), slices.Contains(systemFstypes, entry.Fstype):
		return false
	case shown:
		return true
	case hidden, systemPath(entry.Path), strings.Contains(entry.Path, "/."), who.livesOn(entry.Path):
		return false
	case networkFs(entry):
		return true
	}
	return who.owns(entry.Path)
}

func networkFs(entry mountEntry) bool {
	return slices.Contains(networkFstypes, entry.Fstype) || strings.HasPrefix(entry.Source, "//")
}

func blockBacked(source string) bool {
	return slices.ContainsFunc(blockSources, func(prefix string) bool {
		return strings.HasPrefix(source, prefix)
	})
}

func systemPath(path string) bool {
	if slices.Contains(systemPaths, path) {
		return true
	}
	return strings.HasPrefix(path, "/dev/") || strings.HasPrefix(path, "/proc/") || strings.HasPrefix(path, "/sys/")
}

func kernelMount(entry mountEntry, options []string) Mount {
	mount := Mount{
		ID:       kernelPrefix + entry.Path,
		Name:     filepath.Base(entry.Path),
		Path:     entry.Path,
		Source:   entry.Source,
		Scheme:   entry.Fstype,
		Kind:     KindDevice,
		IconName: "drive-harddisk",
		Kernel:   true,
	}
	if networkFs(entry) {
		mount.Kind = KindNetwork
		mount.IconName = "folder-remote"
	}
	if name, ok := optionValue(options, "x-gvfs-name"); ok && name != "" {
		mount.Name = unescapeURI(name)
	}
	if icon, ok := optionValue(options, "x-gvfs-icon"); ok && icon != "" {
		mount.IconName = unescapeURI(icon)
	}
	return mount
}

func unescapeURI(value string) string {
	decoded, err := url.PathUnescape(value)
	if err != nil {
		return value
	}
	return decoded
}

func readHostTables() (string, string) {
	mountinfo, _ := os.ReadFile(mountinfoPath)
	fstab, _ := os.ReadFile(fstabPath)
	return string(mountinfo), string(fstab)
}

func mountKernel(mount Mount) error {
	if !mount.automount {
		return runMountCommand("mount", mount.Path)
	}
	dir, err := os.Open(mount.Path)
	if err != nil {
		return files.Wrap(mount.Path, err)
	}
	return dir.Close()
}

func runMountCommand(name, path string) error {
	ctx, cancel := context.WithTimeout(context.Background(), mountCommandTimeout)
	defer cancel()

	output, err := exec.CommandContext(ctx, name, "--", path).CombinedOutput()
	if err == nil {
		return nil
	}
	if reason := strings.TrimSpace(string(output)); reason != "" {
		return wire.Fail(files.CodeIO, "%s", reason)
	}
	return wire.Fail(files.CodeIO, "%s %s: %v", name, path, err)
}
