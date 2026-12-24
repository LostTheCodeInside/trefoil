# Changelog

All notable changes to this project are documented here.

## [1.0.6] - 2026-12-24

### Appearance

- Choose Indigo, Ocean, Mint, Amber or Rose under Settings → General → Color
  palette, or Device colors on Android 12 and later. The selection applies
  immediately across the app and is saved with the profile.

### Servers

- Keep search, sorting and the add button above the list, with a clear button
  for searches and a direct import action when the list is empty.
- Group rows by source, distinguish the live proxy from the saved selection,
  and show latency bars beside server names to leave more room for addresses.
- On a long list, the server in use is also shown at the top.
- Long server lists stay smoother while latency results come in.
- Rename a server, or edit its settings as JSON, from its menu. Hysteria2
  servers can turn off the Chrome-like handshake for certificates it does not
  support.
- Subscriptions show the provider's name, notice and support link when the
  provider sends them. A device ID can be sent for providers that limit
  devices; it is off by default and random for each subscription.
- More links and subscriptions import correctly: sing-box JSON subscriptions
  with all their servers, Clash WireGuard and AmneziaWG proxies, WebSocket
  early data, QUIC, ECH, mKCP and Xray masks, "true" as well as "1" for
  insecure flags, and WireGuard reserved bytes.
- TLS fragment now also splits the handshake for TLS servers outside Xray.

### Home

- Switch servers and routing modes from Home. While connected, expand the live
  speed graph for the last minute of traffic, session totals and the proxy/direct
  split when available.
- When a connection stops carrying traffic, Home offers Reconnect and Switch server.
- When connecting fails, Home says so in plain words and offers Switch server,
  Logs and Copy. Screen readers announce it.
- On first run, Home offers "Paste link" to add a server or subscription from
  the clipboard.
- Show approximate origin and exit countries on a bundled map in eight languages.
  Cloudflare lookups before and after connecting require explicit permission,
  which can also be given or withdrawn under Settings → General. The origin is
  looked up at most every half hour, and never blocks a connection.

### Security

- Other apps on the phone can no longer use an AmneziaWG connection without the
  proxy login.
- Restoring a backup no longer turns on settings that weaken protection, such as
  skipping certificate checks or sharing the proxy on the local network.
- Turning off certificate checks or sharing the proxy on the local network now
  asks first. Clearing the crash log asks too, and buttons that replace or
  remove something are shown in red.

### Fixed

- A blocked rule list download, a server named "proxy" or "direct", or a routing
  rule the core cannot read no longer stops the connection from starting. Such
  rules are marked as not applied.
- AmneziaWG carries traffic sooner after a reconnect.
- The speed test no longer counts an error page as download speed.
- Less background work while the speed meter is shown.
- In Direct mode, and for sites your rules send direct, names are now looked up
  without the proxy. Direct mode keeps working when the proxy is down, and local
  sites get local addresses.
- A rule list that could not be downloaded is tried again once connected, and
  the app asks for a reconnect when it arrives.
- After a subscription refresh changes a server's settings, the app asks for a
  reconnect instead of switching to the old ones.
- Subscriptions refresh on their own while the app is running, as often as the
  provider asks, or every 12 hours.
- WireGuard and AmneziaWG servers that are not in use no longer send keepalives,
  which saves battery.

## [1.0.5] - 2026-12-20

### Fixed

- A failed backup restore leaves the original profile and settings in place.
- Restoring a backup applies the crash logging preference immediately.
- The reimport reminder stays visible across restarts if a subscription fails to
  refresh. A successful refresh of all subscriptions or dismissal clears it.

### Security

- Updated `github.com/klauspost/compress` to 1.20.2 to fix a panic when decoding
  two-block Zstandard frames (GHSA-fpmh-frq8-7rj8).

### Maintenance

- Formatted the tunnel controller and three tests with the Dart formatter used in CI.

## [1.0.4] - 2026-12-07

### Connection

- Updated two bundled libraries to fix published security issues.
- Uses less battery and memory: AmneziaWG copies less, and the app does less work
  while the screen is off or the app is in the background.

### Servers

- A latency test always finishes, and servers that never answer show "timeout".
- Latency tests also work when Trefoil itself is set to bypass the tunnel.
- Server addresses and links read correctly in Arabic and Persian.
- Removed the test URL and test interval settings. Neither did anything any more.

### WARP

- Turning WARP off keeps the account and WARP+ key. A new "Delete WARP account"
  option removes them.

## [1.0.3] - 2026-11-30

### Servers

- Add servers from other apps: share a link to Trefoil, tap a server link, or use a
  provider's "Import to sing-box/Clash" button. The add screen opens filled in, and
  nothing is added until you tap Add.
- Pasting several links at once adds each one as its own server.

### Connection

- Recently updated REALITY servers connect again.
- Fewer stalls and crashes, and a wrong AmneziaWG config no longer closes the app.
- sing-box 1.14.6 and the latest AmneziaWG.

## [1.0.2] - 2026-11-25

### Routing

- The action buttons in the rule sheet no longer break a word in two ("Langs-ung"). They
  drop the check mark first, then shrink a little, and become a list when that is not
  enough. At the largest font sizes the match field no longer runs off its edge.

### App

- The speed test times an upload until the server has received it. It used to time how
  fast the buffers on the way filled up, so slow links looked many times faster.
- The title of the per-app screen is no longer cut off, at any font size, and its mode
  names no longer break in mid-word. The text in its bar grows as far as the title does.

## [1.0.1] - 2026-11-24

### Cores

- Xray-core v26.11.9. sing-box 1.14.4 is still the newest stable release.
- XHTTP and VLESS encryption now run on Xray. XHTTP links used to be read as plain TCP
  and could never connect.
- `chi` 5.4.0 and `go-jose` 4.1.6, for published advisories. Neither flawed function was
  part of the app.

### Tunnel

- Reconnecting and switching settings no longer takes the VPN down for a moment. Only
  changing strict route or the per-app list still makes Android build a new one.
- The tunnel comes back by itself after Android kills the app, and after an app update.
- A phone waking from deep sleep no longer restarts a healthy tunnel.
- A second tap on Connect cannot start a second tunnel, and a connect that is still
  under way can be called off.
- AmneziaWG and WireGuard servers named by host instead of IP connect.
- The core is controlled through a socket only this app can open, instead of a fixed
  port on loopback. A stuck core no longer freezes the app.

### Servers

- A server the cores would refuse says why in the list and is left out, instead of
  failing every connection. Tapping it while connected keeps the current server.
- Imports: Hysteria2 port hopping, a `+` in a key, percent-encoded Shadowsocks keys,
  Hysteria 1 `obfsParam`, TCP with an HTTP header. A plugin or transport no core supports is named, not dropped.
- Custom DNS addresses keep their path and port (NextDNS profiles work).

### Routing

- Custom rules are applied in the order they are listed.

### Data

- A damaged profile keeps every entry that can be read and sets a copy of the old file
  aside, instead of starting empty and overwriting it.
- Backups are encrypted with a key from Argon2id. Older backups still open; **new
  backups do not open in 1.0.0**.
- Traffic totals survive a write that failed, and go to the server that carried them.

### App

- The reminder to reconnect is a strip above the navigation bar and no longer holds back
  error messages.
- Restoring a backup and closing all connections ask first. A single connection can be
  closed, and a rule can be deleted from its sheet.
- The add sheet stays open, with the text in it, when a link cannot be read.
- Dismissing the language dialog no longer resets the language. A setting that could not
  be saved says so and switches back.
- Routing presets and dates are translated, plurals are right, and configs and logs read
  left to right in Arabic and Persian.

### Project

- A release is built outside the home directory, and refused if an APK names it.
- The Go and Kotlin tests run in CI. Unused platform folders and the `cupertino_icons`
  package are gone.
- Added a security policy and issue forms.

## [1.0.0] - 2026-11-24

First public release, under the GPL-3.0-or-later license.

### Servers

- Import a subscription (link list, base64 or Clash/Meta YAML), paste a share link, scan
  a QR code, or paste a WireGuard or AmneziaWG `.conf`.
- `vless://` (incl. REALITY), `vmess://`, `trojan://`, `ss://`, `hysteria2://`,
  `hysteria://`, `tuic://`, `anytls://`, `socks://` and `wireguard://`.
- Servers are grouped by subscription. Each group can be refreshed, folded or removed
  from its heading.
- Latency tests and switching between servers work without reconnecting.

### Cores

- sing-box 1.14.4 carries every tunnel. Xray-core v26.10.21 runs the servers sing-box
  cannot (post-quantum REALITY), and amneziawg-go runs AmneziaWG. The server list shows
  which core each server uses.

### Routing

- Per-app control, ad-blocking and direct-routing presets, and your own rules by
  domain, IP range or app. A rule can send traffic to the proxy, straight out, to a
  chosen server, to Cloudflare WARP, or block it.
- Cloudflare WARP as a rule target, as the default route, or as a second hop behind the
  proxy.

### App

- Quick Settings tile, home screen widget, throughput in the notification, a live
  connections view, per-server traffic totals and core logs.
- Encrypted backup and restore of servers, subscriptions and settings.
- In-app updates from this repository's GitHub releases. An update installs only when
  its hash, version and signing key match.
- English, Indonesian, Chinese, Persian, Russian, Arabic, Vietnamese and Turkish.
