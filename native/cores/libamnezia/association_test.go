package libamnezia

import (
	"context"
	"encoding/binary"
	"fmt"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/protocol/socks"
)

// Another app on the phone, holding no SOCKS credentials, tries every loopback port
// with a datagram for the tunnel while a real association is open. It must get
// nothing back, and the association must keep working for its owner.
func TestUDPAssociationIgnoresOtherSenders(t *testing.T) {
	const port = 18115
	const clientAddr, serverAddr, echoPort = "10.9.0.1", "10.9.0.2", 5354
	client, server := newKeypair(t), newKeypair(t)
	peerNet, peerPort := startPeer(t, peerConfig{
		privateHex: server.hex, peerPubHex: client.pubHex,
		address: serverAddr, peerAllowed: clientAddr,
	})
	echoUDP(t, peerNet, netip.AddrPortFrom(netip.MustParseAddr(serverAddr), echoPort))
	conf := fmt.Sprintf(
		"[Interface]\nPrivateKey = %s\nAddress = %s/32\n"+
			"[Peer]\nPublicKey = %s\nAllowedIPs = %s/32\nEndpoint = 127.0.0.1:%d\n",
		client.b64, clientAddr, server.pubB64, serverAddr, peerPort,
	)
	if err := Start(conf, port, testUser, testPass, noProtection{}, nil, quietLogger{}); err != nil {
		t.Fatalf("start: %v", err)
	}
	t.Cleanup(Stop)

	proxy := socks.NewClient(N.SystemDialer, M.ParseSocksaddr(fmt.Sprintf("127.0.0.1:%d", port)),
		socks.Version5, testUser, testPass)
	destination := M.ParseSocksaddr(fmt.Sprintf("%s:%d", serverAddr, echoPort))
	association, err := proxy.ListenPacket(context.Background(), destination)
	if err != nil {
		t.Fatal(err)
	}
	defer association.Close()
	echo := func(text string) {
		t.Helper()
		_ = association.SetDeadline(time.Now().Add(10 * time.Second))
		if _, err := association.WriteTo([]byte(text), destination.UDPAddr()); err != nil {
			t.Fatal(err)
		}
		buffer := make([]byte, 1500)
		n, _, err := association.ReadFrom(buffer)
		if err != nil || string(buffer[:n]) != text {
			t.Fatalf("echo of %q: got %q, %v", text, buffer[:n], err)
		}
	}
	echo("owner")

	intruder, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer intruder.Close()
	// A SOCKS5 UDP header for the echo server, then the payload.
	packet := []byte{0, 0, 0, 1, 10, 9, 0, 2, 0, 0}
	binary.BigEndian.PutUint16(packet[8:], echoPort)
	packet = append(packet, "intruder"...)
	self := intruder.LocalAddr().(*net.UDPAddr).Port
	for p := 1024; p <= 65535; p++ {
		if p != self {
			_, _ = intruder.WriteToUDP(packet, &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: p})
		}
	}
	_ = intruder.SetReadDeadline(time.Now().Add(2 * time.Second))
	buffer := make([]byte, 1500)
	for {
		n, from, err := intruder.ReadFromUDP(buffer)
		if err != nil {
			break
		}
		if n > 10 && string(buffer[10:n]) == "intruder" {
			t.Fatalf("the association at %v carried a datagram from a sender without credentials", from)
		}
	}

	echo("owner again")
}

// protectOrder counts what reaches the endpoint before protect() returns.
type protectOrder struct {
	mu       sync.Mutex
	arrived  func() int
	early    int
	returned bool
}

func (p *protectOrder) Protect(fd int) bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	if !p.returned {
		// Long enough for anything already sent to land.
		time.Sleep(150 * time.Millisecond)
		p.early = p.arrived()
		p.returned = true
	}
	return true
}

// Anything the device sends before its sockets are protected goes into the tunnel
// being replaced and is lost. With PersistentKeepalive the first keepalive (and the
// junk before it) used to go out at Up(), before protect().
func TestNothingIsSentBeforeProtect(t *testing.T) {
	const port = 18116
	sink, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer sink.Close()
	var arrived atomic.Int32
	go func() {
		buffer := make([]byte, 2048)
		for {
			if _, _, err := sink.ReadFromUDP(buffer); err != nil {
				return
			}
			arrived.Add(1)
		}
	}()
	client, server := newKeypair(t), newKeypair(t)
	conf := fmt.Sprintf(
		"[Interface]\nPrivateKey = %s\nAddress = 10.9.0.1/32\nJc = 3\nJmin = 40\nJmax = 70\n"+
			"[Peer]\nPublicKey = %s\nAllowedIPs = 10.9.0.2/32\nEndpoint = %s\nPersistentKeepalive = 25\n",
		client.b64, server.pubB64, sink.LocalAddr().String(),
	)
	order := &protectOrder{arrived: func() int { return int(arrived.Load()) }}
	if err := Start(conf, port, testUser, testPass, order, nil, quietLogger{}); err != nil {
		t.Fatalf("start: %v", err)
	}
	t.Cleanup(Stop)

	order.mu.Lock()
	early := order.early
	order.mu.Unlock()
	if early != 0 {
		t.Errorf("%d datagrams reached the endpoint before protect() returned", early)
	}
	// And the keepalive still goes out at once, not at the first retry.
	deadline := time.Now().Add(2 * time.Second)
	for arrived.Load() == 0 && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if arrived.Load() == 0 {
		t.Error("nothing reached the endpoint after protect()")
	}
}
