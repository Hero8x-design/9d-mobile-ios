// Copyright 2026 9D Mobile. Licensed under GPLv3 like the rest of 9D Remote.

package ninelink

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
)

// This file has no Tailscale dependency so it can be unit-tested on the host
// with loopback sockets (proxy_test.go). The Tailscale side is injected as a
// dialFunc (see dialPeer in ninelink.go).

// dialFunc opens a connection to dst ("tcp" or "udp"). The production
// implementation refuses anything that is not a peer in the current netmap and
// only ever dials through the userspace netstack.
type dialFunc func(ctx context.Context, network string, dst netip.AddrPort) (net.Conn, error)

// Sunshine port layout relative to the HTTP base port p (Sunshine's
// net::map_port offsets: HTTPS = p-5, HTTP = p, web UI = p+1, video = p+9,
// control = p+10, audio = p+11, mic = p+13, RTSP = p+21; matches the
// moonlight-common-c defaults 47984/47989/48010/47998-48000 for p = 47989).
// The web UI (p+1) and the mic port are deliberately never proxied.
var (
	tcpPortOffsets = []int{-5, 0, 21}
	udpPortOffsets = []int{9, 10, 11}
)

const (
	tcpDialTimeout   = 10 * time.Second
	udpDialTimeout   = 5 * time.Second
	udpIdleTimeout   = 60 * time.Second
	udpJanitorPeriod = 5 * time.Second
	udpMaxFlows      = 32   // per port; Moonlight uses 1 per port
	udpBufSize       = 2048 // > Moonlight's 1024+headers video packets and any 1500 MTU datagram

	// maxLoopErrors consecutive non-transient errors on one listening socket
	// mark the proxy dead and end that loop (instead of retrying forever). On
	// iOS the system can reclaim ("defunct") listening sockets while the app
	// is suspended; afterwards every accept/read fails. The app then calls
	// RestartProxies (iOS: on every return to the foreground).
	maxLoopErrors = 50
)

// udpIdle is the NAT entry idle timeout (a variable so tests can shorten it).
var udpIdle = udpIdleTimeout

// portsFor returns the TCP and UDP ports for base, or an error if any would be
// out of range.
func portsFor(base int) (tcp, udp []uint16, err error) {
	if base-5 < 1 || base+21 > 65535 {
		return nil, nil, fmt.Errorf("basePort %d out of range", base)
	}
	for _, o := range tcpPortOffsets {
		tcp = append(tcp, uint16(base+o))
	}
	for _, o := range udpPortOffsets {
		udp = append(udp, uint16(base+o))
	}
	return tcp, udp, nil
}

// proxy forwards a fixed set of TCP and UDP ports from a loopback address to
// one remote IP.
type proxy struct {
	listenIP netip.Addr
	peerIP   netip.Addr
	basePort int
	dial     dialFunc
	logf     func(string, ...any)
	idle     time.Duration

	ctx    context.Context
	cancel context.CancelFunc
	wg     sync.WaitGroup

	// dead is set when a listener loop ended by itself (its socket was closed
	// or kept failing while the proxy was not stopped).
	dead atomic.Bool

	mu    sync.Mutex
	tcpLn []net.Listener
	udp   []*udpRelay
	conns map[net.Conn]struct{} // open TCP conns (both sides) so Stop can cut them
}

// startProxy opens every listener or none (fail closed).
func startProxy(listenIP, peerIP netip.Addr, basePort int, dial dialFunc, logf func(string, ...any)) (*proxy, error) {
	if !listenIP.IsLoopback() {
		return nil, fmt.Errorf("listen address %v is not loopback", listenIP)
	}
	tcpPorts, udpPorts, err := portsFor(basePort)
	if err != nil {
		return nil, err
	}
	if logf == nil {
		logf = func(string, ...any) {}
	}
	ctx, cancel := context.WithCancel(context.Background())
	p := &proxy{
		listenIP: listenIP, peerIP: peerIP, basePort: basePort, dial: dial, logf: logf, idle: udpIdle,
		ctx: ctx, cancel: cancel, conns: map[net.Conn]struct{}{},
	}
	for _, port := range tcpPorts {
		ln, err := net.Listen("tcp", netip.AddrPortFrom(listenIP, port).String())
		if err != nil {
			p.Stop()
			return nil, fmt.Errorf("listen tcp %v:%d: %w", listenIP, port, err)
		}
		p.tcpLn = append(p.tcpLn, ln)
	}
	for _, port := range udpPorts {
		pc, err := net.ListenUDP("udp", net.UDPAddrFromAddrPort(netip.AddrPortFrom(listenIP, port)))
		if err != nil {
			p.Stop()
			return nil, fmt.Errorf("listen udp %v:%d: %w", listenIP, port, err)
		}
		p.udp = append(p.udp, &udpRelay{p: p, pc: pc, dst: netip.AddrPortFrom(peerIP, port), flows: map[netip.AddrPort]*udpFlow{}})
	}
	for i, ln := range p.tcpLn {
		dst := netip.AddrPortFrom(peerIP, tcpPorts[i])
		p.wg.Add(1)
		go p.acceptLoop(ln, dst)
	}
	for _, r := range p.udp {
		p.wg.Add(2)
		go r.readLoop()
		go r.janitor()
	}
	return p, nil
}

// Stop closes all listeners and connections and waits for goroutines to exit.
func (p *proxy) Stop() {
	p.cancel()
	p.mu.Lock()
	for _, ln := range p.tcpLn {
		ln.Close()
	}
	for _, r := range p.udp {
		r.pc.Close()
		r.closeAll()
	}
	for c := range p.conns {
		c.Close()
	}
	p.mu.Unlock()
	p.wg.Wait()
}

// stopWithin runs Stop but gives up waiting after d (the goroutines are then
// left to finish on their own). Closing a socket the OS has already reclaimed
// may block in Go's poller until the loop using it returns, so the app must
// never hang on it.
func (p *proxy) stopWithin(d time.Duration) bool {
	done := make(chan struct{})
	go func() {
		p.Stop()
		close(done)
	}()
	select {
	case <-done:
		return true
	case <-time.After(d):
		p.logf("proxy: stop did not finish within %v; continuing", d)
		return false
	}
}

// alive reports whether the proxy was not stopped and every listener loop is
// still running.
func (p *proxy) alive() bool { return p.ctx.Err() == nil && !p.dead.Load() }

// markDead records that a listener loop ended while the proxy was running.
func (p *proxy) markDead(why string) {
	if p.dead.CompareAndSwap(false, true) {
		p.logf("proxy: %s; the tunnel must be restarted", why)
	}
}

func (p *proxy) track(c net.Conn) bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.ctx.Err() != nil {
		return false
	}
	p.conns[c] = struct{}{}
	return true
}

func (p *proxy) untrack(c net.Conn) {
	p.mu.Lock()
	delete(p.conns, c)
	p.mu.Unlock()
}

// ---- TCP ----

func (p *proxy) acceptLoop(ln net.Listener, dst netip.AddrPort) {
	defer p.wg.Done()
	errs := 0
	for {
		c, err := ln.Accept()
		if err != nil {
			if p.ctx.Err() != nil {
				return
			}
			errs++
			if errors.Is(err, net.ErrClosed) || errs >= maxLoopErrors {
				// Closed under us or permanently broken (iOS reclaimed it)
				p.markDead(fmt.Sprintf("tcp %d listener ended: %v", dst.Port(), err))
				return
			}
			// Temporary accept errors (EMFILE etc.): back off a little.
			p.logf("proxy: accept %v: %v", dst.Port(), err)
			select {
			case <-time.After(100 * time.Millisecond):
			case <-p.ctx.Done():
				return
			}
			continue
		}
		errs = 0
		p.wg.Add(1)
		go p.handleTCP(c, dst)
	}
}

func (p *proxy) handleTCP(local net.Conn, dst netip.AddrPort) {
	defer p.wg.Done()
	if !p.track(local) {
		local.Close()
		return
	}
	defer p.untrack(local)
	defer local.Close()

	ctx, cancel := context.WithTimeout(p.ctx, tcpDialTimeout)
	remote, err := p.dial(ctx, "tcp", dst)
	cancel()
	if err != nil {
		p.logf("proxy: tcp dial port %d: %v", dst.Port(), err)
		return
	}
	if !p.track(remote) {
		remote.Close()
		return
	}
	defer p.untrack(remote)
	defer remote.Close()

	done := make(chan struct{}, 2)
	pipe := func(dst, src net.Conn) {
		io.Copy(dst, src)
		// Propagate half-close so request/response protocols (HTTP, RTSP)
		// see EOF; fall back to a full close.
		if cw, ok := dst.(interface{ CloseWrite() error }); ok {
			cw.CloseWrite()
		} else {
			dst.Close()
		}
		done <- struct{}{}
	}
	go pipe(remote, local)
	go pipe(local, remote)
	<-done
	// Give the other direction a moment to drain after a half-close, then
	// tear both down (the deferred Closes unblock the remaining copy).
	select {
	case <-done:
	case <-time.After(30 * time.Second):
	case <-p.ctx.Done():
	}
}

// ---- UDP ----

// udpRelay serves one UDP port. Every distinct local source address gets its
// own upstream "connection" (a NAT table), so a restarted stream with a new
// source port works immediately and another app cannot hijack the replies of
// an existing flow.
type udpRelay struct {
	p   *proxy
	pc  *net.UDPConn
	dst netip.AddrPort

	mu    sync.Mutex
	flows map[netip.AddrPort]*udpFlow
}

type udpFlow struct {
	src      netip.AddrPort
	up       net.Conn
	lastSeen atomic.Int64 // unix nanos of last packet in either direction
	closed   atomic.Bool
}

func (f *udpFlow) touch() { f.lastSeen.Store(time.Now().UnixNano()) }

func (f *udpFlow) close() {
	if f.closed.CompareAndSwap(false, true) {
		f.up.Close()
	}
}

// isTransientUDPErr reports errors that must not kill a UDP loop: ICMP
// port-unreachable feedback (ECONNREFUSED on Linux/Android connected sockets,
// WSAECONNRESET 10054 / WSAENETRESET 10052 on Windows unconnected sockets)
// and timeouts.
func isTransientUDPErr(err error) bool {
	if err == nil {
		return false
	}
	if errors.Is(err, syscall.ECONNREFUSED) || errors.Is(err, syscall.ECONNRESET) {
		return true
	}
	var errno syscall.Errno
	if errors.As(err, &errno) && (errno == 10054 || errno == 10052) {
		return true
	}
	var ne net.Error
	if errors.As(err, &ne) && ne.Timeout() {
		return true
	}
	return false
}

func (r *udpRelay) readLoop() {
	defer r.p.wg.Done()
	buf := make([]byte, udpBufSize)
	transient := 0
	errs := 0
	for {
		n, src, err := r.pc.ReadFromUDPAddrPort(buf)
		if err != nil {
			if r.p.ctx.Err() != nil {
				return
			}
			if errors.Is(err, net.ErrClosed) {
				r.p.markDead(fmt.Sprintf("udp %d socket closed", r.dst.Port()))
				return
			}
			if isTransientUDPErr(err) {
				transient++
				if transient%100 == 1 {
					r.p.logf("proxy: udp %d local read (ignored): %v", r.dst.Port(), err)
				}
				continue
			}
			errs++
			if errs >= maxLoopErrors {
				r.p.markDead(fmt.Sprintf("udp %d socket ended: %v", r.dst.Port(), err))
				return
			}
			r.p.logf("proxy: udp %d local read: %v", r.dst.Port(), err)
			select {
			case <-time.After(50 * time.Millisecond):
			case <-r.p.ctx.Done():
				return
			}
			continue
		}
		errs = 0
		src = netip.AddrPortFrom(src.Addr().Unmap(), src.Port())
		f := r.flow(src)
		if f == nil {
			continue // dial refused or failed; drop the datagram
		}
		f.touch()
		if _, err := f.up.Write(buf[:n]); err != nil && !isTransientUDPErr(err) {
			r.p.logf("proxy: udp %d upstream write: %v", r.dst.Port(), err)
			r.remove(f)
		}
	}
}

// flow returns the NAT entry for src, creating (and dialing) it if needed.
func (r *udpRelay) flow(src netip.AddrPort) *udpFlow {
	r.mu.Lock()
	f := r.flows[src]
	n := len(r.flows)
	r.mu.Unlock()
	if f != nil {
		return f
	}
	if n >= udpMaxFlows {
		r.p.logf("proxy: udp %d: too many flows, dropping new source", r.dst.Port())
		return nil
	}
	ctx, cancel := context.WithTimeout(r.p.ctx, udpDialTimeout)
	up, err := r.p.dial(ctx, "udp", r.dst)
	cancel()
	if err != nil {
		r.p.logf("proxy: udp dial port %d: %v", r.dst.Port(), err)
		return nil
	}
	f = &udpFlow{src: src, up: up}
	f.touch()
	r.mu.Lock()
	if r.p.ctx.Err() != nil {
		r.mu.Unlock()
		up.Close()
		return nil
	}
	r.flows[src] = f
	r.mu.Unlock()
	r.p.wg.Add(1)
	go r.replyLoop(f)
	return f
}

// replyLoop copies datagrams from upstream back to the flow's local source.
func (r *udpRelay) replyLoop(f *udpFlow) {
	defer r.p.wg.Done()
	defer r.remove(f)
	buf := make([]byte, udpBufSize)
	for {
		n, err := f.up.Read(buf)
		if err != nil {
			if f.closed.Load() || r.p.ctx.Err() != nil || errors.Is(err, net.ErrClosed) || errors.Is(err, io.EOF) {
				return
			}
			if isTransientUDPErr(err) {
				// PC side port not open yet (ICMP unreachable): keep the
				// flow; the janitor removes it if it stays idle.
				select {
				case <-time.After(20 * time.Millisecond):
				case <-r.p.ctx.Done():
					return
				}
				continue
			}
			r.p.logf("proxy: udp %d upstream read: %v", r.dst.Port(), err)
			return
		}
		f.touch()
		if _, err := r.pc.WriteToUDPAddrPort(buf[:n], f.src); err != nil {
			if r.p.ctx.Err() != nil || errors.Is(err, net.ErrClosed) {
				return
			}
			// Local client went away (or transient); keep going until idle.
		}
	}
}

func (r *udpRelay) remove(f *udpFlow) {
	f.close()
	r.mu.Lock()
	if r.flows[f.src] == f {
		delete(r.flows, f.src)
	}
	r.mu.Unlock()
}

func (r *udpRelay) closeAll() {
	r.mu.Lock()
	fs := make([]*udpFlow, 0, len(r.flows))
	for _, f := range r.flows {
		fs = append(fs, f)
	}
	r.flows = map[netip.AddrPort]*udpFlow{}
	r.mu.Unlock()
	for _, f := range fs {
		f.close()
	}
}

func (r *udpRelay) flowCount() int {
	r.mu.Lock()
	defer r.mu.Unlock()
	return len(r.flows)
}

func (r *udpRelay) janitor() {
	defer r.p.wg.Done()
	period := udpJanitorPeriod
	if r.p.idle < period {
		period = r.p.idle / 2
	}
	t := time.NewTicker(period)
	defer t.Stop()
	for {
		select {
		case <-r.p.ctx.Done():
			return
		case now := <-t.C:
			var idle []*udpFlow
			r.mu.Lock()
			for _, f := range r.flows {
				if now.Sub(time.Unix(0, f.lastSeen.Load())) > r.p.idle {
					idle = append(idle, f)
				}
			}
			r.mu.Unlock()
			for _, f := range idle {
				r.remove(f)
			}
		}
	}
}
