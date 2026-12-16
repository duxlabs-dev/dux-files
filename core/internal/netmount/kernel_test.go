package netmount

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/duxlabs-dev/dux-go/ipc"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

var me = viewer{home: "/home/me", name: "me"}

func listKernel(mountinfo, fstab string) []Mount {
	return kernelMounts(parseMountinfo(mountinfo), parseFstab(fstab), me)
}

func TestKernelMountsMergeFstabWithTheMountTable(t *testing.T) {
	mountinfo := `22 1 259:2 / / rw,relatime shared:1 - ext4 /dev/nvme0n1p2 rw
98 22 0:55 / /mnt/nas\040share rw,relatime shared:60 - nfs4 nas:/export rw
99 22 0:56 / /home/me/remote rw - fuse.sshfs me@host: rw
`
	fstab := `# network shares
nas:/export /mnt/nas\040share nfs4 noauto,x-gvfs-name=Family%20NAS,x-gvfs-icon=network-server
//nas/photos /mnt/photos cifs noauto,credentials=/run/secret 0 0
UUID=1234 /mnt/local ext4 defaults 0 2
`

	assert.Equal(t, []Mount{
		{ID: "kernel:/mnt/nas share", Name: "Family NAS", Path: "/mnt/nas share", Source: "nas:/export", Scheme: "nfs4", Kind: KindNetwork, IconName: "network-server", Kernel: true, Mounted: true},
		{ID: "kernel:/mnt/photos", Name: "photos", Path: "/mnt/photos", Source: "//nas/photos", Scheme: "cifs", Kind: KindNetwork, IconName: "folder-remote", Kernel: true},
		{ID: "kernel:/home/me/remote", Name: "remote", Path: "/home/me/remote", Source: "me@host:", Scheme: "fuse.sshfs", Kind: KindNetwork, IconName: "folder-remote", Kernel: true, Mounted: true},
	}, listKernel(mountinfo, fstab))
}

func TestKernelMountsTreatAnArmedAutomountAsUnmounted(t *testing.T) {
	fstab := "me@host:/ /run/media/me/remote_root fuse.sshfs noauto,x-systemd.automount,_netdev 0 0\n"
	armed := "100 22 0:57 / /run/media/me/remote_root rw - autofs systemd-1 rw\n"
	triggered := armed + "101 100 0:58 / /run/media/me/remote_root rw - fuse.sshfs me@host:/ rw\n"

	mounts := listKernel(armed, fstab)
	require.Len(t, mounts, 1)
	assert.False(t, mounts[0].Mounted)
	assert.True(t, mounts[0].automount)

	mounts = listKernel(triggered, fstab)
	require.Len(t, mounts, 1)
	assert.True(t, mounts[0].Mounted)
}

func TestKernelMountsFollowDesktopListingRules(t *testing.T) {
	mountinfo := `22 1 259:2 / / rw - ext4 /dev/nvme0n1p2 rw
30 22 0:40 / /proc/sys/fs/binfmt_misc rw - autofs systemd-1 rw
31 22 0:41 / /run/user/1000/gvfs rw - fuse.gvfsd-fuse gvfsd-fuse rw
32 22 0:42 / /run/user/1000/doc rw - fuse.portal portal rw
33 22 0:43 / /home rw - nfs4 nas:/home rw
34 22 0:44 / /home/me rw - nfs4 nas:/home/me rw
35 22 0:45 / /home/me/.cache/build rw - fuse.sshfs builder: rw
36 22 0:46 / /home/me/Vault rw - fuse.gocryptfs /home/me/.vault rw
37 22 0:47 / /media/shared rw - virtiofs shared rw
38 22 0:48 / /run/media/me/phone rw - fuse.jmtpfs jmtpfs rw
39 22 0:49 / /run/media/other/stick rw - fuse.exfat exfat rw
40 22 0:50 / /srv/pool rw - fuse.mergerfs a:b rw
41 22 0:51 / /home/me/tmp rw - tmpfs tmpfs rw
42 22 8:17 / /run/media/me/usb rw - vfat /dev/sdb1 rw
43 22 0:52 / /mnt/nas rw - nfs4 nas:/export rw
44 22 0:53 / /mnt/secret rw - cifs //nas/secret rw
45 22 0:54 / /srv/shown rw - fuse.mergerfs c:d rw
`
	fstab := `//nas/secret /mnt/secret cifs noauto,x-gvfs-hide 0 0
c:d /srv/shown fuse.mergerfs defaults,comment=x-gvfs-show 0 0
`

	listed := map[string]string{}
	for _, mount := range listKernel(mountinfo, fstab) {
		listed[mount.Path] = mount.Kind
	}
	assert.Equal(t, map[string]string{
		"/srv/shown":          KindDevice,
		"/home/me/Vault":      KindDevice,
		"/media/shared":       KindDevice,
		"/run/media/me/phone": KindDevice,
		"/mnt/nas":            KindNetwork,
	}, listed)
}

func kernelService(t *testing.T, mountinfo *string, fstab string) *Service {
	t.Helper()
	svc := NewService(nil, t.TempDir())
	svc.viewer = me
	svc.readTables = func() (string, string) { return *mountinfo, fstab }
	svc.refreshKernel()
	return svc
}

func fakeCommand(t *testing.T, name, script string) {
	t.Helper()
	dir := t.TempDir()
	require.NoError(t, os.WriteFile(filepath.Join(dir, name), []byte("#!/bin/sh\n"+script+"\n"), 0o755))
	t.Setenv("PATH", dir)
}

func TestHandleMountReportsWhyMountFailed(t *testing.T) {
	mountinfo := ""
	svc := kernelService(t, &mountinfo, "nas:/export /mnt/nas nfs noauto 0 0\n")
	fakeCommand(t, "mount", `echo "mount: $2: must be superuser to use mount." >&2; exit 1`)

	out := call(t, svc, ipc.Request{ID: 1, Method: "network.mount", Params: map[string]any{"id": "kernel:/mnt/nas"}})
	assert.Equal(t, "EIO", out["code"])
	assert.Equal(t, "mount: /mnt/nas: must be superuser to use mount.", out["error"])
}

func TestHandleDisconnectUnmountsKernelMountsWithoutGvfs(t *testing.T) {
	mountinfo := "98 22 0:55 / /mnt/nas rw - nfs nas:/export rw\n"
	published := make(snapshots, 1)
	svc := kernelService(t, &mountinfo, "nas:/export /mnt/nas nfs noauto 0 0\n")
	svc.bus = published
	fakeCommand(t, "umount", `test "$2" = /mnt/nas`)

	mountinfo = ""
	out := call(t, svc, ipc.Request{ID: 1, Method: "network.disconnect", Params: map[string]any{"id": "/mnt/nas"}})
	assert.Equal(t, map[string]any{"id": "/mnt/nas", "mounted": false}, out["result"])

	snapshot := <-published
	require.Len(t, snapshot.Mounts, 1)
	assert.False(t, snapshot.Mounts[0].Mounted)
}
