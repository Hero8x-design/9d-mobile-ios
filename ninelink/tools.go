//go:build tools

package ninelink

// Keeps golang.org/x/mobile/bind in go.mod/go.sum so "gomobile bind" can
// generate its glue without "go get" at build time.
import _ "golang.org/x/mobile/bind"
