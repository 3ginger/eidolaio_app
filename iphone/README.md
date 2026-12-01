# Eidola for iPhone

Open `Eidola.xcodeproj` in Xcode 26 with Swift 6.2 or newer. Select the shared Eidola scheme and an iPhone running iOS 17 or newer. Xcode resolves ClerkKit and ClerkKitUI through Swift Package Manager.

The app uses the existing Clerk instance, bundle identifier `io.eidola.app` and API. The target build settings expose `CLERK_PUBLISHABLE_KEY` and `EIDOLA_API_URL` for a staging environment. Set both to values from the same environment. The public key in the project matches the one shipped in the web client.

## Build

Run this from the `iphone` directory on a Mac with Xcode selected.

```sh
xcodebuild -project Eidola.xcodeproj -scheme Eidola -configuration Debug \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

To run on a device, select the existing Apple Developer team and an iPhone in Xcode. Check that the existing Clerk application allows the iOS bundle identifier and the SDK callback `io.eidola.app://callback`. The **Continue to Eidola** button opens the existing Clerk Account Portal through a system authentication session. ClerkKit manages the local session and obtains tokens for the API. Existing profile and post ownership comes from the Clerk user ID mapped by the backend.

## Verify on iPhone

- Sign in with an existing Apple or Google account, check its username and earlier posts, reopen the app, then sign out and switch accounts.
- Open an older discovery, toggle its drawing, create a new annotated photo and check it from the web client. New posts store a separate original and a composite preview in the web client's existing `userDrawing.dataUrl` field.
- Check a temporary post, a map pin, a chain check-in and a second attempt to join the same chain. Submit both a drawing challenge and a text challenge from a second account.
- Verify likes, comment likes, votes, confession points, notifications and profile changes with a test account. Test destructive moderator actions only against disposable posts in a staging environment.

The API response contract checks can run with a standalone Swift toolchain.

```sh
swiftc Eidola/Models.swift Tests/Contracts.swift -o /tmp/eidola-contracts
/tmp/eidola-contracts
```

## Mac mini build

The manual **iOS simulator** workflow builds Release for the ARM64 iPhone simulator, runs the API contract checks and saves `Eidola-Simulator.zip` as a GitHub Actions artifact. It uses the shared Mac mini queue and requires the repository runner label `eidola-build`. Start it once the workflow is on the default branch and the listener is online.

```sh
gh workflow run ios-simulator.yml -R 3ginger/eidolaio_app --ref main
gh run list -R 3ginger/eidolaio_app --workflow ios-simulator.yml --limit 1
```
