// Copyright 2026 9D Mobile. Licensed under GPLv3 like the rest of 9D Remote.

//go:build android

package ninelink

import "tailscale.com/net/netmon"

// setDefaultRoute feeds the Android-only hooks in
// tailscale.com/net/netmon/interfaces_android.go: defaultRoute() returns the
// last interface name set here, and likelyHomeRouterIPAndroid() prefers the
// gateway set here over /proc/net/route (used for UPnP/NAT-PMP/PCP probing).
func setDefaultRoute(ifName, gateway string) {
	netmon.UpdateLastKnownDefaultRouteInterface(ifName)
	netmon.UpdateLastKnownDefaultGateway(gateway)
}

func setDefaultInterface(ifName string) {
	netmon.UpdateLastKnownDefaultRouteInterface(ifName)
}
