// Copyright 2026 9D Mobile. Licensed under GPLv3 like the rest of 9D Remote.

package ninelink

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"tailscale.com/tsnet"
)

// fakeServers replaces tsnet.Server.Start/Close (no network) and counts how
// many nodes are "alive" (started and not closed) at once.
type fakeServers struct {
	startErrs []error       // error of the i-th start (nil if out of range)
	closeGate chan struct{} // if non-nil, Close blocks until it is closed

	mu       sync.Mutex
	starts   int
	alive    int
	maxAlive int
	closes   atomic.Int32
}

func (f *fakeServers) hook(*tsnet.Server) (func() error, func() error) {
	start := func() error {
		f.mu.Lock()
		defer f.mu.Unlock()
		i := f.starts
		f.starts++
		var err error
		if i < len(f.startErrs) {
			err = f.startErrs[i]
		}
		f.alive++
		if f.alive > f.maxAlive {
			f.maxAlive = f.alive
		}
		return err
	}
	closeFn := func() error {
		if f.closeGate != nil {
			<-f.closeGate
		}
		f.mu.Lock()
		f.alive--
		f.mu.Unlock()
		f.closes.Add(1)
		return nil
	}
	return start, closeFn
}

func useFake(t *testing.T, f *fakeServers) {
	t.Helper()
	testHookServerFuncs = f.hook
	oldReq := requireInterfaces
	requireInterfaces = false
	t.Cleanup(func() {
		Stop()
		testHookServerFuncs = nil
		requireInterfaces = oldReq
		mu.Lock()
		lastDir = ""
		mu.Unlock()
	})
}

func curNode() *node {
	mu.Lock()
	defer mu.Unlock()
	return cur
}

func waitStarted(t *testing.T, n *node) {
	t.Helper()
	select {
	case <-n.startDone:
	case <-time.After(5 * time.Second):
		t.Fatal("start did not finish")
	}
}

func TestStartAfterStartFailedStartsNewNode(t *testing.T) {
	f := &fakeServers{startErrs: []error{errors.New("netmon: no interfaces")}}
	useFake(t, f)
	dir := t.TempDir()

	if err := Start(dir, "h"); err != nil {
		t.Fatal(err)
	}
	first := curNode()
	waitStarted(t, first)
	if State() != StateStartFailed {
		t.Fatalf("state %s, want StartFailed", State())
	}
	if err := Start(dir, "h"); err != nil {
		t.Fatal(err)
	}
	second := curNode()
	if second == nil || second == first {
		t.Fatal("Start after StartFailed did not create a new node")
	}
	waitStarted(t, second)
	if second.failed() {
		t.Fatal("second start failed")
	}
	if f.closes.Load() != 1 {
		t.Fatalf("failed node closed %d times, want 1", f.closes.Load())
	}
	// Same dir while started: still a no-op.
	if err := Start(dir, "h"); err != nil || curNode() != second {
		t.Fatalf("Start on a started node: err %v, node replaced %v", err, curNode() != second)
	}
}

func TestStartWaitsForStopToFinish(t *testing.T) {
	f := &fakeServers{closeGate: make(chan struct{})}
	useFake(t, f)
	dir := t.TempDir()

	if err := Start(dir, "h"); err != nil {
		t.Fatal(err)
	}
	waitStarted(t, curNode())

	stopped := make(chan struct{})
	go func() { Stop(); close(stopped) }()
	for { // wait until Stop has removed the node and is closing it
		mu.Lock()
		c := closing
		mu.Unlock()
		if c != nil {
			break
		}
		time.Sleep(time.Millisecond)
	}
	started := make(chan error, 1)
	go func() { started <- Start(dir, "h") }()
	select {
	case err := <-started:
		t.Fatalf("Start returned (%v) while the old node was still closing", err)
	case <-time.After(150 * time.Millisecond):
	}
	// A second Stop while closing must also wait.
	stop2 := make(chan struct{})
	go func() { Stop(); close(stop2) }()
	select {
	case <-stop2:
		t.Fatal("Stop returned while a node was still closing")
	case <-time.After(50 * time.Millisecond):
	}

	close(f.closeGate)
	<-stopped
	if err := <-started; err != nil {
		t.Fatal(err)
	}
	<-stop2
	if n := curNode(); n != nil {
		waitStarted(t, n)
	}
	f.mu.Lock()
	maxAlive := f.maxAlive
	f.mu.Unlock()
	if maxAlive != 1 {
		t.Fatalf("%d nodes alive at once, want 1", maxAlive)
	}
}

func TestLogoutWhenNotRunningWipesState(t *testing.T) {
	f := &fakeServers{startErrs: []error{errors.New("bad state")}}
	useFake(t, f)
	dir := t.TempDir()
	state := filepath.Join(dir, "tailscaled.state")
	keep := filepath.Join(dir, "other.txt")
	if err := Start(dir, "h"); err != nil {
		t.Fatal(err)
	}
	for _, p := range []string{state, keep} {
		if err := os.WriteFile(p, []byte("x"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	waitStarted(t, curNode())

	err := Logout()
	if err == nil || !strings.Contains(err.Error(), "not running") {
		t.Fatalf("Logout error %v, want the not-running notice", err)
	}
	if _, err := os.Stat(state); !os.IsNotExist(err) {
		t.Fatal("tailscaled.state not deleted")
	}
	if _, err := os.Stat(keep); err != nil {
		t.Fatal("non-tsnet file deleted")
	}
	if State() != StateNotStarted || f.closes.Load() != 1 {
		t.Fatalf("state %s, closes %d", State(), f.closes.Load())
	}

	// Already stopped: still wipes the last stateDir.
	os.WriteFile(state, []byte("x"), 0o600)
	if err := Logout(); err == nil {
		t.Fatal("Logout of a stopped node must report that control was not told")
	}
	if _, err := os.Stat(state); !os.IsNotExist(err) {
		t.Fatal("tailscaled.state not deleted after Stop")
	}
}

func TestLogoutNeverStarted(t *testing.T) {
	useFake(t, &fakeServers{})
	if err := Logout(); err == nil || !strings.Contains(err.Error(), "not started") {
		t.Fatalf("Logout without Start: %v", err)
	}
}

func TestWipeStateRefusesLiveNode(t *testing.T) {
	useFake(t, &fakeServers{})
	dir := t.TempDir()
	if err := Start(dir, "h"); err != nil {
		t.Fatal(err)
	}
	waitStarted(t, curNode())
	state := filepath.Join(dir, "tailscaled.state")
	os.WriteFile(state, []byte("x"), 0o600)
	if err := wipeState(dir); err == nil {
		t.Fatal("wipeState deleted the state of a live node")
	}
	if _, err := os.Stat(state); err != nil {
		t.Fatal("state of a live node deleted")
	}
}

func TestStartRequiresInterfaces(t *testing.T) {
	useFake(t, &fakeServers{})
	requireInterfaces = true
	ifMu.Lock()
	oldOn := ifGetterOn
	ifGetterOn = false
	ifMu.Unlock()
	defer func() {
		ifMu.Lock()
		ifGetterOn = oldOn
		ifMu.Unlock()
	}()
	if err := Start(t.TempDir(), "h"); err == nil {
		t.Fatal("Start without SetInterfaces accepted")
	}
	if curNode() != nil {
		t.Fatal("node created")
	}
}
