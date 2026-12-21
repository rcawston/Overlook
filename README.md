# Overlook

[![Xcode - Build](https://github.com/rcawston/Overlook/actions/workflows/objective-c-xcode.yml/badge.svg)](https://github.com/rcawston/Overlook/actions/workflows/objective-c-xcode.yml)

Overlook is a macOS-native remote console for GL.iNet GLKVM / Comet-style KVM devices.

![Overlook Screenshot](./OverlookScreenshot.png)

It focuses on *fast*, *low-friction* day-to-day “reach over and fix it” workflows:

- Low-latency WebRTC video streaming (Janus signaling).
- Full keyboard + mouse input capture.
- **Clipboard bridging**:
  - **Local → Remote paste** with `⌘V` (types the clipboard into the remote machine).
  - **Remote → Local copy via ML OCR**: select text directly from the live video stream using Apple Vision and copy it to your Mac clipboard.

If you spend time in BIOS/UEFI, bootloaders, headless servers, or “the machine that’s *just* out of reach”, Overlook aims to make the remote console feel like a first-class Mac app.

---

## Highlights

### 1) Copy from the remote screen using ML OCR

Overlook includes an **OCR Selection Mode** that behaves like “Live Text” for a remote computer:

- Turn on OCR mode.
- Drag a box on the video stream.
- Overlook runs on-device OCR (Apple Vision framework), shows the recognized text, and you can copy it to your clipboard.

This is especially useful for:

- Capturing one-time passwords, serial numbers, IPs, MAC addresses.
- Copying terminal output from machines with no clipboard integration.
- Copying text in pre-boot environments.

**Note:** OCR is performed locally on your Mac.

### 2) Paste to the remote machine with `⌘V`

Overlook intercepts `⌘V` (configurable, see [Remote keyboard actions](#remote-keyboard-actions)) while input capture is enabled and sends the macOS clipboard to the remote via the device’s HID “print text” API.

This replaces the old “Paste to Remote” settings UI: the workflow is now the shortcut you already expect.

### 3) Low-latency WebRTC video

Overlook uses WebRTC for streaming and collects receiver stats (bitrate, fps, jitter buffer / playout delay, decode time, packet loss, ICE RTT).

These stats are surfaced in the window title, which makes diagnosing latency issues and tuning quality settings much easier.

### 4) A focused Settings panel (WebUI-aligned)

The Settings UI is intentionally aligned with GLKVM’s WebUI behavior where it matters:

- **Video quality presets** (Low/Medium/High/Ultra-high/Insane/Custom).
- **EDID** selection and custom EDID entry.
- Audio + microphone toggles (reconnect required).

---

## What devices are supported?

Overlook is built around GL.iNet’s GLKVM/Comet HTTP + WebRTC stack.

In code, devices are modeled as `KVMDevice` and discovered/managed by `KVMDeviceManager`.

If you have:

- GL.iNet Comet / GLKVM
- A GLKVM-compatible device exposing Janus signaling at `wss://<host>:<port>/janus/ws`

…Overlook is intended to work.

For now, it's only designed for local network use or direct IP connections (e.g. over VPN).

---

## Installation

### Requirements

- macOS 14+ (deployment target in project is macOS 14.0).
- Xcode (use the repository’s `Overlook.xcodeproj`).
- Network access to your KVM device.

### WebRTC dependency

Overlook uses the Swift Package:

- `https://github.com/stasel/WebRTC` (pinned in `Package.resolved`)

### Build

1. Open `Overlook.xcodeproj` in Xcode.
2. Select the `Overlook` scheme.
3. Build + Run.

---

## Quick Start (How to use Overlook)

### 1) Discover or add a device

Overlook supports multiple discovery methods (mDNS + network scanning + common target probes) and also manual entry.

From the main window:

- Click **Scan** to search your network.
- Or click **Manual Connect…** to enter host/IP and port.

From the menu bar:

- Use the Overlook status item to scan and connect quickly.

#### Connecting over Tailscale

To reach a KVM through Tailscale, use **Manual Connect…** with its Tailscale address (`100.x.y.z`) or its
MagicDNS name.

GLKVM devices serve a self-signed certificate that has expired. macOS App Transport Security (ATS) rejects such a
certificate before Overlook’s own handling runs, except for local network addresses, and Tailscale addresses and
names do not count as local. Overlook therefore disables ATS (`NSAllowsArbitraryLoads` in `Overlook/Info.plist`).
This does more than relax certificate checks: it also allows plain, unencrypted HTTP connections to any host.
Overlook verifies HTTPS devices itself by [pinning their certificate](#certificate-pinning) on first use; plain HTTP
connections are not verified on any network.

### 2) Connect

Select a device, then connect.

On connect, Overlook will:

- Authenticate to the device API (cookie token).
- Enable HID on the device.
- Start WebRTC streaming.
- Start keyboard/mouse capture.

If authentication fails, you’ll be prompted for a password and Overlook will attempt a login.

#### Where the session token is stored

Overlook keeps each saved device’s session token in the macOS Keychain, not in its preferences. Passwords are
only stored if you choose to (see below). Keychain items use the service `<bundle ID>.auth-token` and the
account `host:port`. They use the
“after first unlock, this device only” protection class, are not synchronizable and never sync through iCloud
Keychain. Forgetting a device deletes its token. Overlook never logs tokens or passwords.

#### Saved passwords (optional)

The password prompt has a **Remember password in Keychain** option, off by default. When it is on and the login
succeeds, the password is saved for that device (service `<bundle ID>.password`, same protection as the token).
Overlook never signs in with a saved password on its own: the next time the device asks for a login, the prompt
opens prefilled and names the address it will be sent to, and the password is only sent when you click
**Connect**. If the device rejects it, the saved password is removed and the prompt opens again empty. Turning the option off on a successful login
removes the saved password. To remove it at any time, select the device in **Connections** and click
**Forget Password**, or use **Devices → Forget Saved Password** in the menu bar. Forgetting a device removes its
token and password.

Tokens saved in plain text by earlier versions are moved into the Keychain on first launch and then removed from
the preferences (a token whose Keychain write fails stays until the next launch retries it). The saved device list
keeps its format, so older versions can still read it, but they will ask for the password once because they
cannot read the Keychain.

#### Certificate pinning

GLKVM devices serve a self-signed certificate that macOS cannot verify, so Overlook pins it on first use instead.
The first time a connection to a `host:port` succeeds, Overlook saves the SHA-256 fingerprint of the device's
certificate. Every later connection to that address (API and login, the HID WebSocket and WebRTC signaling) must
present the same certificate. Devices saved by earlier versions are pinned silently on their next successful
connection. Pins are stored in Overlook's preferences next to the saved device list; Forget Device removes the pin.

If the certificate is different, Overlook stops the connection during the TLS handshake, before any token or
password is sent, and shows **Device Certificate Changed** with the address and the start and end of both
fingerprints. **Cancel** leaves the device disconnected. **Trust New Certificate** replaces the pin with the
certificate the device just presented and connects.

A firmware update, a reset or regenerating the certificate on the device changes the fingerprint, so the warning
is expected after one of those. If none of them happened, another device may be answering at that address; don't
trust it. To check, compare the fingerprint with the one on the device itself. On a GLKVM, run this over SSH:
`openssl x509 -in /etc/kvmd/user/ssl/server.crt -noout -fingerprint -sha256`. The warning shows the first and
last four bytes of that value.

Plain HTTP (ports 80 and 8080) has no certificate, so it cannot be pinned: anyone on the network path can read
and change the traffic, including the session token and the password. The password prompt says when a connection
is not encrypted. Use HTTPS outside a network you trust.

### 3) Control the remote machine

Once connected:

- Mouse movement, clicks, dragging, and scroll are forwarded.
- Keyboard is captured and forwarded.
- Keys, modifiers and mouse buttons still held down are released on the remote when Overlook loses focus (another window or app, e.g. `⌘Tab`), when input capture stops (opening Settings or the connections list, turning on OCR mode), and when the connection is closed, lost or reconnected. The remote never sees a stuck `⌘`/`Ctrl` or mouse button.
- If the device drops the connection, for example when its web server restarts, Overlook shows **Connection Lost**, also when only keyboard and mouse input is cut off. **Reconnect** rebuilds both the video session and the device WebSocket that carries keyboard and mouse input. If the device no longer accepts the session (kvmd restarted), Overlook asks for the password again.
- Standard UX flows like fullscreen work well for “monitor replacement” usage.

### 4) Clean view (share only the remote screen)

Press `⌃⌘C`, choose **View → Clean View**, or use the toolbar button (filled rectangle icon) to switch the focused window to clean view. The window then shows only the remote screen, edge to edge: no title bar (with its live stats), window buttons, toolbar or shadow. In a video meeting (Teams, Zoom, Meet, …), share the Overlook window and the other participants see only the remote desktop.

- The video stays where it is on screen; only the window chrome is removed.
- There is no on-screen control to leave clean view, so nothing extra appears in the shared picture. Press `⌃⌘C` again or choose **View → Clean View** to bring the chrome back. The video stays where it is and the window chrome is added around it, so moves and resizes made in clean view are kept.
- The stream and session keep running; nothing reconnects.
- Resize the window by its edges as usual; the video aspect ratio is kept.
- The window keeps a stable, descriptive title (`Overlook – <device name>`) so you can pick it in a meeting app’s window list. The live stats return to the title when you leave clean view.
- The corners stay rounded: macOS draws them for every window that can take keyboard input.
- The window cannot be moved in clean view, so clicks and drags anywhere on the video, including the top edge, always go to the remote. To move the window, leave clean view, move it, and switch back; the video keeps its place both ways.
- Clean view and full screen do not mix: the toggle is unavailable in full screen, and entering full screen from clean view brings the chrome back first.

### 5) View-only mode (watch or share without controlling)

Press `⌘⇧M`, choose **View → View Only**, or use the toolbar button (mouse/eye icon) to switch the connection between **Control** and **View Only**. The menu item’s checkmark and the toolbar icon show the current mode; nothing is drawn over the video, so screen sharing stays clean.

In view-only mode:

- No keyboard, mouse, scroll or paste (`⌘V`) input reaches the remote machine. Switching stops capture through the regular capture-stop path and cancels a paste that is still being typed.
- Drag anywhere on the video to move the window, also in clean view. A plain click does nothing.
- OCR selection still works when you enable it, and takes precedence over moving the window.
- App and window shortcuts (`⌘Q`, `⌘W`, `⌘M`, …) act locally. `⌘C` no longer toggles OCR; use the toolbar button.

Every new connection starts in Control mode. The mode is kept while connected to the same device (for example across Settings/Connections overlays, a device settings change, or **Reconnect**, also when it signs in again after a kvmd restart), and no path can resume input capture while it is on. Disconnecting or connecting to another device switches back to Control.

---

## Switching inputs

On a Comet X or other KVM that reports multiple inputs, the menu beside **Connections** shows the selected port. Choose another port by its configured name or port number. If virtual USB storage or an ISO is mounted, Overlook asks for confirmation before switching. If you see "No HDMI signal" you may need to send a keypress or mouse movement.

## Window size

**Window → Window Size** resizes the window relative to the current video resolution: **0.25×**, **0.5×**, **0.75×**, **1× (1:1 pixels)**, **1.5×** or **2×**.

- **1× (1:1 pixels)** maps one video pixel to one pixel of the display the window is on. On a Retina display, a 1920 × 1080 video then takes 960 × 540 points. The other sizes scale from there.
- Each item shows the resulting video size in display pixels, for example `1× (1:1 pixels) — 1920 × 1080`.
- The sizes apply to the video area; the title bar and toolbar come on top.
- The size that matches the current window is checked.
- Sizes that would not fit the screen (excluding menu bar and Dock), or that are smaller than the window allows, are disabled instead of being silently shrunk. The choices update when the window moves to another display or the video resolution changes.
- The window keeps its top-left corner. It only moves if the new size would otherwise extend past the edge of the screen.
- The menu is unavailable while there is no video and in full screen.
- The toolbar’s **Fit window to guest** button makes the video area as many points wide and high as the video has pixels, shrunk to fit the screen if needed. Like the menu, it keeps the top-left corner and only moves the window if it would otherwise extend past the edge of the screen.

These controls only change the local window size. They never change the remote computer’s resolution.

---

## OCR Copy Mode (Remote → Local)

### Enable OCR mode

You can enable OCR mode from:

- The main toolbar button (document/text icon).
- The fullscreen hover controls.
- The menu bar item (also supports a global shortcut).

When OCR mode is enabled:

- Overlook captures video frames from the WebRTC stream.
- It periodically detects text regions and overlays bounding boxes.

### Select text

OCR selection supports two gestures:

- **Click:** OCR a small region around the click point.
- **Drag a rectangle:** OCR the selected region.

Overlook then shows a “Recognized Text” sheet where you can:

- Copy the recognized text to your macOS clipboard.
- Close the sheet.

### Notes / limitations

- OCR accuracy depends on resolution, compression, font size, and contrast.
- OCR is currently tuned for English but uses automatic language detection.
- OCR works even when the remote machine has no clipboard support.

---

## Clipboard Paste (Local → Remote)

### Paste with `⌘V`

When connected and input capture is active:

- Press `⌘V` on your Mac.
- Overlook reads your macOS clipboard and sends it to the remote machine via the device’s HID text entry API.
- Only plain text is sent. Line breaks are normalized to Return key presses; images and formatting are ignored.
- If a paste fails, Overlook shows an error once and does **not** retry it, because part of the text may already have been typed on the remote machine.

This is ideal for:

- Commands
- URLs
- Password manager output (use responsibly)
- Small scripts / config snippets

### Remote keyboard layout

The device types the text with a keyboard layout (keymap). It must match the layout configured on the remote computer, otherwise characters such as `z`/`y` or symbols come out wrong.

Choose it per device in **Settings → Keyboard settings → Remote keyboard layout (paste)**:

- **Automatic** (default): uses the keymap configured on the KVM device (the **Keymap** setting above it).
- An explicit layout, e.g. `de` for a German remote computer. The list comes from the device; if it does not provide one, Overlook offers common layouts.

The choice is saved with the device.

### Cancel a running paste

A long paste takes a while: the device types roughly 80 characters per second. While it runs:

- Press `Esc` (without modifiers) to stop it. This `Esc` is handled locally and not sent to the remote; any other time `Esc` reaches the remote as usual.
- Or click **Cancel** in the progress bar at the bottom of the window ("Pasting 500 of 2,100 characters"). The bar appears after half a second, so short pastes don't flash it, and is hidden in clean view, where `Esc` still works.
- Disconnecting, connecting, signing in again (for example when **Reconnect** finds that kvmd restarted) or switching to view-only mode cancels it automatically. A plain video **Reconnect** leaves it running.

Cancelling stops the typing right away, also in the middle of a chunk. Text already typed stays on the remote, and nothing is retried. A cancelled paste shows no error.

### Tips

- If you paste a very large block of text, the remote side may take time to process. The device types roughly 80 characters per second; Overlook sends long text in consecutive chunks of up to 500 characters and stops at the first chunk that fails.
- For best reliability, paste smaller chunks when interacting with BIOS/UEFI or slow boot environments.

---

## Keyboard shortcuts

Overlook includes a few “quality of life” shortcuts.

### In-session shortcuts (while keyboard capture is enabled)

- `⌘C`: toggles OCR selection mode (so you can “copy” from the remote screen).
- `⌘V`: pastes macOS clipboard to the remote (configurable, see below).
- **Insert** and **Ctrl+Alt+Delete**: no shortcut by default; record one in Settings (see below).
- `⌃⌘C`: toggles clean view (handled locally, not sent to the remote).
- `⌘⇧M`: switches to view-only mode (handled locally, not sent to the remote).
- `Esc`: cancels a running paste (only while one runs; otherwise sent to the remote).

### Remote keyboard actions

Some keys cannot be typed on a Mac keyboard, or macOS intercepts them. Overlook can send them from a local shortcut instead:

| Action | Default | Sends |
| --- | --- | --- |
| Insert | Disabled | `Insert` |
| Ctrl+Alt+Delete | Disabled | `Ctrl+Alt+Delete` as one combination |
| Paste clipboard as text | `⌘V` | The clipboard, typed via the device’s HID text API |

Configure them in **Settings → Remote keyboard actions**. They apply to all devices. Click a shortcut and press a new combination with `⌘`, `⌃` or `⌥` (`Escape` cancels). Each action can be disabled, and paste can be reset to `⌘V`. Insert and Ctrl+Alt+Delete are disabled by default so that no combination that already reaches the remote (such as `⌘=`) is taken away; pick one the remote does not need, for example `⌘` + the key left of Backspace (`=` on US, `´` on German keyboards) for Insert. Shortcuts are matched by physical key, so they work on any keyboard layout. Insert and Ctrl+Alt+Delete need the GLKVM HID WebSocket transport (the default). Combinations used by another action, `⌘C` (OCR), `⌃⌘C` (clean view), `⌘⇧M` (view only), app shortcuts (`⌘Q`, `⌘W`, `⌘,`, `⌘H`, `⌘M`) and the menu bar’s global shortcuts are rejected. Changes are saved and apply immediately.

The actions only apply while keyboard capture is active for the video. A matched shortcut is handled locally and its keys are not forwarded; the remote first receives a release for the shortcut’s modifiers, then the action’s keys are pressed and always released. All other keys are forwarded as before.

### App shortcuts

- `⌃⌘C`: toggles **View → Clean View**.
- `⌘⇧M`: toggles **View → View Only** (switches between Control and View Only).

### Menu bar global shortcuts

The menu bar agent listens for global shortcuts using `⌘⇧` modifiers:

- `⌘⇧O`: Toggle OCR.
- `⌘⇧R`: Scan for devices.
- `⌘⇧V`: Open Quick Connect.

(These are intended as fast, “from anywhere” actions.)

---

## Settings

Overlook’s settings UI lives in `Overlook/WebUISettingsPanel.swift` and is designed to map closely to the GLKVM WebUI.

### Video

- **Mode**: video processing mode (low-latency oriented).
- **Quality Presets**:
  - Low: `h264_bitrate=500`, `h264_gop=30`, `stream_quality=0`
  - Medium: `h264_bitrate=2000`, `h264_gop=30`, `stream_quality=1`
  - High: `h264_bitrate=5000`, `h264_gop=60`, `stream_quality=2`
  - Ultra-high: `h264_bitrate=8000`, `h264_gop=60`, `stream_quality=3`
  - Insane: `quality=100`, `h264_bitrate=20000`, `h264_gop=60`, `stream_quality=3`
  - Custom: unlocks the advanced streamer controls

- **EDID**:
  - Pick from known-good EDID presets.
  - Or choose “Custom” and paste your own EDID blob.

### Audio

- Audio output toggle.
- Microphone toggle.

**Important:** the UI indicates reconnect is required for audio/mic changes.

---

## Troubleshooting

### “I can’t find my device when scanning”

- Make sure your Mac is on the same network as the KVM.
- Try **Manual Connect…** with the host/IP and port.
- Some networks block mDNS; Overlook also does a best-effort port scan and probes common targets.

### “WebRTC connects but video is blank / unstable”

- Confirm the device’s WebUI works.
- Try toggling reconnect.
- Check the window title stats (bitrate/fps) to confirm frames are arriving.

### “Video Connection Failed” after connecting

- Overlook is connected to the device, but the video could not be set up. The window shows the reason and a **Reconnect** button.
- If it reports HTTP 502 from `/janus/ws`, the device’s WebRTC video service is not running. This happens when **Video → Transfer** is set to “WebRTC (Native)” in the device’s web UI. Switch it to “WebRTC”, then click **Reconnect**. Overlook does not change this setting itself, because an open web UI sets it again.

### “OCR doesn’t detect text”

- Increase stream quality (higher bitrate helps OCR).
- Make the text larger on the remote side.
- Avoid heavy compression artifacts (try High/Ultra-high/Insane).

### “Paste doesn’t work”

- Ensure you’re connected.
- Ensure input capture is active.
- Confirm the remote cursor focuses a text field.
- If the wrong characters appear, set **Remote keyboard layout (paste)** to the remote computer’s layout.

---

## Development notes

### Project structure

- `Overlook/ContentView.swift`
  - Main app UI and fullscreen experience.
- `Overlook/VideoSurfaceView.swift`
  - Hosts the WebRTC video view.
  - Routes mouse/scroll events.
  - Implements OCR selection gestures.
- `Overlook/WebRTCManager.swift`
  - WebRTC peer connection + Janus signaling.
  - Receiver stats collection.
  - Optional audio/mic track.
- `Overlook/InputManager.swift`
  - Keyboard/mouse capture.
  - Local→remote paste and remote keyboard actions (Insert, Ctrl+Alt+Delete).
- `Overlook/RemoteKeyboardShortcuts.swift`
  - Remote keyboard actions, their configurable shortcuts and validation.
  - HID transport via WebSocket to the device.
- `Overlook/OCRManager.swift` + `Overlook/OCRViews.swift`
  - Apple Vision OCR pipeline.
  - Text region overlay + “Recognized Text” sheet.
- `Overlook/GLKVMClient.swift`
  - Device HTTP APIs (streamer params, system config, EDID, HID print, etc.).
- `Overlook/KVMDeviceManager.swift`
  - Discovery, saved devices, authentication.
- `Overlook/MenuBarAgent.swift`
  - Menu bar UI + quick actions.

### Security notes

- The app accepts the self-signed certificates of KVM devices, pinned on first use (see [Certificate pinning](#certificate-pinning)).
- Treat your `auth_token` like a password. Overlook stores it, and a password you choose to remember, only in the macOS Keychain.

---

## License

This project is licensed under the **GNU General Public License v3.0**.

See [`LICENSE.md`](./LICENSE.MD).
