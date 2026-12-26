# VPN Plugin for StatusBar

VPN connection status widget for [StatusBar](https://github.com/hytfjwr/StatusBar).

## Features

- VPN connection status indicator
- Updates on system change notifications, without polling

## How VPNs are detected

macOS has no public API that lists the VPNs configured in System Settings: the
NetworkExtension managers only return the calling app's own configurations, and since
macOS 26 these VPNs no longer appear in `scutil --nc list` or the SystemConfiguration
service list. The plugin therefore reads private system data:

- names from `/Library/Preferences/com.apple.networkextension.plist` (readable by every user);
- connection state from the dynamic store keys `State:/Network/Service/<id>/IPSec` (VPNs
  built into macOS) and `State:/Network/Service/<id>/VPN` (apps that bring their own
  NetworkExtension provider, such as Tailscale).

The plugin watches both for changes instead of polling. Only if one of them cannot be read
or watched does it try again every 5 seconds.

Limits:

- A VPN can be shown as connected for a few seconds while it is still connecting or
  disconnecting.
- Both formats are undocumented and can change in any macOS update. If the store can no
  longer be read, the widget shows the VPN status as unknown; if the state keys change, VPNs
  are shown as disconnected. The widget does not crash.
- Clicking a VPN opens the VPN pane of System Settings; the plugin cannot connect or disconnect.

## Install

In StatusBar preferences → Plugins → Add Plugin:

```
hytfjwr/statusbar-plugin-vpn
```

## Development

```bash
make build      # Release build
make dev        # Build & install locally
make release    # Build & publish GitHub Release
```

## Requirements

- macOS 26+
- [StatusBar](https://github.com/hytfjwr/StatusBar)

## License

MIT
