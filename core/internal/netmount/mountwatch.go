package netmount

import "golang.org/x/sys/unix"

type tableWatch struct {
	table int
	wake  int
	stop  int
}

func watchMountTable() (*tableWatch, error) {
	// not os.Open: the runtime poller would take the change event before poll sees it
	table, err := unix.Open(mountinfoPath, unix.O_RDONLY|unix.O_CLOEXEC, 0)
	if err != nil {
		return nil, err
	}
	var pipe [2]int
	if err := unix.Pipe2(pipe[:], unix.O_CLOEXEC); err != nil {
		_ = unix.Close(table)
		return nil, err
	}
	return &tableWatch{table: table, wake: pipe[0], stop: pipe[1]}, nil
}

func (w *tableWatch) waitForChange() bool {
	fds := []unix.PollFd{
		{Fd: int32(w.table), Events: unix.POLLPRI},
		{Fd: int32(w.wake)},
	}
	for {
		_, err := unix.Poll(fds, -1)
		switch {
		case err == unix.EINTR:
			continue
		case err != nil, fds[1].Revents != 0:
			return false
		}
		return true
	}
}

func (w *tableWatch) Stop() {
	_ = unix.Close(w.stop)
}

func (w *tableWatch) release() {
	_ = unix.Close(w.table)
	_ = unix.Close(w.wake)
}
