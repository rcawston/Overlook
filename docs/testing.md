# Development checks

Run these commands from the repository root on a Mac with Xcode installed. The project pins WebRTC and Sparkle in `Package.resolved`. The standalone Swift tests use local fixtures.

## Build the app

```bash
for configuration in Debug Release; do
  xcodebuild build -project Overlook.xcodeproj -scheme Overlook \
    -configuration "$configuration" -destination 'generic/platform=macOS' \
    -derivedDataPath .build/Development -onlyUsePackageVersionsFromResolvedFile \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO || exit 1
done
```

The same two configurations run in GitHub Actions. [Xcode workflow](../.github/workflows/objective-c-xcode.yml)

## Run the eleven Swift suites

Paste the following into Bash. Each test executable prints its result and exits with an error on failure. Binaries go into a new temporary directory.

```bash
(
  set -e
  out="$(mktemp -d)"
  shared=(Overlook/{ATXPower,ConnectSheets,GLKVMClient,KVMDeviceManager,JSONValue,RemoteKeyboardShortcuts}.swift)

  check() {
    local name="$1"
    shift
    xcrun swiftc "$@" "Tests/${name}Tests.swift" -o "$out/$name"
    "$out/$name"
  }

  check KeyboardCapture Overlook/{RemoteKeyboardShortcuts,ExclusiveKeyboard}.swift
  check CaptureFrameColor Overlook/CaptureFrame.swift
  check DisplayProfile Overlook/DisplayProfile.swift
  check SessionRecovery Overlook/SessionRecovery.swift
  check DeviceSelection "${shared[@]}" Tests/TestCredentials.swift
  check SessionSafety "${shared[@]}" Tests/TestCredentials.swift Overlook/{ExclusiveKeyboard,WebRTCManager,InputManager}.swift
  check SignIn "${shared[@]}"
  check ATXPower "${shared[@]}"
  check ATXClient "${shared[@]}"
  check SystemConfig "${shared[@]}"
  check VirtualMedia "${shared[@]}" Overlook/VirtualMedia.swift
)
```

The suites cover keyboard capture and clipboard routing, frame color and opacity, display data, reconnect decisions, device selection and preferences, 2FA sign-in and saved passwords, ATX state and requests, device settings saves, and virtual-drive transfers. Device tests use isolated preferences and a fake credential store. The session suite holds HID and paste requests in memory to check disconnect and cancellation while the requests are in flight. The sign-in suite answers device requests in memory and opens a local port for the reachability check. The power and media tests use simulated devices and temporary files. All suites run with your KVM disconnected.

## Check the microphone preference with WebRTC

After the Debug build above, run the session suite again with the pinned WebRTC framework. It exercises the real settings getter and connection path. The fixture checks that the signaling URL is invalid before starting, so no socket opens and the test never needs a microphone or a KVM.

```bash
(
  set -e
  out="$(mktemp -d)"
  framework="$PWD/.build/Development/Build/Products/Debug"
  xcrun clang -fobjc-arc -fmodules -Wno-deprecated-declarations -F "$framework" \
    -c Overlook/WebRTCFactoryBuilder.m -o "$out/builder.o"
  xcrun swiftc -F "$framework" -Xlinker -rpath -Xlinker "$framework" \
    -Xcc -Wno-deprecated-declarations -import-objc-header Overlook/Overlook-Bridging-Header.h \
    Overlook/{ATXPower,ConnectSheets,GLKVMClient,KVMDeviceManager,JSONValue,RemoteKeyboardShortcuts}.swift \
    Overlook/{CoreAudioDevices,WebRTCAudioDevice,WebRTCManager,ExclusiveKeyboard,InputManager}.swift \
    "$out/builder.o" Tests/{TestCredentials,SessionSafetyTests}.swift -o "$out/SessionSafety"
  "$out/SessionSafety"
)
```

## Check in-app updates

After the Release build above, run the following from the repository root.

```bash
bash Tests/check-updates.sh .build/Development
```

The script uses Python 3 and a disposable app with its own preferences and a temporary signing key. It checks manual check availability, opt-in and opt-out, and signatures on the ZIP and feed. It also checks that a mismatched key stops publication. The app reads one signed feed over loopback and verifies that the update changes the menu without showing a window. The test needs no KVM or GitHub credentials and leaves the installed app alone.

The test uses Sparkle’s real alert window to simulate key-window changes, including modifier events without a target window. On a configured build, check both keyboard modes with a connected viewer. Open **Overlook → Check for Updates…** and use Tab or Escape in the update window. The remote should receive no keys. Regular capture resumes when the viewer regains focus. Exclusive capture requires another click on the video.

See [release setup](updates.md) for the final checks on a signed release.

## Check the viewer on a Mac

- Click the video, try ⌘Space in the remote desktop, and press the release shortcut shown in the viewer. Then check that ⌘Space opens the Mac launcher again. Repeat using the built-in keyboard and an external keyboard if available.
- Copy and paste inside a scratch document on the remote. Use **Clipboard → Type Mac Clipboard on Remote** for Mac text, then **Copy Screen Text to Mac…** to select visible text in the opposite direction. Try the second action in **View Only** as well.
- Change a connection’s clipboard shortcut or audio choice, quit and reopen Overlook, and check that connection again. To test reconnect, interrupt a disposable session and restore its network. A manual **Disconnect** should stop retries.

## Check a personal installer

Run `bash scripts/package-local.sh`. The script checks the app signature and both CPU architectures in the app and embedded WebRTC and Sparkle frameworks, then verifies the disk image. It prints the DMG path when finished. [Installation instructions](../README.md#build-and-connect)
