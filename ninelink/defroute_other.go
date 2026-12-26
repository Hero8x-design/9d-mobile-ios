// Copyright 2026 9D Mobile. Licensed under GPLv3 like the rest of 9D Remote.

//go:build !android && !ios

package ninelink

// setDefaultRoute is a no-op off Android/iOS (host tests); other platforms
// find the default route themselves.
func setDefaultRoute(ifName, gateway string) {}

func setDefaultInterface(ifName string) {}
