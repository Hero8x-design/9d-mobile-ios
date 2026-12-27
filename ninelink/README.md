# ninelink

Go module embedding a userspace Tailscale node (`tailscale.com/tsnet`, no
`VpnService`) in 9D Remote, plus loopback proxies so Moonlight can reach
Sunshine on the player's PC through the player's own tailnet. Design:
`9D-build\tools\launcher\MOBILE-TAILSCALE-NHUNG-THIET-KE.md` (sections 4.1, 4.2).

In this repository it is the engine of "Play away from home" of the iOS app (see
"iOS" below). The Android sections describe the sister repository, where the AAR is
used only by a test build so far.

## Android test APK (installs next to 9D Remote)

```
cmd /c "call D:\9D-Mobile\env.cmd && cd /d D:\9D-Mobile\src\moonlight-android && ^
  gradlew.bat --offline -x setupDeps -Pninelink=true assembleNonRootDebug"
```

Output: `app\build-p0\outputs\apk\nonRoot\debug\app-nonRoot-debug.apk`
(package `online.ninedragons.mobile.p0.debug`, ABIs arm64-v8a + x86_64). The
switch is debug-only (release tasks fail on purpose). It adds `app/src/p0`
(java, res, manifest) to the debug source set and the AAR as
`debugImplementation`; without it `app/src/linkstub/java` (no-op `LinkHooks`)
is compiled instead, so normal builds contain no Go code.

## Versions

- Go 1.27.5 (`D:\9D-Mobile\tools\go`, `GOTOOLCHAIN=local`)
- tailscale.com v1.106.7 (newest stable tag that builds with Go 1.27.5)
- golang.org/x/mobile v0.0.0-20261210021432-8278c22f72ca (gomobile/gobind)
- NDK 29.0.14206865, `-androidapi 21` (same as the app's minSdk)

## Build the AAR

```
cmd /c "call D:\9D-Mobile\env.cmd && cd /d D:\9D-Mobile\src\moonlight-android\ninelink && ^
  gomobile bind -target=android/arm64,android/amd64 -androidapi 21 ^
  -tags ts_omit_logtail -trimpath -ldflags=""-s -w"" ^
  -o D:\9D-Mobile\src\moonlight-android\app\libs\ninelink.aar ."
```

`-tags ts_omit_logtail` is mandatory (log upload compiled out, see below).
Add `android/arm` if a 32-bit build is needed. The produced `libgojni.so`
files have 16 KB-aligned LOAD segments (NDK 29 linker default; check with
`llvm-readelf -lW`). Java class: `ninelink.Ninelink` (Go `int` = Java
`long`); `proguard.txt` inside the AAR keeps `go.**` and `ninelink.**`.

## iOS (this copy: `moonlight-ios/ninelink`)

Same module as `moonlight-android/ninelink` plus iOS changes (proxy liveness,
`proxyAlive`/`restartProxies`/`setDefaultInterface`, `defroute_ios.go`).
There is no Mac: the framework is built only by GitHub Actions
(`.github/workflows/9d-ios.yml`, both jobs) with

```
bash ninelink/build-xcframework.sh      # gomobile bind -target=ios,iossimulator
  # -iosversion <app IPHONEOS_DEPLOYMENT_TARGET, min 13.0> -tags ts_omit_logtail
  # -trimpath -ldflags="-s -w -X tailscale.com/version.{long,short}Stamp=<x.y.z>"
  # -o ninelink/build/Ninelink.xcframework .
```

The two version stamps come from `go.mod`. Without them Tailscale calls itself
`<x.y.z>-ERR-BuildInfo` (gomobile builds have no VCS build info).

`ninelink/build/` is gitignored. The iOS target "Moonlight" links the static
framework (Frameworks phase, no embedding), defines `NINED_LINK=1` and adds
`-lresolv -framework Security` (Go's net/crypto on darwin). ObjC: `#import
<Ninelink/Ninelink.h>`, functions `NinelinkStart(...)`, `NinelinkState()`, …
(Go `int` = `long`, `error` = `NSError**` + `BOOL` result). App side:
`Limelight/NineDMobile/NineDLink.{h,m}` (serial queue, state dir, on/off and
chosen PC, restart at launch / foreground, NWPathMonitor) and
`NineDLinkViewController.{h,m}` (screen "Play away from home": Settings, the PC
list's navigation bar and the long-press menu of a PC).

Behaviour of the app:

- Off by default. Until the player turns it on no function of this module that
  starts something is called, so there is no Tailscale traffic.
- On: `start` at every launch; the proxy to the chosen PC (stable node `id` from
  `peers()`, resolved to its current IPv4) is opened again at launch, on every
  return to the foreground and after network changes.
- The account's Windows PCs are compared with the PCs paired in the app: same Tailscale
  address as one saved from the QR code, else same name. Matches are marked and listed
  first.
- No PC chosen yet, but logged in: once the device list has not changed for 5 seconds the
  only PC that matches (by address or name) is chosen like with a tap, else, if none
  matches, the account's only Windows PC (launch, return to the foreground, network change
  or screen open). A choice of the player is never replaced; if several match, or none of
  several does, the player chooses. Closing the screen without a PC asks first, but not
  during those first seconds, when the status says that the PC is being looked for.
- A chosen PC that does not answer or is not paired while another one matches: the status
  says what is wrong, then points to the marked one; nothing is switched.
- LAN first: the proxy address is polled last, only for a PC already saved with
  its uuid. Never used for pairing. While the proxy is being opened (launch, return
  to the foreground) discovery waits up to 10 s for it before calling the PC offline.
  The first request to a LAN address may take 2 s (while the proxy is open: to every
  address before it), requests through the proxy 5 s.
- "Ready" is shown only after a PC paired with this app answered through the proxy. A
  first timeout is not reported before 15 s. A failed ping (`pathInfo`) tells "no
  connection to the PC" from "Sunshine does not answer". While not ready a small line
  under the status shows node state, choice, PC online, proxy, answer (with the
  NSURLError code: -1001 timeout, -1004 / -1005 refused or closed) and direct / relay
  with ms, without account, names or addresses.
- LAN address of a PC: Sunshine reports only the address a request arrived on, so an
  answer over Tailscale or the proxy never tells one. It comes from an answer on the LAN
  or from the QR code (first private address, saved when the PC answered on its Tailscale
  address or, for a PC already paired, through the proxy). Scanning the QR code again
  repairs a PC saved without one or with an old one (new DHCP address), also away from home.
- QR code of a PC that is already paired (a 100.64/10 address of the code is the PC's saved
  Tailscale address, or the one where it answered through the proxy since the app started;
  never by name or LAN address): the code's own addresses are asked for 2 s, all at once, then
  the proxy. If the PC (same uuid) answers there it is opened like with a tap; the PIN is not
  used. The code's LAN address is saved only if the PC also says it is paired, which Sunshine
  does only over HTTPS (pinned certificate). A forged code can therefore not add, pair or
  replace a PC; at most the saved LAN address is wrong until the next answer on the LAN or
  the next scan, and the PC's other addresses are still polled. If the PC answers nowhere
  (6 s for the code's addresses when the proxy cannot be used), a message says that it is
  already paired, with a button to this screen. Any other code works as before: LAN or the
  Tailscale app, up to about 10 s, and the first pairing must be done at home.
- Offline PC, in its menu: a PC saved without a LAN address says so and asks for a new
  scan of the QR code, whether this feature is on or not. Else "iOS does not let 9D
  Remote reach your PC" with a button to Settings when a Network.framework connection
  reports `local_network_denied` (Apple TN3179; only possible for addresses of the
  Wi-Fi the device itself is on, not behind another router). Otherwise, while this
  feature is off or has no PC, a hint about different networks.
- Off switch: `stop` (login kept). Log out: `logout`, `stop`, then the app
  deletes the whole state directory.

Licence notices: `Limelight/NineDMobile/NineDThirdPartyLicenses.txt` (shown under
Settings > About > Open source licences) is generated by
`python3 ninelink/gen-licenses.py` from the linked Go modules plus the native
libraries of the app (list `NATIVE` in the script, kept by hand; texts in
`ninelink/native-licenses/`, the submodules and the repository). Run it after every
change of `go.mod`, the Go version, `setup-deps.py`, a submodule or the OpenSSL
package; CI fails when the file is out of date.

iOS notes:

- `GOOS=ios` also satisfies the `darwin` build constraint: netmon uses the
  AF_ROUTE socket; `requireInterfaces` stays Android-only (no `setInterfaces`
  on iOS). `setDefaultInterface(name)` feeds
  `netmon.UpdateLastKnownDefaultRouteInterface` from `NWPathMonitor`.
- iOS suspends sockets in the background and may reclaim listening sockets:
  the accept/read loops mark the proxy dead (`proxyAlive()` = false) instead
  of spinning, stopping an old proxy is bounded to 2 s, and the app closes and
  opens the proxy again on every return to the foreground (the stream always
  ends in the background).
- tsnet on iOS: `os.Executable` fallback is handled by tsnet; peerapi opens a
  kernel listener on a high port (non-peers are rejected); portmapper probes
  may trigger the Local Network prompt (`NSLocalNetworkUsageDescription` is
  in the Info.plist).
- State dir: `Application Support/ninelink`, `NSFileProtectionCompleteUntilFirstUserAuthentication`,
  `NSURLIsExcludedFromBackupKey`.
- Local checks without a Mac (no package in the graph has cgo files, so a
  dummy C compiler is enough for vet/compile):
  `set GOOS=ios&& set GOARCH=arm64&& set CGO_ENABLED=1&& set CC=false-cc&& go vet -tags ts_omit_logtail .`

## Tests

```
go test .                                   # proxy/NAT table, interfaces, redaction (no network)
go test -tags ts_omit_logtail .             # + asserts logtail is compiled out
go test -tags "live ts_omit_logtail" -run Live .   # talks to Tailscale control, no login,
                                            # in-memory ephemeral state, never prints the AuthURL
```

## API (all functions in `ninelink.Ninelink`)

| Function | Notes |
|---|---|
| `start(stateDir, hostname)` | Non-blocking (waits only while a stopped node is still shutting down, up to ~5 s). On Android fails until `setInterfaces` was called. After `StartFailed` a new `start` closes the failed node and starts a new one. `stateDir` = app private dir (e.g. `filesDir/ninelink`). tsnet starts an interactive login by itself when not logged in, so only call it when the player asked to log in or is already logged in. |
| `state()` | ipn state (`NoState`, `NeedsLogin`, `NeedsMachineAuth`, `Stopped`, `Starting`, `Running`) or `NotStarted` / `Initializing` / `StartFailed` / `Unknown`. |
| `authURL()` | Login URL while `NeedsLogin`, else `""`. Open in the system browser; never log or store it. (The login screen also shows it as selectable text + QR, on Android with FLAG_SECURE, only while NeedsLogin, so the login can be finished on another device. iOS has no FLAG_SECURE: the iOS screen hides the link and QR in the app-switcher snapshot and while the screen is recorded, mirrored or AirPlayed.) |
| `self()` | JSON `{loginName, displayName, tailnet, ips[], userID, hostName, dnsName, keyExpiry}`; `{}` if not logged in. |
| `peers()` | JSON `[{id, hostName, dnsName, ips[], online, os, userID, loginName, sharee, expired, keyExpiry}]`. |
| `logout()` | Logs out, stops, deletes `stateDir/tailscaled*`. If the node is not running (StartFailed/stopped) it still stops it and deletes the local state of the last `start`, but returns an error saying control was not told. Never wipes a node started meanwhile. |
| `stop()` | Stops proxies and node; login state kept. |
| `setInterfaces(json)` | Interface list for Android 11+ (netlink blocked). Format below. Call before `start` and on every network change. |
| `rebind()` | Network changed: injects a netmon link-change event. magicsock rebinds its sockets only if netmon sees a real change (default interface, IPs, …); otherwise it only re-STUNs. |
| `forceRebind()` | Always closes and re-binds magicsock's UDP sockets, re-STUNs, then injects a netmon event. iOS calls it on return to the foreground (sockets may have been reclaimed while suspended, which netmon does not see). |
| `startProxy(listenIP, peerIP, basePort)` | `listenIP` must be loopback. TCP base-5, base, base+21; UDP base+9, +10, +11. Never base+1 (Sunshine web UI) or the mic port. All ports or none. |
| `stopProxy()` | Closes all proxies. |
| `pathInfo(peerIP)` | Disco ping, ≤ ~3 s: JSON `{direct, endpoint, derpRegion, latencyMs, error}`; `latencyMs = -1` and last known path on failure. |
| `proxyAlive()` | `false` when no proxy is open or one of its listeners/sockets died (e.g. reclaimed by iOS while suspended). |
| `restartProxies()` | Closes and reopens every open proxy with the same addresses (node must be `Running`). Error if there is nothing to restart. |
| `setDefaultInterface(name)` | iOS: name of the default path's interface (`en0`, `pdp_ip0`, …) for netmon; no-op on other systems. Call `rebind()` after a change. |
| `logs()` | In-memory log ring, URLs/keys/long tokens redacted. |
| `buildInfo()` | JSON `{tailscaleVersion, logtailCompiledIn, noLogsNoSupport}`. |

`state`, `self`, `peers`, `pathInfo`, `logout`, `startProxy` can block for
seconds: call them off the UI thread.

### `setInterfaces` format

```json
{
  "defaultRoute": "wlan0",
  "gateway": "192.168.1.1",
  "interfaces": [
    {"name": "wlan0", "index": 30, "mtu": 1500, "up": true, "loopback": false,
     "pointToPoint": false, "multicast": true, "broadcast": true,
     "addrs": ["192.168.1.23/24", "fe80::1c2d:3eff:fe4f:5a6b%wlan0/64"]}
  ]
}
```

Java builds it from `NetworkInterface.getNetworkInterfaces()`
(`getInterfaceAddresses()` gives address + prefix length) and the active
network's `LinkProperties` (`getInterfaceName()`, default route gateway).
It feeds `netmon.RegisterInterfaceGetter` and, on Android,
`netmon.UpdateLastKnownDefaultRouteInterface/Gateway`.

## Privacy / safety

- **No log upload** (0 connections to `log.tailscale.com`): build tag
  `ts_omit_logtail` makes `buildfeatures.HasLogTail` false so
  `tsnet.Server.startLogger` returns before creating a logtail logger or its
  files (tsnet/tsnet.go:1136-1139); `envknob.SetNoLogsNoSupport()` makes the
  logtail transport a no-op and blocks network flow logs; `logtail.Disable()`
  as a third layer. Verified on the host: no `tailscaled.log.conf` /
  `tailscaled.log*.txt` are created. Not yet confirmed
  with a packet capture on a phone.
- **No AuthURL in logcat**: tsnet `Logf`/`UserLogf` and the Go `log` package
  (which gomobile routes to logcat) all write to an in-memory ring with
  redaction. Panics/`println` to fd 2 still reach logcat (no secrets expected).
- **No traffic to the real 100.64.0.0/10**: the proxy never uses
  `tsnet.Server.Dial` (falls back to the system dialer for non-peers). Every
  new TCP connection / UDP source checks that the destination is a Tailscale
  IP of a peer in the current netmap with state `Running`, then dials through
  the userspace netstack only.
- UDP: one upstream flow per local source address (NAT table), 60 s idle
  expiry, max 32 flows per port, ICMP-unreachable errors
  (ECONNREFUSED/WSAECONNRESET) ignored.
