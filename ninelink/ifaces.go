// Copyright 2026 9D Mobile. Licensed under GPLv3 like the rest of 9D Remote.

package ninelink

import (
	"encoding/json"
	"fmt"
	"net"
	"net/netip"
	"sync"

	"tailscale.com/net/netmon"
)

// Android 11+ (API 30) denies apps the netlink socket Go's net.Interfaces
// uses (golang/go#40569, tailscale/tailscale#2293), so the Java side must
// describe the interfaces. tailscale.com/net/netmon has a hook for exactly
// this: netmon.RegisterInterfaceGetter (net/netmon/state.go:821-827), consulted
// by netInterfaces() before net.Interfaces (state.go:850-868). On Android the
// monitor is the polling one (netmon_polling.go build tag "android"), which
// re-reads this list periodically, and the default route comes from
// netmon.UpdateLastKnownDefaultRouteInterface (interfaces_android.go) because
// /proc/net/route may also be unreadable.
//
// SetInterfaces description format (JSON, built by the Java side from
// java.net.NetworkInterface + ConnectivityManager LinkProperties):
//
//	{
//	  "defaultRoute": "wlan0",          // interface of the active network, "" if none
//	  "gateway": "192.168.1.1",         // IPv4 default gateway of that network, "" if unknown
//	  "interfaces": [
//	    {"name": "wlan0", "index": 30, "mtu": 1500,
//	     "up": true, "loopback": false, "pointToPoint": false,
//	     "multicast": true, "broadcast": true,
//	     "addrs": ["192.168.1.23/24", "fe80::1c2d:3eff:fe4f:5a6b/64"]}
//	  ]
//	}
//
// IPv6 link-local addresses may carry a "%scope" suffix; it is stripped.

type ifaceDesc struct {
	DefaultRoute string      `json:"defaultRoute"`
	Gateway      string      `json:"gateway"`
	Interfaces   []ifaceJSON `json:"interfaces"`
}

type ifaceJSON struct {
	Name         string   `json:"name"`
	Index        int      `json:"index"`
	MTU          int      `json:"mtu"`
	Up           bool     `json:"up"`
	Loopback     bool     `json:"loopback"`
	PointToPoint bool     `json:"pointToPoint"`
	Multicast    bool     `json:"multicast"`
	Broadcast    bool     `json:"broadcast"`
	Addrs        []string `json:"addrs"`
}

var (
	ifMu       sync.Mutex
	ifList     []netmon.Interface
	ifGetterOn bool
)

// parseInterfaces converts the JSON description to netmon.Interface values.
func parseInterfaces(desc string) (*ifaceDesc, []netmon.Interface, error) {
	var d ifaceDesc
	if err := json.Unmarshal([]byte(desc), &d); err != nil {
		return nil, nil, fmt.Errorf("interfaces JSON: %w", err)
	}
	out := make([]netmon.Interface, 0, len(d.Interfaces))
	for _, j := range d.Interfaces {
		if j.Name == "" {
			return nil, nil, fmt.Errorf("interface without name")
		}
		ni := &net.Interface{Index: j.Index, MTU: j.MTU, Name: j.Name}
		if j.Up {
			ni.Flags |= net.FlagUp | net.FlagRunning
		}
		if j.Loopback {
			ni.Flags |= net.FlagLoopback
		}
		if j.PointToPoint {
			ni.Flags |= net.FlagPointToPoint
		}
		if j.Multicast {
			ni.Flags |= net.FlagMulticast
		}
		if j.Broadcast {
			ni.Flags |= net.FlagBroadcast
		}
		addrs := make([]net.Addr, 0, len(j.Addrs)) // non-nil: netmon uses AltAddrs only when non-nil
		for _, a := range j.Addrs {
			pfx, err := netip.ParsePrefix(stripZone(a))
			if err != nil {
				return nil, nil, fmt.Errorf("interface %s: bad address %q: %w", j.Name, a, err)
			}
			addrs = append(addrs, &net.IPNet{
				IP:   pfx.Addr().AsSlice(),
				Mask: net.CIDRMask(pfx.Bits(), pfx.Addr().BitLen()),
			})
		}
		out = append(out, netmon.Interface{Interface: ni, AltAddrs: addrs})
	}
	return &d, out, nil
}

// stripZone turns "fe80::1%wlan0/64" into "fe80::1/64".
func stripZone(s string) string {
	pct := -1
	for i := 0; i < len(s); i++ {
		if s[i] == '%' {
			pct = i
		}
		if s[i] == '/' && pct >= 0 {
			return s[:pct] + s[i:]
		}
	}
	if pct >= 0 {
		return s[:pct]
	}
	return s
}

// interfacesSet reports whether SetInterfaces succeeded at least once.
func interfacesSet() bool {
	ifMu.Lock()
	defer ifMu.Unlock()
	return ifGetterOn
}

// applyInterfaces installs the list as netmon's interface source.
func applyInterfaces(d *ifaceDesc, list []netmon.Interface) {
	ifMu.Lock()
	ifList = list
	if !ifGetterOn {
		ifGetterOn = true
		netmon.RegisterInterfaceGetter(func() ([]netmon.Interface, error) {
			ifMu.Lock()
			defer ifMu.Unlock()
			return append([]netmon.Interface(nil), ifList...), nil
		})
	}
	ifMu.Unlock()
	setDefaultRoute(d.DefaultRoute, d.Gateway) // platform specific (defroute_*.go)
}
