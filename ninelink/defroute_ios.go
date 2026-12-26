// Copyright 2026 9D Mobile. Licensed under GPLv3 like the rest of 9D Remote.

//go:build ios

package ninelink

import "tailscale.com/net/netmon"

// iOS: runtime.GOOS is "ios" (Go >= 1.16) and the "darwin" constraint also
// holds, so tailscale.com builds its darwin/ios code
// (net/netmon/defaultroute_darwin.go, "darwin || ios"). defaultRoute() there
// prefers the interface name set by UpdateLastKnownDefaultRouteInterface
// (what the Tailscale iOS app feeds from NWPathMonitor) and falls back to the
// BSD routing table. There is no gateway hint on darwin.

// setDefaultRoute is used by SetInterfaces (an Android format; the iOS app
// does not call it, Go lists the interfaces itself on iOS).
func setDefaultRoute(ifName, gateway string) {
	netmon.UpdateLastKnownDefaultRouteInterface(ifName)
}

func setDefaultInterface(ifName string) {
	netmon.UpdateLastKnownDefaultRouteInterface(ifName)
}
