# Releasing Overlook with Sparkle

The [signed release workflow](../.github/workflows/release.yml) publishes the notarized `Overlook.zip` and a signed `appcast.xml` on the same GitHub Release. Each feed contains one release, its notes, and a link to the ZIP for that specific tag. There is no separate website or service to run.

Once the first configured release is live, Sparkle checks `https://github.com/rcawston/Overlook/releases/latest/download/appcast.xml`.

## One-time setup for the maintainer

Keep the existing Developer ID signing and Apple notarization credentials. Sparkle uses a separate Ed25519 key pair to sign the feed and the final ZIP. Only the release maintainer needs this pair. Contributors can [test with temporary keys](testing.md#check-in-app-updates).

1. From the repository root, resolve the pinned Sparkle tools and create a key for Overlook in your login Keychain. Running the command again with the same account looks up the existing key.

   ```sh
   xcodebuild -resolvePackageDependencies -project Overlook.xcodeproj -scheme Overlook \
     -onlyUsePackageVersionsFromResolvedFile -clonedSourcePackagesDirPath "$PWD/.build/SourcePackages"
   tools="$PWD/.build/SourcePackages/artifacts/sparkle/Sparkle/bin"
   "$tools/generate_keys" --account Overlook
   "$tools/generate_keys" --account Overlook -p
   ```

2. In the upstream repository, open **Settings → Secrets and variables → Actions**. Under **Variables**, add `SPARKLE_PUBLIC_KEY` with the single base64 line from `-p`. The release workflow embeds this public key in the app.
3. Use `"$tools/generate_keys" --account Overlook -x /path/to/private/backup` to export the private key to a protected file outside the checkout. Under **Secrets**, add `SPARKLE_PRIVATE_KEY` with the file's contents. Keep a secure backup. Never put this value in a variable, build setting, log, or commit.

Set both entries before tagging a release. Without the public variable, the workflow keeps producing ZIP-only releases. Once people rely on the feed, keep publishing it with every stable release and retain the same signing key. A missing or mismatched private key stops publication when the public key is configured.

## Publishing and verifying a release

1. Increase the target's **Build** (`CURRENT_PROJECT_VERSION`) above the previous release. Sparkle compares this number. Update **Version** (`MARKETING_VERSION`) to match the release, then tag it using the existing `v1.2.3` convention.
2. Check the **Signed Release** run. After notarization and stapling, it creates the final ZIP, embeds GitHub's generated release notes in the feed, and verifies both signatures. Changing either file afterward invalidates its signature.
3. Confirm that GitHub marks the release as **Latest**, both assets are present, and the latest feed links to this tag's ZIP. The first release with Sparkle needs a manual installation for people running older builds.
4. On the next release, use **Overlook → Check for Updates…** from the previous signed version. Check the notes, install, and confirm the new version after relaunch. Check that **Settings → Updates** stays off until you opt in. With background checks on, an available update should change the menu without taking keyboard focus from the viewer.

If publication fails, fix the configuration and rerun the workflow for the tag. If you need to withdraw a release, mark the previous working release with a signed feed as **Latest**. Publish a corrected build with a higher build number for users who already installed it.

Local builds, Debug builds, and builds from forks leave the updater disabled by default.
