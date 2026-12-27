# Service Proxy

Service Proxy is a small macOS SwiftUI app for viewing and editing proxy settings per network service, including VPN services that do not have a proxy editor in System Settings.

## Build and run

Requires macOS 13 or later. Use Xcode 27 to build with the macOS 27 SDK. The app uses native SwiftUI controls and a unified toolbar so the system provides Liquid Glass on recent releases. There are no third-party dependencies.

```sh
make
open "dist/Service Proxy.app"
```

| Command | Result |
| --- | --- |
| `make` or `make release` | Build `dist/Service Proxy.app` (release; the default) |
| `make debug` | Build `dist/debug/Service Proxy.app` |
| `make clean` | Remove the generated `.build` and `dist` directories |

You can also open `Package.swift` in Xcode and run the `ServiceProxy` scheme. The Makefile checks the linked SDK and deployment target, then packages the app. With Xcode 26 or later, it compiles the layered Icon Composer artwork and a legacy icon. Toolchains without Icon Composer support use the PNG instead. Local builds are ad-hoc signed. Distribution to other Macs requires Developer ID signing and notarization.

## Use

1. Choose a **Location** in the sidebar, then select a Wi-Fi, Ethernet, or VPN service. The current Location is selected by default. This filter does not change the system's active Location.
2. Use **Use proxy settings for this service** to enable or disable its Proxies protocol. Edit HTTP, HTTPS, SOCKS, PAC, auto-discovery, and bypass settings. **Copy From…** can copy settings from a service in any Location into the current draft; the menu groups services by Location.
3. Click **Apply** (⌘S) to save. macOS may request administrator authorization. Copying and editing alone do not change the system configuration.

**Revert** discards the current draft. **Refresh** (⌘R) reads the system configuration again. Switching services or Locations, or refreshing, prompts before discarding unsaved changes. Closing the app does not save a draft.

Search the current Location by service name or interface type. Filtering keeps your active draft, even if the selected service is hidden. On macOS 15 or later, **Find Service** (⌘F) reveals the sidebar and focuses search.

Use the toolbar or **View → Show Sidebar** (⌃⌘S) to restore the sidebar. The app remembers its visibility across launches. **Settings** (⌘,) lets you hide proxy summaries in the service list.

The bypass field displays system entries separated by commas. It does not add or trim spaces, split on newlines, or discard empty entries. If the field is unchanged, the original system array is preserved exactly.

## Implementation and limits

- Services are identified internally by SystemConfiguration service ID, so duplicate names cannot redirect a save. The app does not use `networksetup` to write settings.
- It reads network services and their `Proxies` protocol through SystemConfiguration. Saves use `SCPreferencesCreateWithAuthorization`, `SCNetworkProtocolSetConfiguration`, `SCNetworkProtocolSetEnabled`, commit, and apply. The configuration is locked and checked against the original snapshot before writing.
- Only the fields supported by this app are updated. Other proxy fields and the target service's existing authentication settings are preserved. Copying does not transfer proxy credentials or Keychain passwords.
- The app is not sandboxed because it edits system network preferences. macOS handles authorization; the app does not store administrator credentials or run as root.
- A VPN or Network Extension service can be edited only if it exposes a proxy protocol through SystemConfiguration. The app cannot edit configuration kept private by another VPN app.
- A disabled service marker shows its configured enabled state, not whether the VPN is currently connected.
- Save and apply are separate system operations. If save succeeds but apply fails, the app updates its saved baseline and offers **Retry Apply**, which retries activation without rewriting the settings. If the subsequent refresh fails, the committed settings remain the baseline. Retry status is kept per service for the current app session. Some VPNs or apps may need to reconnect or restart to adopt a change. A system reboot is not generally required.
- System proxy settings are separate from shell variables such as `http_proxy`. Whether an app honors the system proxy depends on its network implementation.

## Verify

```sh
swift test
swift run ServiceProxy --list-services
```

`--list-services` is read-only and does not open a window. The tests cover configuration conversion, preservation of unsupported fields and bypass entries, copying without credentials, input validation, Location filtering, protocol enablement, and commit/apply/refresh failures. Injectable backends and write sessions let these tests run without network configuration writes or authorization dialogs. Writing with administrator authorization has not been tested against a disposable network service.

## References

- [Enable Proxy When macOS VPN is On](https://hirozy.com/posts/enable-proxy-when-macos-vpn-is-on/) — motivation and examples of per-service proxy settings.
- [Apple: SCPreferencesCreateWithAuthorization](https://developer.apple.com/documentation/systemconfiguration/scpreferencescreatewithauthorization(_:_:_:_:))
- [Apple: Proxies protocol](https://developer.apple.com/documentation/systemconfiguration/kscnetworkprotocoltypeproxies)
