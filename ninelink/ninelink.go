// Copyright 2026 9D Mobile. Licensed under GPLv3 like the rest of 9D Remote.

// Package ninelink embeds a userspace Tailscale node (tsnet, no VPN
// permission) in 9D Remote and exposes loopback proxies to a PC on the
// player's own tailnet, so Moonlight can stream over Tailscale without the
// official Tailscale app. It is bound to Java (Android AAR) and to Objective-C
// (iOS Ninelink.xcframework: NinelinkStart, NinelinkState, ...) with
// "gomobile bind"; every
// exported function only uses gomobile-compatible types (string, int, bool,
// error) and returns structured data as JSON strings.
//
// All exported functions are safe to call from any thread, but State, Self,
// Peers, PathInfo, Logout and StartProxy may block for up to a few seconds and
// must not be called on the Android/iOS UI thread.
package ninelink

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"sync"
	"time"

	"tailscale.com/envknob"
	"tailscale.com/feature/buildfeatures"
	"tailscale.com/ipn"
	"tailscale.com/ipn/ipnstate"
	"tailscale.com/logtail"
	"tailscale.com/net/tsaddr"
	"tailscale.com/tailcfg"
	"tailscale.com/tsnet"
	"tailscale.com/version"
	"tailscale.com/wgengine/netstack"
)

// State values returned by State() in addition to ipn.State strings
// (NoState, NeedsLogin, NeedsMachineAuth, Stopped, Starting, Running).
const (
	StateNotStarted   = "NotStarted"   // Start not called (or Stop called)
	StateInitializing = "Initializing" // tsnet.Server.Start still running
	StateStartFailed  = "StartFailed"  // tsnet.Server.Start returned an error (see Logs)
	StateUnknown      = "Unknown"      // LocalAPI did not answer in time
)

const (
	statusTimeout = 3 * time.Second
	pingTimeout   = 3 * time.Second
	logoutTimeout = 15 * time.Second

	// proxyStopTimeout bounds how long closing one proxy may block the caller
	// (see proxy.stopWithin).
	proxyStopTimeout = 2 * time.Second
)

var errNotPeer = errors.New("ninelink: destination is not a peer in the current tailnet map; refusing to dial")

type node struct {
	s         *tsnet.Server
	dir       string
	startDone chan struct{} // closed when s.Start returned
	startErr  error         // valid after startDone is closed

	// startFn/closeFn are s.Start/s.Close; tests replace them
	// (testHookServerFuncs) to exercise the lifecycle without a network.
	startFn func() error
	closeFn func() error
}

var (
	mu      sync.Mutex
	cur     *node
	proxies = map[netip.Addr]*proxy{}

	// closing is non-nil while a node that was removed from cur is still
	// shutting down (tsnet Close takes up to ~5 s); it is closed when that
	// shutdown has finished. Start and Logout's file deletion wait for it so
	// two tsnet.Servers never run on (or delete) the same state at once.
	// Guarded by mu.
	closing chan struct{}

	// lastDir is the stateDir of the last Start, so Logout can wipe the
	// state of a node that failed to start or was already stopped. Guarded
	// by mu.
	lastDir string

	// requireInterfaces makes Start refuse to run until SetInterfaces has
	// been called: on Android 11+ net.Interfaces is denied, and
	// netmon.New fails on its initial interfaceStateUncached
	// (net/netmon/netmon.go:399-403), so tsnet.Server.Start would always
	// end in StartFailed. Android only: on iOS (runtime.GOOS == "ios", which
	// also satisfies the "darwin" build constraint) Go lists the interfaces
	// itself (sysctl NET_RT_IFLIST, allowed in the app sandbox) and netmon
	// watches an AF_ROUTE socket (net/netmon/netmon_darwin.go), as in
	// Tailscale's own TailscaleKit for iOS apps.
	requireInterfaces = runtime.GOOS == "android"

	logs      = newLogRing(logRingLines)
	setupOnce sync.Once

	// testHookEphemeralStore, if set (tests only), replaces the on-disk state
	// with an in-memory store and makes the node ephemeral.
	testHookEphemeralStore ipn.StateStore

	// testHookServerFuncs, if set (tests only), supplies the start/close
	// functions used instead of tsnet.Server.Start/Close.
	testHookServerFuncs func(s *tsnet.Server) (start, close func() error)
)

// setupProcess applies the process-wide privacy settings once, before any
// Tailscale code runs.
//
// Log upload to log.tailscale.com is disabled three ways:
//  1. Build tag ts_omit_logtail (see README/build): buildfeatures.HasLogTail
//     is the constant false, so tsnet.Server.startLogger returns before
//     creating a logtail.Logger or the tailscaled.log.conf/filch files
//     (tsnet/tsnet.go:1136-1139). The upload code is compiled out
//     (logtail/logtail_omit.go).
//  2. envknob.SetNoLogsNoSupport() (envknob/envknob.go:498-501) sets
//     TS_NO_LOGS_NO_SUPPORT=true: logpolicy.TransportOptions.New returns a
//     no-op transport that never dials (logpolicy/logpolicy.go:925-928),
//     wgengine/netlog (network flow logs) refuses to start
//     (feature/netlog/netlog.go:76) and Hostinfo.NoLogsNoSupport is reported
//     to control.
//  3. logtail.Disable() (logtail/logtail.go:964-967) stops any Logger that
//     might still exist from buffering or uploading.
//
// The standard "log" package (which gomobile routes to logcat on Android and
// to the system log on iOS) is pointed at
// the in-memory ring so nothing Tailscale prints with log.Printf (including
// tsnet's AuthURL line when UserLogf is unset, tsnet/tsnet.go:1196, and
// netmon's Android default-route messages) reaches logcat.
func setupProcess() {
	setupOnce.Do(func() {
		log.SetOutput(logs)
		log.SetFlags(0)
		envknob.SetNoLogsNoSupport()
		logtail.Disable()
	})
}

// Start creates the embedded node with its state in stateDir (must be the
// app's private storage, e.g. Context.getFilesDir()/ninelink) and hostname
// shown in the Tailscale admin console. It returns immediately; the node
// starts in the background. If the stored state has no valid login, tsnet
// itself requests an interactive login (tsnet/tsnet.go:1044-1049) and
// AuthURL() becomes non-empty once control answers. Do not call Start just to
// read state of a logged-out node: it always kicks off a login.
//
// Calling Start again with the same stateDir while the node is initializing
// or started is a no-op. If the previous start failed (StartFailed), that node
// is closed and a new one is started. If a node is still shutting down after
// Stop/Logout, Start first waits for that (up to ~5 s), so it can block
// briefly. On Android it fails until SetInterfaces has been called.
func Start(stateDir, hostname string) error {
	setupProcess()
	if stateDir == "" || !filepath.IsAbs(stateDir) {
		return errors.New("ninelink: stateDir must be an absolute path")
	}
	if requireInterfaces && !interfacesSet() {
		return errors.New("ninelink: call SetInterfaces before Start (Android blocks the interface list)")
	}
	mu.Lock()
	defer mu.Unlock()
	for {
		if c := closing; c != nil {
			mu.Unlock()
			<-c
			mu.Lock()
			continue
		}
		n := cur
		if n == nil {
			break
		}
		if n.dir != stateDir {
			return errors.New("ninelink: already started with another stateDir; call Stop first")
		}
		if !n.failed() {
			return nil // initializing or started
		}
		// The previous start failed; a tsnet.Server cannot be restarted
		// (Start caches its error), so close it and build a new one.
		mu.Unlock()
		stopNode(n)
		mu.Lock()
	}
	if err := os.MkdirAll(stateDir, 0o700); err != nil {
		return fmt.Errorf("ninelink: %w", err)
	}
	lastDir = stateDir
	s := &tsnet.Server{
		Dir:      stateDir,
		Hostname: hostname,
		// Both loggers go to the in-memory ring only (redacted). If UserLogf
		// were nil, tsnet would log.Printf the AuthURL every 5 s.
		Logf:     logs.logf("ts: "),
		UserLogf: logs.logf("tsnet: "),
	}
	if testHookEphemeralStore != nil { // live tests only: keep keys off disk
		s.Store, s.Ephemeral = testHookEphemeralStore, true
	}
	n := &node{s: s, dir: stateDir, startDone: make(chan struct{}), startFn: s.Start, closeFn: s.Close}
	if testHookServerFuncs != nil {
		n.startFn, n.closeFn = testHookServerFuncs(s)
	}
	cur = n
	go func() {
		err := n.startFn()
		if err != nil {
			logs.add("ninelink: ", "start failed: "+err.Error())
		}
		n.startErr = err
		close(n.startDone)
	}()
	return nil
}

// Stop closes all proxies and shuts the node down. The login state stays in
// stateDir, so a later Start resumes without a new login. When Stop returns,
// no node is running (it also waits for a shutdown started by another call).
func Stop() {
	mu.Lock()
	n := cur
	mu.Unlock()
	if n == nil || !stopNode(n) {
		waitClosing()
	}
}

// stopNode stops n if it is still the current node: proxies are closed, cur
// is cleared and closing is set until n has shut down, so nothing can start
// on the same state meanwhile. It returns false (and does nothing) if n is no
// longer current.
func stopNode(n *node) bool {
	mu.Lock()
	if cur != n {
		mu.Unlock()
		return false
	}
	stopProxiesLocked()
	cur = nil
	done := make(chan struct{})
	closing = done
	mu.Unlock()

	n.close()

	mu.Lock()
	if closing == done {
		closing = nil
	}
	mu.Unlock()
	close(done)
	return true
}

// waitClosing waits until no node is shutting down.
func waitClosing() {
	mu.Lock()
	for closing != nil {
		c := closing
		mu.Unlock()
		<-c
		mu.Lock()
	}
	mu.Unlock()
}

func (n *node) close() {
	<-n.startDone // tsnet: Close must not run before or concurrently with Start
	n.closeFn()
}

// failed reports whether n's start finished with an error.
func (n *node) failed() bool {
	select {
	case <-n.startDone:
		return n.startErr != nil
	default:
		return false
	}
}

// running returns the current node if tsnet.Server.Start finished without
// error, else nil.
func running() *node {
	mu.Lock()
	n := cur
	mu.Unlock()
	if n == nil {
		return nil
	}
	select {
	case <-n.startDone:
	default:
		return nil
	}
	if n.startErr != nil {
		return nil
	}
	return n
}

func (n *node) status(withPeers bool) (*ipnstate.Status, error) {
	lc, err := n.s.LocalClient() // Start already returned, so this does not block
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), statusTimeout)
	defer cancel()
	if withPeers {
		return lc.Status(ctx)
	}
	return lc.StatusWithoutPeers(ctx)
}

// State returns the backend state: one of the ipn.State strings (NoState,
// NeedsLogin, NeedsMachineAuth, Stopped, Starting, Running) or NotStarted,
// Initializing, StartFailed, Unknown.
func State() string {
	mu.Lock()
	n := cur
	mu.Unlock()
	if n == nil {
		return StateNotStarted
	}
	select {
	case <-n.startDone:
	default:
		return StateInitializing
	}
	if n.startErr != nil {
		return StateStartFailed
	}
	st, err := n.status(false)
	if err != nil {
		return StateUnknown
	}
	return st.BackendState
}

// AuthURL returns the interactive login URL while the state is NeedsLogin,
// otherwise "". Whoever opens it first adds this node to their tailnet, so
// the caller must never log or persist it. It may be shown (text or QR code,
// so the login can be finished on another device) only on the app's own
// login screen, only while NeedsLogin, and only where screen capture cannot
// see it: Android sets FLAG_SECURE; iOS hides it from the app-switcher
// snapshot and while the screen is recorded, mirrored or AirPlayed.
func AuthURL() string {
	n := running()
	if n == nil {
		return ""
	}
	st, err := n.status(false)
	if err != nil || st.BackendState != ipn.NeedsLogin.String() {
		return ""
	}
	return st.AuthURL
}

type selfJSON struct {
	LoginName   string   `json:"loginName"`
	DisplayName string   `json:"displayName"`
	Tailnet     string   `json:"tailnet"`
	IPs         []string `json:"ips"`
	UserID      int64    `json:"userID"`
	HostName    string   `json:"hostName"`
	DNSName     string   `json:"dnsName"`
	KeyExpiry   string   `json:"keyExpiry,omitempty"` // RFC 3339, empty if none
}

// Self returns JSON {loginName, displayName, tailnet, ips[], userID, hostName,
// dnsName, keyExpiry} for this node, or "{}" if not logged in.
func Self() string {
	n := running()
	if n == nil {
		return "{}"
	}
	st, err := n.status(false)
	if err != nil || st.Self == nil || st.Self.UserID == 0 {
		return "{}"
	}
	j := selfJSON{
		UserID:   int64(st.Self.UserID),
		IPs:      ipStrings(st.TailscaleIPs),
		HostName: st.Self.HostName,
		DNSName:  st.Self.DNSName,
	}
	if u, ok := st.User[st.Self.UserID]; ok {
		j.LoginName, j.DisplayName = u.LoginName, u.DisplayName
	}
	if st.CurrentTailnet != nil {
		j.Tailnet = st.CurrentTailnet.Name
	}
	if st.Self.KeyExpiry != nil {
		j.KeyExpiry = st.Self.KeyExpiry.UTC().Format(time.RFC3339)
	}
	return mustJSON(j)
}

type peerJSON struct {
	ID        string   `json:"id"` // stable node ID: survives a new IP address or name
	HostName  string   `json:"hostName"`
	DNSName   string   `json:"dnsName"`
	IPs       []string `json:"ips"`
	Online    bool     `json:"online"`
	OS        string   `json:"os"`
	UserID    int64    `json:"userID"`
	LoginName string   `json:"loginName"`
	Sharee    bool     `json:"sharee,omitempty"`    // node of a user this tailnet shares to
	Expired   bool     `json:"expired,omitempty"`   // node key expired
	KeyExpiry string   `json:"keyExpiry,omitempty"` // RFC 3339
}

// Peers returns a JSON array of peers in the current netmap:
// [{id, hostName, dnsName, ips[], online, os, userID, loginName, sharee,
// expired, keyExpiry}]. Empty array if not running.
func Peers() string {
	n := running()
	if n == nil {
		return "[]"
	}
	st, err := n.status(true)
	if err != nil {
		return "[]"
	}
	out := make([]peerJSON, 0, len(st.Peer))
	for _, k := range st.Peers() {
		p := st.Peer[k]
		j := peerJSON{
			ID: string(p.ID), HostName: p.HostName, DNSName: p.DNSName, IPs: ipStrings(p.TailscaleIPs),
			Online: p.Online, OS: p.OS, UserID: int64(p.UserID),
			Sharee: p.ShareeNode, Expired: p.Expired,
		}
		if u, ok := st.User[p.UserID]; ok {
			j.LoginName = u.LoginName
		}
		if p.KeyExpiry != nil {
			j.KeyExpiry = p.KeyExpiry.UTC().Format(time.RFC3339)
		}
		out = append(out, j)
	}
	return mustJSON(out)
}

// Logout logs the node out of the tailnet (control deletes or expires the
// node key), stops it and removes the tsnet state files (tailscaled.*) from
// stateDir so the next Start begins a fresh login. Only files tsnet creates
// are removed, never stateDir itself.
//
// If the node is not started (NotStarted, Initializing, StartFailed, e.g. a
// corrupt state file or no network), Logout cannot reach control: it stops
// the node, still deletes the local state files of the last Start's stateDir
// and returns an error saying the device must be removed in the Tailscale
// admin console. It never stops or wipes a node that another call started
// meanwhile.
func Logout() error {
	var logoutErr error
	n := running()
	if n != nil {
		lc, err := n.s.LocalClient()
		if err == nil {
			ctx, cancel := context.WithTimeout(context.Background(), logoutTimeout)
			logoutErr = lc.Logout(ctx)
			cancel()
		} else {
			logoutErr = err
		}
	} else {
		logoutErr = errors.New("ninelink: node was not running, so control was not told; " +
			"local login state removed (remove the device in the Tailscale admin console)")
		mu.Lock()
		n = cur
		mu.Unlock()
	}
	var dir string
	if n != nil {
		dir = n.dir
		stopNode(n) // only n; a no-op if it was already stopped or replaced
	}
	if err := wipeState(dir); err != nil {
		return err
	}
	return logoutErr
}

// wipeState deletes the tsnet state files (tailscaled*) in dir (or in the
// last Start's stateDir if dir is ""). It waits for any shutdown in progress
// and deletes under mu, so Start cannot create a node on dir meanwhile; it
// refuses if a node is (again) using dir.
func wipeState(dir string) error {
	mu.Lock()
	defer mu.Unlock()
	for closing != nil {
		c := closing
		mu.Unlock()
		<-c
		mu.Lock()
	}
	if dir == "" {
		dir = lastDir
	}
	if dir == "" {
		return errors.New("ninelink: not started")
	}
	if cur != nil && cur.dir == dir {
		return errors.New("ninelink: a node was started again on this state meanwhile; not deleting it")
	}
	matches, _ := filepath.Glob(filepath.Join(dir, "tailscaled*"))
	for _, m := range matches {
		os.RemoveAll(m)
	}
	return nil
}

// SetInterfaces gives Tailscale the device's network interfaces (Android 11+
// blocks netlink, so Go cannot list them itself). Format: see ifaces.go.
// Call it before Start and again on every ConnectivityManager change, then
// call Rebind.
func SetInterfaces(desc string) error {
	setupProcess()
	d, list, err := parseInterfaces(desc)
	if err != nil {
		return err
	}
	applyInterfaces(d, list)
	return nil
}

// Rebind tells the node the network changed (Wi-Fi <-> mobile, new IP): it
// injects a link-change event into the node's netmon.Monitor
// (net/netmon/netmon.go:552 InjectEvent), the same thing the Tailscale
// Android app does after updating the default route interface
// (net/netmon/interfaces_android.go UpdateLastKnownDefaultRouteInterface doc).
// netmon then compares the new interface state with the old one: only a real
// change (default interface, interface IPs, protocols, PAC; netmon.go
// NewChangeDelta RebindLikelyRequired) makes the engine rebind magicsock's
// UDP sockets (wgengine/userspace.go linkChange); an unchanged network only
// re-STUNs. Use it for network changes; use ForceRebind when the sockets
// themselves may be dead (return to the foreground on iOS).
func Rebind() {
	n := running()
	if n == nil {
		return
	}
	if sys := n.s.Sys(); sys != nil {
		if nm, ok := sys.NetMon.GetOK(); ok && nm != nil {
			nm.InjectEvent()
		}
	}
}

// ForceRebind closes and re-binds magicsock's UDP sockets (same local port),
// resets the peers' preferred paths, re-STUNs and then injects a netmon event
// like Rebind. Call it when the app returns to the foreground on iOS: while
// suspended, iOS may reclaim the sockets even though the network did not
// change, and netmon never reports that as a change (time jumps are not
// tracked on ios/android, netmon.go shouldMonitorTimeJump), so Rebind alone
// would only re-STUN on possibly dead sockets.
func ForceRebind() {
	n := running()
	if n == nil {
		return
	}
	sys := n.s.Sys()
	if sys == nil {
		return
	}
	if ms, ok := sys.MagicSock.GetOK(); ok && ms != nil {
		ms.Rebind() // logs and returns on failure; ReSTUN is a no-op once closed
		ms.ReSTUN("ninelink-foreground")
	}
	if nm, ok := sys.NetMon.GetOK(); ok && nm != nil {
		nm.InjectEvent()
	}
}

// isPeer reports whether ip belongs to a peer in the current netmap while the
// backend is Running.
func (n *node) isPeer(ip netip.Addr) (*ipnstate.PeerStatus, bool) {
	st, err := n.status(true)
	if err != nil || st.BackendState != ipn.Running.String() {
		return nil, false
	}
	for _, p := range st.Peer {
		for _, a := range p.TailscaleIPs {
			if a == ip {
				return p, true
			}
		}
	}
	return nil, false
}

// dialPeer is the proxy's only way out. It never uses tsnet.Server.Dial:
// that goes through tsdial.Dialer.UserDial, which for an IP that is not a
// netmap peer (UseNetstackForIP false, tsnet/tsnet.go:967-971) falls back to
// the system dialer / net.Dialer (net/tsdial/tsdial.go:645-675), i.e. the
// real mobile network, where 100.64.0.0/10 is carrier-grade NAT space.
// Instead it (1) requires a Tailscale address, (2) requires the address to be
// a peer in the current netmap and (3) dials only through the userspace
// netstack (wgengine/netstack DialContext{TCP,UDP}WithBind, the same calls
// tsnet uses for peers, tsnet/tsnet.go:972-995), which can only emit packets
// into WireGuard and never onto the host network.
func (n *node) dialPeer(ctx context.Context, network string, dst netip.AddrPort) (net.Conn, error) {
	if !tsaddr.IsTailscaleIP(dst.Addr()) {
		return nil, errNotPeer
	}
	if _, ok := n.isPeer(dst.Addr()); !ok {
		return nil, errNotPeer
	}
	sys := n.s.Sys()
	if sys == nil {
		return nil, errors.New("ninelink: node not initialized")
	}
	nsi, ok := sys.Netstack.GetOK()
	if !ok {
		return nil, errors.New("ninelink: netstack not available")
	}
	ns, ok := nsi.(*netstack.Impl)
	if !ok {
		return nil, errors.New("ninelink: unexpected netstack type")
	}
	v4, v6 := n.s.TailscaleIPs()
	src := v4
	if dst.Addr().Is6() {
		src = v6
	}
	if !src.IsValid() {
		return nil, errors.New("ninelink: no local Tailscale address for this family")
	}
	switch network {
	case "tcp":
		c, err := ns.DialContextTCPWithBind(ctx, src, dst)
		if err != nil { // avoid returning a typed nil *gonet.TCPConn
			return nil, err
		}
		return c, nil
	case "udp":
		c, err := ns.DialContextUDPWithBind(ctx, src, dst)
		if err != nil {
			return nil, err
		}
		return c, nil
	}
	return nil, fmt.Errorf("ninelink: unsupported network %q", network)
}

// StartProxy listens on listenIP (must be loopback, e.g. 127.0.0.1 or
// 127.77.0.N) and forwards Sunshine's stream ports to peerIP through the
// embedded node: TCP basePort-5 (HTTPS), basePort (HTTP), basePort+21 (RTSP)
// and UDP basePort+9/+10/+11 (video, control, audio). basePort+1 (Sunshine
// web UI) and the microphone port are never forwarded. All listeners open or
// none (fail closed). A proxy already on listenIP is replaced. peerIP must be
// a peer in the current netmap now and is re-checked on every new TCP
// connection and every new UDP source.
func StartProxy(listenIP, peerIP string, basePort int) error {
	lip, err := netip.ParseAddr(listenIP)
	if err != nil {
		return fmt.Errorf("ninelink: listenIP: %w", err)
	}
	pip, err := netip.ParseAddr(peerIP)
	if err != nil {
		return fmt.Errorf("ninelink: peerIP: %w", err)
	}
	lip, pip = lip.Unmap(), pip.Unmap()
	if !tsaddr.IsTailscaleIP(pip) {
		return errNotPeer
	}
	n := running()
	if n == nil {
		return errors.New("ninelink: not running")
	}
	if _, ok := n.isPeer(pip); !ok {
		return errNotPeer
	}
	mu.Lock()
	defer mu.Unlock()
	if cur != n {
		return errors.New("ninelink: node stopped")
	}
	if old := proxies[lip]; old != nil {
		old.stopWithin(proxyStopTimeout)
		delete(proxies, lip)
	}
	p, err := startProxy(lip, pip, basePort, n.dialPeer, logs.logf("proxy: "))
	if err != nil {
		return fmt.Errorf("ninelink: %w", err)
	}
	proxies[lip] = p
	return nil
}

// StopProxy closes every proxy listener and connection.
func StopProxy() {
	mu.Lock()
	stopProxiesLocked()
	mu.Unlock()
}

func stopProxiesLocked() {
	for k, p := range proxies {
		p.stopWithin(proxyStopTimeout)
		delete(proxies, k)
	}
}

// ProxyAlive reports whether at least one proxy is open and none of its
// listening sockets has died (closed or failing while not stopped, e.g.
// reclaimed by iOS while the app was suspended).
func ProxyAlive() bool {
	mu.Lock()
	defer mu.Unlock()
	if len(proxies) == 0 {
		return false
	}
	for _, p := range proxies {
		if !p.alive() {
			return false
		}
	}
	return true
}

// RestartProxies closes every open proxy and opens it again on the same
// listen address, peer and base port (each peer is checked again, as in
// StartProxy). Open TCP connections and UDP flows through them are cut.
//
// iOS: call it when the app returns to the foreground. The system may have
// reclaimed the listening sockets while the app was suspended and such a
// socket cannot be detected reliably (it may still look open), while the
// stream itself is always ended when 9D Remote goes to the background.
// A proxy that cannot be reopened is dropped and its error returned.
func RestartProxies() error {
	if running() == nil {
		return errors.New("ninelink: not running")
	}
	type spec struct {
		listen, peer netip.Addr
		base         int
	}
	mu.Lock()
	specs := make([]spec, 0, len(proxies))
	olds := make([]*proxy, 0, len(proxies))
	for k, p := range proxies {
		specs = append(specs, spec{k, p.peerIP, p.basePort})
		olds = append(olds, p)
		delete(proxies, k)
	}
	mu.Unlock()
	if len(specs) == 0 {
		return errors.New("ninelink: no proxy to restart")
	}
	for _, p := range olds {
		p.stopWithin(proxyStopTimeout)
	}
	var errs []error
	for _, s := range specs {
		if err := StartProxy(s.listen.String(), s.peer.String(), s.base); err != nil {
			errs = append(errs, err)
		}
	}
	if len(errs) == 0 {
		logs.add("ninelink: ", fmt.Sprintf("restarted %d proxy(ies)", len(specs)))
	}
	return errors.Join(errs...)
}

// SetDefaultInterface tells netmon which interface currently carries the
// default route (iOS: from NWPathMonitor, e.g. "en0" or "pdp_ip0"), the same
// hint the Tailscale iOS app gives (net/netmon/defaultroute_darwin.go
// UpdateLastKnownDefaultRouteInterface). Without it netmon reads the BSD
// routing table. "" is ignored. A no-op off iOS/Android. Call Rebind after a
// change.
func SetDefaultInterface(ifName string) {
	setupProcess()
	setDefaultInterface(ifName)
}

type pathJSON struct {
	Direct     bool    `json:"direct"`
	Endpoint   string  `json:"endpoint,omitempty"`   // ip:port when direct
	DERPRegion string  `json:"derpRegion,omitempty"` // region code when relayed
	LatencyMs  float64 `json:"latencyMs"`            // -1 if the ping failed
	Error      string  `json:"error,omitempty"`
}

// PathInfo pings peerIP with a disco ping (magicsock level, no packets to the
// PC's services) and reports whether the path is direct or via DERP, with the
// round-trip time. It returns within ~3 s; on timeout it falls back to the
// peer's last known path from the status (latencyMs = -1).
func PathInfo(peerIP string) string {
	ip, err := netip.ParseAddr(peerIP)
	if err != nil {
		return mustJSON(pathJSON{LatencyMs: -1, Error: "bad ip"})
	}
	ip = ip.Unmap()
	n := running()
	if n == nil {
		return mustJSON(pathJSON{LatencyMs: -1, Error: "not running"})
	}
	ps, ok := n.isPeer(ip)
	if !ok {
		return mustJSON(pathJSON{LatencyMs: -1, Error: "not a peer"})
	}
	lc, err := n.s.LocalClient()
	if err != nil {
		return mustJSON(pathJSON{LatencyMs: -1, Error: "no local client"})
	}
	ctx, cancel := context.WithTimeout(context.Background(), pingTimeout)
	defer cancel()
	res, err := lc.Ping(ctx, ip, tailcfg.PingDisco)
	if err == nil && res.Err == "" {
		return mustJSON(pathJSON{
			Direct:     res.Endpoint != "",
			Endpoint:   res.Endpoint,
			DERPRegion: res.DERPRegionCode,
			LatencyMs:  res.LatencySeconds * 1000,
		})
	}
	j := pathJSON{LatencyMs: -1, Error: "ping failed"}
	if err == nil {
		j.Error = redact(res.Err)
	} else if ctx.Err() != nil {
		j.Error = "ping timeout"
	}
	// Last known path from the status snapshot.
	j.Direct = ps.CurAddr != ""
	j.Endpoint = ps.CurAddr
	j.DERPRegion = ps.Relay
	return mustJSON(j)
}

// Logs returns the in-memory log ring (URLs, keys and long tokens redacted).
// It is never written anywhere by this package.
func Logs() string { return logs.String() }

type buildInfoJSON struct {
	TailscaleVersion  string `json:"tailscaleVersion"`
	LogTailCompiledIn bool   `json:"logtailCompiledIn"` // must be false (ts_omit_logtail)
	NoLogsNoSupport   bool   `json:"noLogsNoSupport"`   // true after Start/SetInterfaces
}

// BuildInfo returns JSON {tailscaleVersion, logtailCompiledIn,
// noLogsNoSupport} so the app (and tests) can assert that log upload is
// compiled out.
func BuildInfo() string {
	return mustJSON(buildInfoJSON{
		TailscaleVersion:  version.Long(),
		LogTailCompiledIn: buildfeatures.HasLogTail,
		NoLogsNoSupport:   envknob.NoLogsNoSupport(),
	})
}

func ipStrings(ips []netip.Addr) []string {
	out := make([]string, 0, len(ips))
	for _, ip := range ips {
		out = append(out, ip.String())
	}
	sort.Strings(out)
	return out
}

func mustJSON(v any) string {
	b, err := json.Marshal(v)
	if err != nil {
		return "{}"
	}
	return string(b)
}
