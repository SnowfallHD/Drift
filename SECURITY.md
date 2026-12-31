# Security and access boundaries

Drift is intended for a Mac you own or have permission to control. The public repository contains source code and synthetic examples. A live desktop is available only after the owner starts a sharing service and the phone authenticates.

## Network scope

- Drift requires one active point-to-point `utun` interface with both a [Tailscale IPv4 address](https://tailscale.com/docs/concepts/tailscale-ip-addresses) and an IPv6 address under `fd7a:115c:a1e0::/48`. It pins the client socket to the interface and local address, checks the connected path and cancels if that path no longer qualifies. Tunnel detection is a routing check. It cannot attest the VPN provider or identify the signed-in tailnet user.
- Only canonical numeric addresses in `100.64.0.0/10` are accepted, excluding `100.100.0.0/24` and `100.100.100.0/24`. The Screen Sharing form also accepts a full `.ts.net` name resolving to one eligible IPv4 address. A tunnel without both address families, an IPv6-only peer or a userspace-only proxy will not work.
- Limit [tailnet grants](https://tailscale.com/docs/features/access-control/grants) to trusted devices and the port you use. Check existing broad rules too. Never expose either port through a router, reverse proxy or public tunnel.

## Drift Host

**TCP 58443** binds to the Mac’s Tailscale IPv4 address and interface. A bounded local transport passes encrypted bytes to Apple’s TLS stack on a loopback-only listener. A connection must belong to that transport and complete a paired TLS handshake before the host starts the desktop session. The host admits one active controller.

Pairing uses a 32-byte random secret and TLS 1.2 with [ECDHE-PSK and ChaCha20-Poly1305](https://www.rfc-editor.org/rfc/rfc7905.html). The host checks the negotiated suite. Each phone that scans the same code has the same authority. The QR code remains reusable until revoked. Keep screenshots, pairing files, console output and full device addresses out of public reports.

The Mac keeps the secret in Keychain. An iPhone that remembers a Mac stores the secret in a device-only Keychain item requiring user presence. The profile name, address and local identifier are stored in app preferences. If an iPhone or pairing code is lost, choose **Revoke pairing** on the Mac before starting another session.

Screen Recording is required for the host. Keyboard and pointer input require both the host switch and macOS Accessibility permission. The viewer’s **View only** switch is an additional local safeguard. Leave control disabled on the host when view-only access is required.

**Close lid** obscures the viewer while it stays connected. It does not lock either device. The Mac’s physical display remains visible. Disconnect before handing someone your phone. Closing the Drift Host window hides the pairing code and keeps sharing active. Use **Stop Sharing** or **Quit Drift Host** in the Drift menu bar menu to end sharing. Switching away from the active macOS user session also stops sharing.

## Screen Sharing

**TCP 5900** uses the legacy [RFB password handshake](https://www.rfc-editor.org/rfc/rfc6143.html#section-7.2.2) over the tailnet. Drift refuses anonymous access. This protocol has a short password limit, no independent server authentication and no additional transport encryption. Check the destination carefully, use a separate VNC password and prefer Drift Host for new setups.

Drift leaves the Mac’s built-in Screen Sharing settings untouched. The Mac may accept connections on LAN interfaces if [Screen Sharing](https://support.apple.com/guide/mac-help/turn-screen-sharing-on-or-off-mh11848/mac) is already on. Tailnet grants only govern traffic over Tailscale.

## Data handling

**Show system activity** is off by default. After authentication, a compatible viewer can receive aggregate CPU, memory, battery, thermal and power readings over the same connection. Coding activity has a separate switch. The last 30 system samples stay in session memory.

For saved Macs, the app shares each local profile ID, display name and latest timestamped system reading with its WidgetKit extension in a device-protected App Group cache. The cache excludes keys, host address fields, desktop content and coding activity. Use a display name you are comfortable seeing on a widget. A widget may remain visible until iOS refreshes it. Forgetting a pairing removes its entry. Reconnection links accept only an existing local profile UUID, use the usual device authentication and tailnet checks, and never replace an active session.

Drift keeps the current desktop frame in memory and clears it when you disconnect. It does not record desktop video, synchronize clipboards or send analytics. The optional [coding hook](Docs/Coding.md) stores a status summary on the Mac. Anyone viewing your desktop can still see whatever is visible in your apps.

For a suspected security issue, use a private reporting channel to the maintainer. Omit live secrets, addresses, private screen contents and exploit details from public issues.
