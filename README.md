# Bandly

A macOS menu bar monitor for observed per-app network activity. The two lines show download and upload in decimal bytes per second (1 KB = 1,000 bytes). Click the meter to open the popover. Command-drag the item to reposition it among the status items.

- Live lists apps with observed remote sockets or activity in the last 60 samples and shows their current rates.
- Today and Yesterday group bytes by local hour. The 7-day and 30-day windows include today.
- Click an app to see its processes and endpoints. Use Chart for the app’s usage history or the back arrow for all apps.
- Quit Bandly stops collection. No login item, administrator access or network extension is required.

## Build locally

Use macOS 14 or later with Apple Command Line Tools and recent stable Rust. Tested on Apple silicon with macOS 27.3. Quit any previous instance before rebuilding.

    ./build.sh
    open build/Bandly.app

The script links a Rust static library to a SwiftUI, Charts and AppKit frontend and ad hoc signs the bundle for local use. Distribution would require separate signing and notarization.

## Measurement and privacy

A Rust worker runs one system nettop process in numeric external-interface mode with socket details. It groups helper executables by the outermost .app path when available. Names may be truncated or combined when macOS hides executable paths. A mutex protects a single pending snapshot. The UI consumes it on the main thread. The worker reads history only while the popover is visible.

Hourly aggregates are stored in ~/Library/Application Support/Bandly/usage.sqlite with application paths or process names and byte counts. Bandly prunes older rows on startup and local date changes. Quit and remove the Bandly support directory to erase all history. No payloads or URLs are captured. Endpoint statistics stay in memory. Explicitly saved rules persist in local preferences. No telemetry is sent.

The meter measures usage. Local network traffic can count. Loopback is excluded. VPNs and shared services can distort attribution. First observations establish baselines, so initial transfers and short-lived processes can be missed. A counter decrease contributes zero for that direction. A long sampling gap resets the baseline. Repeated daylight-saving hours share a bucket. Storage failures display a warning and unsaved samples can be lost.

## Verification

    cargo test
    cargo clippy --all-targets -- -D warnings

The real_samples test runs the system sampler for two samples. Other tests cover parsing, resets, disappearing processes, hourly accumulation and retention.

## Connections

Expand or collapse each process by clicking its header. Search by name, resolved hostname, interface, PID, IP address, port or protocol. The sliders menu toggles sorting by usage and hostname resolution. Select a peer to see its socket count, combined peak bytes per second, last observation and transferred bytes. Search and Open only narrow the displayed process and overall totals. Rates are based on observed counter differences. QUIC is grouped with UDP. Session totals start when Bandly launches, independent of the chart range.

Visible endpoint cards show combined session usage, the latest network interface and mean round-trip time across sockets with measurements. Expand a card for the exact address, interface identifier, first and last observation, and transfer breakdown. Closed rows retain the last reading. QUIC traffic is labeled separately in the display and uses UDP for filters.

Reverse DNS is on by default. Displaying endpoints can expose their addresses to your configured DNS resolver. Disable Resolve hostnames in the sliders menu for numeric display. Two background workers cache up to 1,024 results in memory for 15 minutes (5 minutes for misses). A reverse DNS name is supplied by the address owner and can differ from the requested site. Bandly keeps IP-based rule matching independent of these labels. If no name is available, the app name and an abbreviated address identify the row.

The Rust tracker groups by app, PID, process name, remote IP, port and transport. It keeps up to 4,096 groups across apps, evicting oldest inactive groups first. The UI receives connection starts for the alert detector and full statistics only for the selected app. Unconnected UDP sockets, unavailable peers and short connections between samples can make these totals differ from app history. Newly seen sockets after the initial baseline contribute their observed bytes. PID reuse or missed samples can affect counts. A socket can carry many HTTPS requests. No HTTP paths or decrypted content are available.

Use the ellipsis beside an endpoint to copy its IP or draft a rule for that exact IP, port and transport across the selected app and its helpers. Manage up to 128 such rules under Filter → Outbound apps. Rules require a recognized app directly under /Applications. Shared IPs can serve many domains, and services can switch addresses. Unknown remote addresses at new-flow time are allowed. The unsigned build cannot enforce endpoint rules.

## Bell and activity alerts

The bell opens a session log of the 100 most recent alerts. Select an app event to inspect its connections. A dot beside the menu bar speeds indicates unread activity. The initial sample and wake-up baselines are quiet. New apps appearing later, three consecutive samples at or above the configurable upload threshold (default 5 MB/s), saved app or endpoint rule matches and sampler interruptions generate review events. A repeated event of the same type for one app is suppressed for five minutes. A rule match is evidence of observed activity, not a confirmed block. These checks do not classify malware or hold connections pending approval.

Optional notification banners require macOS permission and are limited to one per 30 seconds. Banners omit application paths and destination addresses. The alert list is cleared on quit.

## Filter → This Mac

Add a full hostname such as www.example.org and click Apply. Confirm the change and approve the macOS administrator prompt. Bandly adds exact IPv4 and IPv6 overrides for all users in a marked section of /private/etc/hosts. A pending edit has no effect until applied. In hosts means Bandly has read the entries back from disk. It does not prove that every app honors them. Add subdomains separately. Existing sockets, cached answers, custom DNS, proxies, and direct IP connections may bypass this feature. The changes persist after quitting or deleting the app. To undo, choose Remove all and Apply before uninstalling.

The app checks for conflicting records and unexpected edits, stages an updated file in the same directory, and compares the previous file digest before replacement. Unsupported or externally modified sections are rejected. The app does not run as root. macOS authorizes the file update separately. There is no permanent privileged helper.

## Filter → Browser

Add a plain ASCII hostname such as example.org. Bandly generates a script-free Manifest V3 extension under ~/Library/Application Support/Bandly/Browser Filter. Only the declarativeNetRequest permission is requested. The rules include subdomains, top-level documents and web resources. They affect only supported requests in the browser profile where you load the extension.

1. Click Show filter folder. Open chrome://extensions or brave://extensions in the target browser.
2. Turn on Developer mode, click Load unpacked and choose the Browser Filter folder. Review the files before loading. Leave this folder in place.
3. Reload the extension after adding or deleting rules and refresh open pages. Disable or remove the extension in the browser to stop blocking. Bandly cannot confirm the state of an unpacked extension.

The list stays in local preferences and the extension files. Rules can affect multiple sites that share a domain. Browser caches, service workers, protected pages and other profiles can bypass a rule. This feature does not require a proxy, root privileges, TLS inspection or changes to the Mac firewall.

## Filter → Outbound apps

The local build saves drafts only. The separate Developer ID build includes a macOS Network Extension for new outbound socket flows. Select observed apps directly in /Applications. Rules use the OS source app audit token and match the outer app path, including nested helpers. Paths are not code identities. Moving an app can bypass a rule and a replacement at the same path inherits it. Unresolved tokens and paths fail open. Existing sessions, delegated services and inbound connections can remain unaffected. No packet content is requested.

Only enable after controlled testing on a development Mac. Filtering affects all users and persists after the monitor exits. Turn off the filter before editing, updating or uninstalling. If necessary, disable it in macOS Network settings under VPN & Filters. The UI reports saved configuration, not proof of enforcement.

For a signed local test, configure two explicit Developer ID provisioning profiles with the Network Extensions content filter system extension entitlement. The host also needs System Extension installation. Use a host identifier you own and append .filter for the provider. Set TEAM_ID, BUNDLE_ID, SIGN_IDENTITY, HOST_PROFILE and FILTER_PROFILE in your environment with absolute profile paths. Run ./filter/build.sh and place build/signed/Bandly.app in /Applications. Quit the ad hoc copy first. Approve activation through macOS. Bump the bundle version before updating the extension. Notarization is separate.

The provider and signed host compile here, but provisioning, activation, sandbox access to process paths and live system filtering still need a signed-device test. Verify one blocked and one allowed app, child processes, disabling and reboot behavior before relying on it.

### Additional tests

    ./filter/build.sh --compile-only
    ./tests/run.sh

The test suite exercises host edits and undo on a disposable file without administrator privileges. It reads the real hosts file only to check its format. It also checks alert baselines, thresholds and suppression. The browser test runs installed Brave with isolated disposable profiles and a loopback HTTP server. It checks the same three destinations with and without the extension.

References: [Apple Network Extension deployment](https://developer.apple.com/documentation/technotes/tn3134-network-extension-provider-deployment), [Developer ID entitlements](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.networkextension), [Chromium declarative rules](https://developer.chrome.com/docs/extensions/reference/api/declarativeNetRequest).


## Icon and packaging

The checked-in icon includes 1× and 2× artwork from 16 to 512 points. Regenerate it with the following commands, then rebuild the app.

    swift assets/icon.swift
    iconutil -c icns build/Bandly.iconset -o assets/Bandly.icns
    ./build.sh
    ditto -c -k --keepParent build/Bandly.app build/Bandly-0.2.1-macOS.zip
