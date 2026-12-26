// Copyright 2026 9D Mobile. Licensed under GPLv3 like the rest of 9D Remote.

package ninelink

import (
	"strings"
	"testing"
)

func TestRedact(t *testing.T) {
	in := "To start this tsnet server, restart with TS_AUTHKEY set, or go to: https://login.tailscale.com/a/1a2b3c4d5e6f " +
		"key nodekey:0123456789abcdef0123 auth tskey-auth-kAbCdEf123456-XyZ"
	out := redact(in)
	for _, bad := range []string{"login.tailscale.com", "1a2b3c4d5e6f", "0123456789abcdef0123", "kAbCdEf123456"} {
		if strings.Contains(out, bad) {
			t.Fatalf("redact left %q in %q", bad, out)
		}
	}
	r := newLogRing(3)
	for _, s := range []string{"a", "b", "c", "d"} {
		r.add("", s)
	}
	got := r.String()
	if strings.Contains(got, " a\n") || !strings.HasSuffix(got, " d\n") {
		t.Fatalf("ring order wrong: %q", got)
	}
}

func TestParseInterfaces(t *testing.T) {
	desc := `{"defaultRoute":"wlan0","gateway":"192.168.1.1","interfaces":[
	 {"name":"lo","index":1,"mtu":65536,"up":true,"loopback":true,"addrs":["127.0.0.1/8","::1/128"]},
	 {"name":"wlan0","index":30,"mtu":1500,"up":true,"multicast":true,"broadcast":true,
	  "addrs":["192.168.1.23/24","fe80::1c2d:3eff:fe4f:5a6b%wlan0/64"]},
	 {"name":"rmnet_data0","index":12,"mtu":1400,"up":false,"pointToPoint":true,"addrs":[]}]}`
	d, list, err := parseInterfaces(desc)
	if err != nil {
		t.Fatal(err)
	}
	if d.DefaultRoute != "wlan0" || len(list) != 3 {
		t.Fatalf("desc %+v, %d ifaces", d, len(list))
	}
	if !list[0].IsLoopback() || !list[1].IsUp() || list[2].IsUp() {
		t.Fatal("flags wrong")
	}
	addrs, _ := list[1].Addrs()
	if len(addrs) != 2 || addrs[0].String() != "192.168.1.23/24" || addrs[1].String() != "fe80::1c2d:3eff:fe4f:5a6b/64" {
		t.Fatalf("addrs %v", addrs)
	}
	if a, _ := list[2].Addrs(); a == nil || len(a) != 0 {
		t.Fatal("empty addr list must stay non-nil (so netmon does not query the OS)")
	}
	if _, _, err := parseInterfaces(`{"interfaces":[{"name":"x","addrs":["nope"]}]}`); err == nil {
		t.Fatal("bad address accepted")
	}
}
