#!/bin/bash
# Use the built plist and the real updater in a temporary app without the KVM client.
set -euo pipefail
cd "$(dirname "$0")/.."
derived=${1:-.build/Development}
products="$derived/Build/Products/Release"
tools="$derived/SourcePackages/artifacts/sparkle/Sparkle/bin"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
contents="$temp/Overlook.app/Contents"
plist="$contents/Info.plist"
mkdir -p "$contents/MacOS" "$temp/release"
ditto "$products/Sparkle.framework" "$contents/Frameworks/Sparkle.framework"
cp "$products/Overlook.app/Contents/Info.plist" "$plist"
plutil -replace CFBundleIdentifier -string "org.overlook.tests.$(uuidgen)" "$plist"
xcrun swiftc -F "$products" -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    Overlook/{AppUpdates,ExclusiveKeyboard,RemoteKeyboardShortcuts}.swift \
    Tests/AppUpdatesTests.swift -o "$contents/MacOS/Overlook"
codesign --force --sign - "$temp/Overlook.app"
"$contents/MacOS/Overlook" --unconfigured

# Sparkle accepts a base64-encoded Ed25519 seed. This pair never enters the Keychain.
xcrun swift -e 'import Foundation
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedData().write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print(key.publicKey.rawRepresentation.base64EncodedString())' "$temp/key" > "$temp/public"
export GITHUB_REPOSITORY=fixture/Overlook GITHUB_REF_NAME=v1.2.3
plutil -replace SUPublicEDKey -string "$(cat "$temp/public")" "$plist"
plutil -replace SUFeedURL -string "https://github.com/$GITHUB_REPOSITORY/releases/latest/download/appcast.xml" "$plist"
codesign --force --sign - "$temp/Overlook.app"
codesign --verify --deep --strict "$temp/Overlook.app"
"$contents/MacOS/Overlook"

ditto -c -k --keepParent "$temp/Overlook.app" "$temp/release/Overlook.zip"
echo "Example release notes" > "$temp/release/Overlook.md"
mkdir "$temp/mismatch"
cp "$temp/release/Overlook.zip" "$temp/mismatch/"
if SPARKLE_PRIVATE_KEY="$(openssl rand -base64 32)" bash scripts/generate-appcast.sh \
    "$tools" "$temp/mismatch" > "$temp/mismatch.log" 2>&1; then
    echo "Release signing accepted a mismatched key." >&2
    exit 1
fi
echo "Rejected a mismatched signing key."
SPARKLE_PRIVATE_KEY="$(cat "$temp/key")" bash scripts/generate-appcast.sh "$tools" "$temp/release"
feed="$temp/release/appcast.xml"
test "$(xmllint --xpath 'string(/rss/channel/item/enclosure/@url)' "$feed")" = \
    "https://github.com/fixture/Overlook/releases/download/v1.2.3/Overlook.zip"
test "$(xmllint --xpath 'string(/rss/channel/*[local-name()="bundleIdentifier"])' "$feed")" = \
    "$(plutil -extract CFBundleIdentifier raw "$plist")"
test "$(xmllint --xpath 'string(/rss/channel/item/*[local-name()="version"])' "$feed")" = \
    "$(plutil -extract CFBundleVersion raw "$plist")"
test "$(xmllint --xpath 'contains(/rss/channel/item/description, "Example release notes")' "$feed")" = true
echo "Signed feed, release URL, bundle identity and build number passed."

# Sparkle requires HTTP(S). Serve only the fixture feed on an ephemeral loopback port.
plutil -replace CFBundleVersion -string 0 "$plist"
plutil -replace CFBundleShortVersionString -string 0.1 "$plist"
python3 - "$feed" "$contents" <<'PY'
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import subprocess, sys, threading

feed, contents = map(Path, sys.argv[1:])
data = feed.read_bytes()

class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.split("?")[0] != "/appcast.xml":
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "application/xml")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

with HTTPServer(("127.0.0.1", 0), Fixture) as server:
    url = f"http://127.0.0.1:{server.server_port}/appcast.xml"
    subprocess.run(["plutil", "-replace", "SUFeedURL", "-string", url, contents / "Info.plist"], check=True)
    subprocess.run(["codesign", "--force", "--sign", "-", contents.parent], check=True)
    threading.Thread(target=server.handle_request, daemon=True).start()
    subprocess.run([contents / "MacOS/Overlook", "--scheduled"], check=True, timeout=30)
PY
