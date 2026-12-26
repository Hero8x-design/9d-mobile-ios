// Copyright 2026 9D Mobile. Licensed under GPLv3 like the rest of 9D Remote.

//go:build live

package ninelink

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"tailscale.com/ipn/store/mem"
)

// TestLiveLifecycle talks to the real Tailscale control server (no login is
// completed). Opt in with: go test -tags "live ts_omit_logtail" -run Live .
// It uses an ephemeral in-memory store so no node key touches the disk and
// never prints the AuthURL.
func TestLiveLifecycle(t *testing.T) {
	testHookEphemeralStore = new(mem.Store)
	defer func() { testHookEphemeralStore = nil }()
	dir := t.TempDir()

	t0 := time.Now()
	if err := Start(dir, "ninelink-hosttest"); err != nil {
		t.Fatal(err)
	}
	if d := time.Since(t0); d > time.Second {
		t.Fatalf("Start blocked for %v", d)
	}
	if err := Start(dir, "ninelink-hosttest"); err != nil {
		t.Fatalf("second Start with same dir: %v", err)
	}
	if err := Start(filepath.Join(dir, "other"), "x"); err == nil {
		t.Fatal("Start with another dir while running must fail")
	}

	var url string
	deadline := time.Now().Add(30 * time.Second)
	for time.Now().Before(deadline) {
		if url = AuthURL(); url != "" {
			break
		}
		time.Sleep(250 * time.Millisecond)
	}
	t.Logf("state after %v: %s", time.Since(t0).Round(time.Millisecond), State())
	if State() != "NeedsLogin" {
		t.Fatalf("state %s, want NeedsLogin", State())
	}
	if !strings.HasPrefix(url, "https://login.tailscale.com/") {
		t.Fatal("AuthURL missing or unexpected host (not printed)")
	}
	if strings.Contains(Logs(), url) || strings.Contains(Logs(), "login.tailscale.com/a/") {
		t.Fatal("AuthURL leaked into the log ring")
	}
	if Self() != "{}" || Peers() != "[]" {
		t.Fatalf("self/peers before login: %s %s", Self(), Peers())
	}
	if err := StartProxy("127.0.0.1", "100.100.100.100", 47989); err == nil {
		t.Fatal("StartProxy succeeded before login")
	}

	Stop()
	if State() != StateNotStarted {
		t.Fatalf("state after Stop: %s", State())
	}
	// No log-upload artefacts (tsnet.startLogger writes these when logtail
	// is compiled in and not under test) and no state file (memory store).
	ents, _ := os.ReadDir(dir)
	for _, e := range ents {
		t.Logf("state dir entry: %s", e.Name())
		if strings.HasPrefix(e.Name(), "tailscaled") {
			t.Errorf("unexpected file %s", e.Name())
		}
	}
}
