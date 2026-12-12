# Overlook

Overlook is a native macOS viewer for GL.iNet Comet KVMs. I built this fork for **exclusive keyboard capture**. I wanted to keep **⌘Space** bound to Raycast on my Mac and send those same keys to my remote Linux desktop whenever I clicked into the viewer. [Ross Cawston’s original Overlook](https://github.com/rcawston/Overlook)

**Click the live video to give the remote computer your keyboard and mouse.** Press **Control + Shift + Escape** (the default) to return to your Mac.

[![Overlook controlling an Omarchy desktop with a green capture frame and the release shortcut in the lower-right corner](docs/images/viewer.png)](docs/images/viewer.png)

## How exclusive keyboard capture works

While the colored frame is visible, the remote computer receives your key presses, releases and modifiers. That includes shortcuts macOS usually handles, such as **⌘Space**, **⌘Tab** and **⌘Q**, as well as plain **Escape**. The remote operating system decides what those keys do. The same setup works with your MacBook keyboard or an external keyboard.

The viewer shows your chosen release shortcut. You can also click **Release** or switch away from the viewer to return control to the Mac. In **Settings → Keyboard**, choose a different release shortcut or change the frame’s color and opacity.

By default, **⇧⌘V** types your Mac clipboard on the remote. To keep only the release shortcut local during capture, clear the text-transfer shortcuts in **Settings → Shortcuts → Clipboard**. Both transfers are still available from the viewer’s Clipboard menu.

## What this fork adds

| Feature | What you can do |
| --- | --- |
| Clipboard shortcuts | Use the remote computer’s usual shortcuts, type text from the Mac, or copy visible remote text back using OCR. Each KVM can have its own text-transfer shortcuts. |
| Connections and recovery | Name saved devices, add another KVM during a session, and choose one to connect at launch. Overlook retries an interrupted session with the same device. |
| Audio | Turn remote sound on or off, adjust its volume, and share the Mac microphone from the toolbar. Overlook remembers these choices for each KVM. |
| Displays | Search 13 EDID presets by resolution, refresh rate, or manufacturer. Inspect a preset or custom EDID before applying it, then verify the profile reported by the KVM. |
| Virtual Media | Move files through the KVM’s USB storage or mount a disk image as a read-only CD/DVD on the remote PC. |
| PC power | With the GL-ATXPC board connected, send a short power press, hardware reset, or long power press. Each action asks for confirmation. |

The original project provides WebRTC streaming, keyboard and mouse input, typed paste, on-device OCR, Clean View, View Only, and Keychain integration. This fork adds the controls and workflows above. [Upstream README](https://github.com/rcawston/Overlook#readme)

## Build and connect

1. On a Mac running **macOS 14 or later**, download or clone this repository. Open `Overlook.xcodeproj` in Xcode, choose the **Overlook** scheme, and select **Run**. Xcode resolves the pinned WebRTC package.
2. Open **Connections → Add Device…**, enter the KVM’s address and port, then select **Connect**. You can also use **Scan** on the local network.
3. Click the remote video to take control. If macOS asks, allow Overlook in **System Settings → Privacy & Security → Accessibility**. Use **Connections → Connect automatically on launch** to choose or clear the startup KVM.

To build a personal installer for an Apple silicon or Intel Mac, run the following from the repository root with Xcode installed.

```sh
bash scripts/package-local.sh
```

The script verifies the app and embedded framework, then prints the location of the DMG in `.build/`. Open the DMG and drag **Overlook** to **Applications**. The personal build uses ad hoc signing, has no Apple notarization, and shares the original app’s bundle identifier. Replacing an installed copy can prompt macOS to request Accessibility or Keychain approval again. Ross’s published downloads contain the upstream edition. [Official upstream releases](https://github.com/rcawston/Overlook/releases)

## Keyboard and clipboard

| Where you want the text | What to use |
| --- | --- |
| Between apps on the remote computer | Use that computer’s normal copy and paste keys while the viewer has control. On the pictured Omarchy setup, Mac **⌘** acts as **Super**, so **⌘C** and **⌘V** use the remote clipboard. |
| From the Mac into the remote app | **⇧⌘V** or **Clipboard → Type Mac Clipboard on Remote**. The KVM types plain text into the focused field. This also works at login screens. |
| From the remote screen onto the Mac | **Clipboard → Copy Screen Text to Mac…**. Select visible text and choose **Copy All**. OCR runs on the Mac and also works in View Only. |

Change or clear either transfer shortcut in **Settings → Shortcuts → Clipboard**. Change the release shortcut in **Settings → Keyboard → Return to this Mac**.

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
- Build verification and the eight standalone Swift test suites. [Development checks](docs/testing.md)
- The macOS Debug and Release build jobs. [Xcode workflow](.github/workflows/objective-c-xcode.yml)

## License

Copyright © 2026 Ross Cawston. Modified by Daniel Martuszewski on December 11, 2026. Overlook and this fork are licensed under the GNU General Public License v3.0. [License](LICENSE.MD)
