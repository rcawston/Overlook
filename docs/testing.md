# Development checks

Run these commands from the repository root on a Mac with Xcode installed. The project pins WebRTC in `Package.resolved`. The app build uses that package. The standalone Swift tests use local fixtures.

## Build the app

```bash
for configuration in Debug Release; do
  xcodebuild build -project Overlook.xcodeproj -scheme Overlook \
    -configuration "$configuration" -destination 'generic/platform=macOS' \
    -onlyUsePackageVersionsFromResolvedFile \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO || exit 1
done
```

The same two configurations run in GitHub Actions. [Xcode workflow](../.github/workflows/objective-c-xcode.yml)

## Run the eight Swift suites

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
  check DeviceSelection "${shared[@]}"
  check ATXPower "${shared[@]}"
  check ATXClient "${shared[@]}"
  check VirtualMedia "${shared[@]}" Overlook/VirtualMedia.swift
)
```

The suites cover keyboard capture and clipboard routing, frame color and opacity, display data, reconnect decisions, device selection and preferences, ATX state and requests, and virtual-drive transfers. The power and media tests use in-memory devices and temporary files. They can run with your KVM disconnected.

## Check the viewer on a Mac

- Click the video, try ⌘Space in the remote desktop, and press the release shortcut shown in the viewer. Then check that ⌘Space opens the Mac launcher again. Repeat using the built-in keyboard and an external keyboard if available.
- Copy and paste inside a scratch document on the remote. Use **Clipboard → Type Mac Clipboard on Remote** for Mac text, then **Copy Screen Text to Mac…** to select visible text in the opposite direction. Try the second action in **View Only** as well.
- Change a connection’s clipboard shortcut or audio choice, quit and reopen Overlook, and check that connection again. To test reconnect, interrupt a disposable session and restore its network. A manual **Disconnect** should stop retries.

## Check a personal installer

Run `bash scripts/package-local.sh`. The script checks the app signature and both CPU architectures in the app and embedded WebRTC framework, then verifies the disk image. It prints the DMG path when finished. [Installation instructions](../README.md#build-and-connect)
