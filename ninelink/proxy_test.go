// Copyright 2026 9D Mobile. Licensed under GPLv3 like the rest of 9D Remote.

package ninelink

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"math/rand"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// These tests need no Tailscale: the "tailnet" is replaced by a dialFunc
// that maps the destination port to loopback test servers.

var (
	loop     = netip.MustParseAddr("127.0.0.1")
	fakePeer = netip.MustParseAddr("100.101.102.103")
)

func TestPortsFor(t *testing.T) {
	tcp, udp, err := portsFor(47989)
	if err != nil {
		t.Fatal(err)
	}
	if fmt.Sprint(tcp) != "[47984 47989 48010]" || fmt.Sprint(udp) != "[47998 47999 48000]" {
		t.Fatalf("ports tcp=%v udp=%v", tcp, udp)
	}
	for _, p := range append(tcp, udp...) {
		if p == 47990 || p == 48002 {
			t.Fatalf("web UI or mic port %d must never be proxied", p)
		}
	}
	for _, bad := range []int{0, 5, 65515, 70000} {
		if _, _, err := portsFor(bad); err == nil {
			t.Errorf("portsFor(%d) accepted", bad)
		}
	}
}

func TestStartProxyRejectsNonLoopback(t *testing.T) {
	_, err := startProxy(netip.MustParseAddr("0.0.0.0"), fakePeer, 47989, nil, nil)
	if err == nil {
		t.Fatal("non-loopback listen address accepted")
	}
}

// freeBase finds a base port whose six proxy ports are free on 127.0.0.1.
func startTestProxy(t *testing.T, dial dialFunc) (*proxy, int) {
	t.Helper()
	r := rand.New(rand.NewSource(time.Now().UnixNano()))
	for i := 0; i < 50; i++ {
		base := 20000 + r.Intn(40000)
		p, err := startProxy(loop, fakePeer, base, dial, t.Logf)
		if err == nil {
			t.Cleanup(p.Stop)
			return p, base
		}
	}
	t.Fatal("no free base port")
	return nil, 0
}

// TestStartProxyFailClosed: if one port is taken, nothing stays open.
func TestStartProxyFailClosed(t *testing.T) {
	r := rand.New(rand.NewSource(time.Now().UnixNano()))
	for i := 0; i < 50; i++ {
		base := 20000 + r.Intn(40000)
		blocker, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: base + 10})
		if err != nil {
			continue
		}
		_, err = startProxy(loop, fakePeer, base, nil, nil)
		blocker.Close()
		if err == nil {
			t.Fatal("proxy started although a port was taken")
		}
		// The TCP ports opened before the failure must be closed again.
		ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", base))
		if err != nil {
			t.Fatalf("TCP port %d still held after failed start: %v", base, err)
		}
		ln.Close()
		return
	}
	t.Skip("could not reserve a port")
}

func TestTCPProxy(t *testing.T) {
	// One echo server per proxied TCP port; reply is "<port>:" + data.
	servers := map[int]string{} // keyed by port offset
	var dialed sync.Map
	for _, off := range tcpPortOffsets {
		ln, err := net.Listen("tcp", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { ln.Close() })
		off := off
		go func() {
			for {
				c, err := ln.Accept()
				if err != nil {
					return
				}
				go func() {
					defer c.Close()
					b, _ := io.ReadAll(c) // until the proxy propagates half-close
					fmt.Fprintf(c, "%d:%s", off, b)
				}()
			}
		}()
		servers[off] = ln.Addr().String()
	}
	var base int
	dial := func(ctx context.Context, network string, dst netip.AddrPort) (net.Conn, error) {
		if network != "tcp" || dst.Addr() != fakePeer {
			return nil, errNotPeer
		}
		dialed.Store(dst.Port(), true)
		addr := servers[int(dst.Port())-base]
		var d net.Dialer
		return d.DialContext(ctx, "tcp", addr)
	}
	_, base = startTestProxy(t, dial)
	for _, off := range tcpPortOffsets {
		c, err := net.Dial("tcp", fmt.Sprintf("127.0.0.1:%d", base+off))
		if err != nil {
			t.Fatal(err)
		}
		c.Write([]byte("hello"))
		c.(*net.TCPConn).CloseWrite()
		c.SetReadDeadline(time.Now().Add(5 * time.Second))
		got, err := io.ReadAll(c)
		c.Close()
		if err != nil {
			t.Fatal(err)
		}
		if want := fmt.Sprintf("%d:hello", off); string(got) != want {
			t.Fatalf("port %d: got %q want %q", base+off, got, want)
		}
		if _, ok := dialed.Load(uint16(base + off)); !ok {
			t.Fatalf("port %d not dialed on the peer", base+off)
		}
	}
	// The web UI port must not be listening.
	if c, err := net.DialTimeout("tcp", fmt.Sprintf("127.0.0.1:%d", base+1), time.Second); err == nil {
		c.Close()
		t.Fatal("web UI port base+1 is open")
	}
}

func TestTCPProxyDialRefused(t *testing.T) {
	refuse := func(ctx context.Context, network string, dst netip.AddrPort) (net.Conn, error) {
		return nil, errNotPeer
	}
	_, base := startTestProxy(t, refuse)
	c, err := net.Dial("tcp", fmt.Sprintf("127.0.0.1:%d", base))
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.SetReadDeadline(time.Now().Add(5 * time.Second))
	if _, err := c.Read(make([]byte, 1)); err == nil {
		t.Fatal("expected the local connection to be closed when the dial is refused")
	} else if ne, ok := err.(net.Error); ok && ne.Timeout() {
		t.Fatal("local connection left open after refused dial")
	}
}

// udpEcho answers every datagram with "<remote addr>|" + payload.
func udpEcho(t *testing.T) *net.UDPConn {
	t.Helper()
	pc, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { pc.Close() })
	go func() {
		buf := make([]byte, 2048)
		for {
			n, from, err := pc.ReadFromUDPAddrPort(buf)
			if err != nil {
				if errors.Is(err, net.ErrClosed) {
					return
				}
				continue // e.g. WSAECONNRESET after replying to a closed socket
			}
			pc.WriteToUDPAddrPort(append([]byte(from.String()+"|"), buf[:n]...), from)
		}
	}()
	return pc
}

func udpClient(t *testing.T) *net.UDPConn {
	t.Helper()
	c, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.Close() })
	return c
}

func roundTrip(t *testing.T, c *net.UDPConn, to netip.AddrPort, msg string) (upstreamSrc, payload string) {
	t.Helper()
	buf := make([]byte, 2048)
	for attempt := 0; attempt < 5; attempt++ {
		if _, err := c.WriteToUDPAddrPort([]byte(msg), to); err != nil {
			t.Fatal(err)
		}
		c.SetReadDeadline(time.Now().Add(time.Second))
		n, _, err := c.ReadFromUDPAddrPort(buf)
		if err != nil {
			continue
		}
		parts := bytes.SplitN(buf[:n], []byte("|"), 2)
		if len(parts) != 2 {
			t.Fatalf("bad reply %q", buf[:n])
		}
		return string(parts[0]), string(parts[1])
	}
	t.Fatalf("no reply for %q", msg)
	return "", ""
}

func TestUDPNATTable(t *testing.T) {
	old := udpIdle
	udpIdle = 400 * time.Millisecond
	defer func() { udpIdle = old }()

	echo := udpEcho(t)
	var dials atomic.Int32
	dial := func(ctx context.Context, network string, dst netip.AddrPort) (net.Conn, error) {
		if network != "udp" || dst.Addr() != fakePeer {
			return nil, errNotPeer
		}
		dials.Add(1)
		return net.DialUDP("udp", nil, echo.LocalAddr().(*net.UDPAddr))
	}
	p, base := startTestProxy(t, dial)
	video := netip.AddrPortFrom(loop, uint16(base+9))
	relay := p.udp[0]
	if relay.dst.Port() != uint16(base+9) {
		t.Fatalf("relay 0 is port %d", relay.dst.Port())
	}

	a, b := udpClient(t), udpClient(t)
	srcA, payA := roundTrip(t, a, video, "from-a")
	srcB, payB := roundTrip(t, b, video, "from-b")
	if payA != "from-a" || payB != "from-b" {
		t.Fatalf("replies crossed: a=%q b=%q", payA, payB)
	}
	if srcA == srcB {
		t.Fatalf("both local sources share one upstream flow (%s)", srcA)
	}
	// Same source again reuses its flow.
	srcA2, _ := roundTrip(t, a, video, "again")
	if srcA2 != srcA {
		t.Fatalf("flow for a not reused: %s then %s", srcA, srcA2)
	}
	if got := relay.flowCount(); got != 2 {
		t.Fatalf("flows = %d, want 2", got)
	}
	if got := dials.Load(); got != 2 {
		t.Fatalf("dials = %d, want 2", got)
	}

	// Idle entries are removed...
	deadline := time.Now().Add(5 * time.Second)
	for relay.flowCount() != 0 && time.Now().Before(deadline) {
		time.Sleep(50 * time.Millisecond)
	}
	if got := relay.flowCount(); got != 0 {
		t.Fatalf("idle flows not expired: %d left", got)
	}
	// ...and a returning source gets a fresh one.
	_, pay := roundTrip(t, a, video, "back")
	if pay != "back" || dials.Load() != 3 {
		t.Fatalf("after expiry: payload %q dials %d", pay, dials.Load())
	}
}

// TestUDPSurvivesResetErrors: a local client that disappears (its port then
// answers with ICMP unreachable -> WSAECONNRESET on Windows) and an upstream
// that refuses (ECONNREFUSED / WSAECONNRESET) must not stop the relay.
func TestUDPSurvivesResetErrors(t *testing.T) {
	echo := udpEcho(t)
	// A UDP port with nobody listening.
	dead, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	deadAddr := dead.LocalAddr().(*net.UDPAddr)
	dead.Close()

	var first atomic.Bool
	dial := func(ctx context.Context, network string, dst netip.AddrPort) (net.Conn, error) {
		if first.CompareAndSwap(false, true) {
			return net.DialUDP("udp", nil, deadAddr) // upstream refuses
		}
		return net.DialUDP("udp", nil, echo.LocalAddr().(*net.UDPAddr))
	}
	p, base := startTestProxy(t, dial)
	ctrl := netip.AddrPortFrom(loop, uint16(base+10))

	// Flow 1 goes to the dead upstream: several datagrams, no replies.
	c1 := udpClient(t)
	for i := 0; i < 5; i++ {
		c1.WriteToUDPAddrPort([]byte("x"), ctrl)
		time.Sleep(20 * time.Millisecond)
	}
	// Flow 2: a client that sends then vanishes before the reply arrives.
	c2, _ := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	c2.WriteToUDPAddrPort([]byte("bye"), ctrl)
	c2.Close()
	time.Sleep(200 * time.Millisecond)

	// The relay must still serve a new client.
	c3 := udpClient(t)
	if _, pay := roundTrip(t, c3, ctrl, "still-alive"); pay != "still-alive" {
		t.Fatalf("got %q", pay)
	}
	if p.ctx.Err() != nil {
		t.Fatal("proxy stopped")
	}
}

func TestUDPDialRefusedDrops(t *testing.T) {
	var calls atomic.Int32
	refuse := func(ctx context.Context, network string, dst netip.AddrPort) (net.Conn, error) {
		calls.Add(1)
		return nil, errNotPeer
	}
	p, base := startTestProxy(t, refuse)
	c := udpClient(t)
	audio := netip.AddrPortFrom(loop, uint16(base+11))
	c.WriteToUDPAddrPort([]byte("x"), audio)
	c.SetReadDeadline(time.Now().Add(300 * time.Millisecond))
	if _, _, err := c.ReadFromUDPAddrPort(make([]byte, 64)); err == nil {
		t.Fatal("got a reply although the dial was refused")
	}
	deadline := time.Now().Add(2 * time.Second)
	for calls.Load() == 0 && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if calls.Load() == 0 {
		t.Fatal("dial not attempted")
	}
	if p.udp[2].flowCount() != 0 {
		t.Fatal("flow kept after refused dial")
	}
}

func TestStopClosesEverything(t *testing.T) {
	echo := udpEcho(t)
	dial := func(ctx context.Context, network string, dst netip.AddrPort) (net.Conn, error) {
		return net.DialUDP("udp", nil, echo.LocalAddr().(*net.UDPAddr))
	}
	r := rand.New(rand.NewSource(time.Now().UnixNano()))
	var p *proxy
	var base int
	for i := 0; i < 50 && p == nil; i++ {
		base = 20000 + r.Intn(40000)
		p, _ = startProxy(loop, fakePeer, base, dial, t.Logf)
	}
	if p == nil {
		t.Skip("no free base")
	}
	c := udpClient(t)
	roundTrip(t, c, netip.AddrPortFrom(loop, uint16(base+9)), "x")
	done := make(chan struct{})
	go func() { p.Stop(); close(done) }()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("Stop hung")
	}
	// Every port is free again.
	for _, off := range tcpPortOffsets {
		ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", base+off))
		if err != nil {
			t.Fatalf("tcp %d still bound: %v", base+off, err)
		}
		ln.Close()
	}
	for _, off := range udpPortOffsets {
		pc, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: base + off})
		if err != nil {
			t.Fatalf("udp %d still bound: %v", base+off, err)
		}
		pc.Close()
	}
}

// TestDeadListenerDetected: a listening socket closed under a running proxy
// (what iOS does when it reclaims sockets of a suspended app) marks the proxy
// dead instead of leaving a loop retrying forever.
func TestDeadListenerDetected(t *testing.T) {
	p, _ := startTestProxy(t, func(ctx context.Context, network string, dst netip.AddrPort) (net.Conn, error) {
		return nil, errors.New("no dial in this test")
	})
	if !p.alive() {
		t.Fatal("new proxy not alive")
	}
	p.tcpLn[0].Close()
	deadline := time.Now().Add(3 * time.Second)
	for p.alive() && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if p.alive() {
		t.Fatal("closed TCP listener not detected")
	}

	q, _ := startTestProxy(t, nil)
	q.udp[1].pc.Close()
	deadline = time.Now().Add(3 * time.Second)
	for q.alive() && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if q.alive() {
		t.Fatal("closed UDP socket not detected")
	}
	if !q.stopWithin(5 * time.Second) {
		t.Fatal("stopWithin timed out on a normal proxy")
	}
	if q.alive() {
		t.Fatal("stopped proxy still alive")
	}
}
