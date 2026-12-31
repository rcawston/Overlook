# Overlook user guide

Overlook connects to GL.iNet Comet KVMs over a local network or VPN. You can use the device’s IP address or hostname. [Build and install Overlook](../README.md#build-and-connect)

## Connect a KVM

1. Open **Connections** in the viewer or Settings. Choose **Scan** to search the local network or **Add Device…** to enter a host, port and optional name. For Tailscale, enter the device’s Tailscale IP or MagicDNS name.
2. Select the KVM and click **Connect**. If the device asks you to sign in, check the address in the prompt before entering its password.
3. Click the live video to control the remote computer. The frame and **Release** button indicate that it has your keyboard.

Use **Rename…** to change the displayed name. Spaces and hyphens are supported. Clear the name to restore the automatic label. Adding, renaming or selecting another device leaves the current session open. The **•••** menu lets you forget the selected device or just its saved password.

**Connect automatically on launch** selects one saved KVM. A single saved device becomes the initial default. Turning the switch off saves that decision. Enabling it for a different device moves the startup choice. After a manual **Disconnect**, use **Connect** to resume or reopen the app.

If a working session loses its video, signaling or input connection, Overlook retries the same KVM with increasing intervals. **Reconnect** retries immediately and **Disconnect** stops recovery. If credentials or the certificate need attention, choose **Reconnect** to review the prompt. After recovery, click the video to take keyboard control again.

### Sign-in and device trust

If the device has two-factor authentication (2FA) turned on, the sign-in prompt also asks for the current code from your authenticator app. Connecting with only a password opens that prompt next. The code is never saved. After a refused sign-in the remembered password is kept, because the device does not say whether the password or the code was wrong.

Session tokens are stored in the macOS Keychain. Passwords are saved per device only when you choose **Remember password in Keychain** and sign in successfully. A remembered password prefills the next sign-in prompt. Click **Connect** to send it. Forgetting the device deletes its saved credentials. Older tokens stored in preferences are migrated after a successful Keychain write.

You can also fill the password from Apple Passwords or another password manager. Turn it on in **System Settings > General > AutoFill & Passwords**, then use AutoFill in the password field. macOS does not know which device you are signing in to, so you may have to search for its entry. macOS may not offer the 2FA code. Copy it from your password manager and paste it.

#### Certificate pinning

On the first successful HTTPS connection to a host and port, Overlook records the device certificate’s SHA-256 fingerprint. Subsequent API, keyboard and streaming connections to that address must present the same certificate. A different certificate opens **Device Certificate Changed** before credentials are sent. An open session to that address closes immediately, including when you choose **Cancel**. A firmware update or device reset can cause a change. Verify the fingerprint with the device before choosing **Trust New Certificate**. On a GLKVM with SSH access, the following command prints the device fingerprint.

```sh
openssl x509 -in /etc/kvmd/user/ssl/server.crt -noout -fingerprint -sha256
```

The dialog shows the first and last four bytes of the fingerprint. Forgetting a device removes its pin. Plain HTTP connections on ports 80 and 8080 carry credentials unencrypted. Use HTTPS when connecting over an untrusted network.

## Control the remote computer

Exclusive keyboard capture is on by default. Click the video to pass keys including **⌘Space**, **⌘Tab**, **⌘Q** and bare Escape to the remote. During a paste, bare Escape cancels the transfer. Press **Control + Shift + Escape** or click **Release** to return to the Mac. The viewer always shows your selected shortcut. Under **Settings → Keyboard**, use **Return to this Mac** to change it, or **Capture frame color** to choose a color and opacity.

macOS requires **System Settings → Privacy & Security → Accessibility** for exclusive capture. Enable the installed copy of Overlook, then click the video again. Standard controls are available by turning off **Exclusive keyboard capture**. Losing focus, opening a panel or disconnecting releases captured input.

### Copy and paste

| Task | Action |
| --- | --- |
| Copy or paste between apps on the remote | Use the remote OS and focused app’s normal keys. Command maps to Super on Linux. Control and Control + Shift combinations also reach the guest. |
| Send Mac text to the remote | Use **⇧⌘V** during keyboard capture or choose **Clipboard → Type Mac Clipboard on Remote**. Focus the destination field first. |
| Copy visible remote text to the Mac | Choose **Clipboard → Copy Screen Text to Mac…**. Click a small region or drag a rectangle, review the recognized text and choose **Copy All**. |

Transfers from the Mac type plain text through the KVM. The remote clipboard keeps its contents. Leading and trailing whitespace is trimmed. Internal line breaks act like Return, including in a terminal. Long text is sent in consecutive chunks of up to 500 characters.

Press **Escape** without modifiers or click **Cancel** on the progress bar to stop typing, even within a chunk. The progress bar appears after a short delay. It stays hidden in Clean View, where Escape still works. Releasing control, entering View Only, disconnecting, or signing in again also cancels the paste. A video reconnect within the same session can continue the paste. Text already typed remains on the remote. Canceling is silent and sends no further chunks.

If symbols or letters come out wrong, select the remote keyboard layout under **Settings → Keyboard → Paste layout**. **Automatic** uses the KVM keymap. Selecting a layout can skip a network request on each paste.

Both text-transfer shortcuts are configurable per KVM under **Settings → Shortcuts → Clipboard**. Clear a shortcut to use its menu item only. Screen-text copying starts as a menu action and also works in **View Only**. OCR runs on the Mac. Larger text and a sharper stream generally produce better results. Insert and Ctrl+Alt+Delete can have separate shortcuts in standard capture mode.

## Viewer and display

- **Connections → Stream details** shows frame rate, resolution, latency, bitrate, jitter, decoding, packet loss and round-trip measurements. Click anywhere on the **Stream details** row.
- **Clean View** hides the title bar and toolbar for sharing a window. With keyboard control released, press **⌃⌘C** or use **View → Clean View** to restore the controls. Video and the connection continue during the switch.
- **View Only** pauses remote keyboard, mouse and typed-paste input. You can still select text with OCR or drag the video to move the window. Toggle it from the toolbar or with **⇧⌘M** while shortcuts are local. A new device starts in Control mode.
- **Fit** resizes the window to the guest video within the available screen space. **Window → Window Size** offers **0.25×** to **2×**. At **1×**, one video pixel maps to one display pixel. Local window resizing preserves the remote resolution.
- In a narrow window, open **… Controls** for commands with hidden labels. In full screen, move the pointer to the top edge.

Open **Settings → Video → Choose Profile…** to change the display the remote computer detects. Search for a resolution, refresh rate or manufacturer. The chooser marks the active profile. Select a preset and choose **Apply Profile** when ready. Custom EDID accepts hexadecimal data and validates each block. Overlook reads the result back from the KVM. Applying can briefly interrupt video.

Video settings include Low latency and Smart processing and quality presets from Low to Maximum. Custom exposes the streamer parameters. Other settings cover mouse tracking, scrolling, appearance and KVM hardware. Use the sidebar search to find a control. **Reset Input and Video…** restarts KVM services after confirmation. The viewer’s **Power** button controls the remote PC.

## Audio

Open **Audio** in the toolbar to turn remote playback on or off, change volume, or share the Mac microphone. macOS asks for microphone access the first time you enable sharing. Each KVM remembers playback, volume and microphone sharing. A new KVM starts with playback and microphone sharing off. If no KVM is selected, only the controls you change apply to the next KVM you select or connect to. You can change them again before connecting. Disconnecting ends the audio session.

The input and output device selections apply across this Mac. After plugging in a headset, open **Settings → Audio → Refresh Devices**. Choose **Reconnect Stream** to apply a different input or output device to the current session.

## Virtual Media

Open **Virtual Media** in a connected viewer in Control mode. The panel shows the KVM’s storage and files. USB Storage or CD-ROM must be enabled in the device firmware for the corresponding mount option.

1. Drag files into the panel or choose **Choose Files…**. Zip a folder first. **Import from URL…** accepts a direct HTTPS file link and downloads it through the Mac. Uploads run one at a time.
2. Choose **Mount USB Drive…** to present the whole drive to the remote PC. Work with the files on that PC as you would with a USB stick.
3. When finished, eject the drive on the remote PC and choose **Stop Sharing…** in Overlook. You can then add more files from the Mac or download files created by the remote. Closing the panel leaves a mounted drive attached.

For an optical image, choose **Mount Image…** beside an ISO, IMG or BIN. The remote sees a read-only CD/DVD. Choose **Eject Image…** when finished. While the drive is exported or busy, file editing from the Mac is disabled. The trash button asks for confirmation before deleting a file. If a transfer stops or a reply is lost, refresh the list before repeating the action.

## ATX power and restart

Open **Power** in a connected viewer to see the ATX board and target KVM. **Refresh** reads the board. The available buttons reproduce the PC’s hardware switches. [GL.iNet ATX board guide](https://docs.gl-inet.com/kvm/en/user_guide/gl-atx-board/)

| Button | Effect |
| --- | --- |
| **Press Power** | Sends a short press. It starts an off PC. On a running PC, the operating system decides what to do. |
| **Restart** | Presses the reset switch once. The PC may reboot immediately and lose unsaved work. |
| **Force Off** | Holds the power button to force shutdown. Unsaved work can be lost. |

Each click sends one command after Overlook checks that the same KVM session is active and the board is ready. The power indicator is the board’s reading. It can say **off** while the PC is running. An enabled, idle board permits all three buttons, including at the remote login screen. View Only disables power writes. An accepted request means the board queued the press. Check the video for the physical result. A lost reply calls for a status refresh before another press.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Scan finds no KVM | Confirm the Mac can reach the device. Some networks block discovery. Use **Connections → Add Device…** and enter its address directly. |
| Video is blank or unstable | Open the device’s own console and check **Connections → Stream details** in Overlook. Use **Reconnect** when the stream has stopped. |
| The video connection reports HTTP 502 at `/janus/ws` | On affected firmware, open the device’s web console and change **Video → Transfer** from **WebRTC (Native)** to **WebRTC**, then reconnect. |
| The Mac launcher still opens | Click the video, look for the capture frame and check Accessibility permission for the installed copy. |
| Typed paste produces the wrong characters | Give the remote field focus and match **Paste layout** to the remote computer’s keyboard. |
| Screen text is hard to recognize | Increase the remote text size or stream quality, then select a smaller region. |
