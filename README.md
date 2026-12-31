# Overlook

[![Xcode - Build](https://github.com/rcawston/Overlook/actions/workflows/objective-c-xcode.yml/badge.svg)](https://github.com/rcawston/Overlook/actions/workflows/objective-c-xcode.yml)

Overlook is a native macOS remote console for GL.iNet Comet and GLKVM devices. It streams video over WebRTC and sends keyboard and mouse input through the KVM. You can use it over a local network or VPN, even at a login screen or in the BIOS.

**Click the live video to give the remote computer your keyboard and mouse.** Press **Control + Shift + Escape** (the default) to return to your Mac.

[![Overlook controlling an Omarchy desktop with a green capture frame and the release shortcut in the lower-right corner](docs/images/viewer.png)](docs/images/viewer.png)

## How exclusive keyboard capture works

While the colored frame is visible, the remote computer receives your key presses, releases and modifiers. That includes shortcuts macOS usually handles, such as **⌘Space**, **⌘Tab** and **⌘Q**, as well as plain **Escape** when no paste is running. The remote operating system decides what those keys do. The same setup works with your MacBook keyboard or an external keyboard.

The viewer shows your chosen release shortcut. You can also click **Release** or switch away from the viewer to return control to the Mac. In **Settings → Keyboard**, choose a different release shortcut or change the frame’s color and opacity.

By default, **⇧⌘V** types your Mac clipboard on the remote. Press **Escape** to stop a running paste. To turn off the local text-transfer shortcuts, clear them in **Settings → Shortcuts → Clipboard**. Both transfers are still available from the viewer’s Clipboard menu.

## Viewer controls

| Feature | What you can do |
| --- | --- |
| Clipboard shortcuts | Use the remote computer’s usual shortcuts, type text from the Mac, or copy visible remote text back using OCR. Each KVM can have its own text-transfer shortcuts. |
| Connections and recovery | Name saved devices, add another KVM during a session, and choose one to connect at launch. Overlook retries an interrupted session with the same device. |
| Audio | Turn remote sound on or off, adjust its volume, and share the Mac microphone from the toolbar. Overlook remembers these choices for each KVM. |
| Displays | Search 13 EDID presets by resolution, refresh rate, or manufacturer. Inspect a preset or custom EDID before applying it, then verify the profile reported by the KVM. |
| Virtual Media | Move files through the KVM’s USB storage or mount a disk image as a read-only CD/DVD on the remote PC. |
| PC power | With a GL-ATXPC board connected, use one click to press Power, restart the PC, or force it off. |

Use **Clean View** to hide the toolbar and title bar. Switch to **View Only** to watch the remote desktop without sending input. You can still select visible text using [on-device OCR](docs/guide.md#copy-and-paste).

## Device trust

Overlook stores session tokens and any password you choose to remember in the macOS Keychain. On the first successful HTTPS connection, it remembers the device certificate for that address and port. If the certificate changes, Overlook closes any open session to that address. Verify the fingerprint before trusting a replacement. [Sign-in and certificate pinning](docs/guide.md#certificate-pinning)

## Build and connect

1. On a Mac running **macOS 14 or later**, download or clone this repository. Open `Overlook.xcodeproj` in Xcode, choose the **Overlook** scheme, and select **Run**. Xcode resolves the pinned WebRTC and Sparkle packages.
2. Open **Connections → Add Device…**, enter the KVM’s address and port, then select **Connect**. You can also use **Scan** on the local network.
3. Click the remote video to take control. If macOS asks, allow Overlook in **System Settings → Privacy & Security → Accessibility**. Use **Connections → Connect automatically on launch** to choose or clear the startup KVM.

To build a personal installer for an Apple silicon or Intel Mac, run the following from the repository root with Xcode installed.

```sh
bash scripts/package-local.sh
```

The script verifies the app and embedded frameworks, then prints the location of the DMG in `.build/`. Open the DMG and drag **Overlook** to **Applications**. The personal build uses ad hoc signing and has no Apple notarization. Replacing an installed copy can prompt macOS to request Accessibility or Keychain approval again.

## Updating Overlook

In releases with Sparkle enabled, choose **Overlook → Check for Updates…**. You can check without connecting to a KVM. Starting a manual check releases keyboard control so you can use the update window.

Background checks are off by default. Turn them on in **Settings → Updates**. When a new release is available, the menu item changes to **Update Available…** without opening a window over your remote session. You choose when to download, install, and restart Overlook.

If the menu item is missing, install a release with updates enabled from [GitHub Releases](https://github.com/rcawston/Overlook/releases) or rebuild from source. Older releases, local builds, and builds from forks have no update menu by default.

## Keyboard and clipboard

| Where you want the text | What to use |
| --- | --- |
| Between apps on the remote computer | Use that computer’s normal copy and paste keys while the viewer has control. On the pictured Omarchy setup, Mac **⌘** acts as **Super**, so **⌘C** and **⌘V** use the remote clipboard. |
| From the Mac into the remote app | **⇧⌘V** or **Clipboard → Type Mac Clipboard on Remote**. The KVM types plain text into the focused field. This also works at login screens. |
| From the remote screen onto the Mac | **Clipboard → Copy Screen Text to Mac…**. Select visible text and choose **Copy All**. OCR runs on the Mac and also works in View Only. |

Change or clear either transfer shortcut in **Settings → Shortcuts → Clipboard**. Change the release shortcut in **Settings → Keyboard → Return to this Mac**.

### Cancel a running paste

Press **Escape** without modifiers, or click **Cancel** on the progress bar. The bar appears after a short delay and stays hidden in Clean View, where Escape still works. Cancel stops the active request and skips the remaining text. Text already typed stays on the remote. Overlook never retries a paste automatically.

Switching to View Only, disconnecting, or signing in again also cancels a paste. Reconnecting just the video stream keeps the same session.

## Screenshots

Select an image to view it at full size.

| Connections | Clipboard shortcuts |
| --- | --- |
| [![Connected device panel with Add Device, Rename and the automatic launch switch](docs/images/connections.png)](docs/images/connections.png) | [![Clipboard settings showing ⇧⌘V for typing Mac text and menu-only access for copying screen text](docs/images/clipboard.png)](docs/images/clipboard.png) |

| Display profiles | Virtual Media |
| --- | --- |
| [![Display presets filtered to 2560 with the active GLKVM mode marked and an AOC preset selected](docs/images/display-profiles.png)](docs/images/display-profiles.png) | [![Ready virtual drive with file upload, URL import and Mount USB Drive](docs/images/virtual-media.png)](docs/images/virtual-media.png) |

| Quick Audio | Remote PC power |
| --- | --- |
| [![Remote playback enabled at full volume and microphone sharing off](docs/images/audio.png)](docs/images/audio.png) | [![ATX panel with short power, restart and force-off controls](docs/images/pc-power.png)](docs/images/pc-power.png) |

The pictured configuration is a Mac connected to a GL.iNet KVM displaying an Omarchy desktop. The ATX panel can show power off even while the PC is running. Check the remote screen before using a hardware button.

## Guides and development

- Connection setup, keyboard layouts, file sharing, device trust, and troubleshooting. [User guide](docs/guide.md)
- Build verification and the eleven standalone Swift test suites. [Development checks](docs/testing.md)
- Signing keys and the GitHub Releases update feed. [Release setup](docs/updates.md)
- The macOS Debug and Release build jobs. [Xcode workflow](.github/workflows/objective-c-xcode.yml)

## License

Copyright © 2026 Ross Cawston. Overlook is licensed under the [GNU General Public License v3.0](LICENSE.MD).
