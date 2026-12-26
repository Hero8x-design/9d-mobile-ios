// Copyright 2026 9D Mobile. Licensed under GPLv3 like the rest of 9D Remote.

package ninelink

import (
	"fmt"
	"regexp"
	"strings"
	"sync"
	"time"
)

// logRing is an in-memory ring buffer of log lines. Nothing written here ever
// reaches logcat or disk: tsnet's Logf/UserLogf and the process-wide "log"
// package output are all pointed at it (see setupProcess).
//
// Why this matters: tsnet.Server.logf falls back to log.Printf when UserLogf
// is nil (tsnet/tsnet.go:1188-1197) and printAuthURLLoop prints the login URL
// through it every 5 s (tsnet/tsnet.go:1201-1237). gomobile redirects the
// "log" package and fd 1/2 to logcat (golang.org/x/mobile/internal/mobileinit/
// mobileinit_android.go init()), so without this the AuthURL would be readable
// by anyone with "adb logcat". On iOS gomobile sends the "log" package and
// fd 1/2 to the system log (mobileinit_ios.go, os_log/NSLog), readable with
// Console.app on a connected Mac, so the same redirection applies.
type logRing struct {
	mu    sync.Mutex
	lines []string
	next  int
	full  bool
}

const (
	logRingLines   = 500
	logLineMaxLen  = 400
	redactedURL    = "[url]"
	redactedSecret = "[redacted]"
)

func newLogRing(n int) *logRing { return &logRing{lines: make([]string, n)} }

var (
	// Any URL: login/AuthURLs (https://login.tailscale.com/a/<secret>) are the
	// sensitive ones, but there is no reason to keep any URL in a ring that the
	// app may let the player share.
	reURL = regexp.MustCompile(`(?i)\b[a-z][a-z0-9+.-]*://[^\s"'<>]+`)
	// Key material and auth keys in Tailscale's text encodings.
	reKey = regexp.MustCompile(`(?i)\b(privkey|nodekey|mkey|discokey|nlpriv|nlpub|tlpriv|tskey(-[a-z]+)?)[:-][0-9a-z_-]{6,}`)
	// Long hex/base64-ish blobs (tokens, private IDs).
	reBlob = regexp.MustCompile(`\b[0-9A-Za-z_+/=-]{48,}\b`)
)

// redact removes URLs, keys and long opaque tokens from s.
func redact(s string) string {
	s = reURL.ReplaceAllString(s, redactedURL)
	s = reKey.ReplaceAllStringFunc(s, func(m string) string {
		if i := strings.IndexAny(m, ":-"); i > 0 {
			return m[:i] + ":" + redactedSecret
		}
		return redactedSecret
	})
	s = reBlob.ReplaceAllString(s, redactedSecret)
	return s
}

func (r *logRing) add(prefix, line string) {
	line = strings.TrimRight(line, "\r\n")
	line = redact(line)
	if len(line) > logLineMaxLen {
		line = line[:logLineMaxLen] + "…"
	}
	line = time.Now().Format("15:04:05.000 ") + prefix + line
	r.mu.Lock()
	r.lines[r.next] = line
	r.next++
	if r.next == len(r.lines) {
		r.next = 0
		r.full = true
	}
	r.mu.Unlock()
}

func (r *logRing) logf(prefix string) func(format string, args ...any) {
	return func(format string, args ...any) { r.add(prefix, fmt.Sprintf(format, args...)) }
}

// Write lets the ring be used as the output of the standard "log" package.
func (r *logRing) Write(p []byte) (int, error) {
	for _, l := range strings.Split(strings.TrimRight(string(p), "\n"), "\n") {
		r.add("log: ", l)
	}
	return len(p), nil
}

// String returns the buffered lines, oldest first, newline separated.
func (r *logRing) String() string {
	r.mu.Lock()
	defer r.mu.Unlock()
	var b strings.Builder
	emit := func(ls []string) {
		for _, l := range ls {
			if l != "" {
				b.WriteString(l)
				b.WriteByte('\n')
			}
		}
	}
	if r.full {
		emit(r.lines[r.next:])
	}
	emit(r.lines[:r.next])
	return b.String()
}
