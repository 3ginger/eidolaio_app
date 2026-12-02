# Eidola for iPhone

Open `Eidola.xcodeproj` in Xcode 26 with Swift 6.2 or newer. Select the shared Eidola scheme and an iPhone running iOS 17 or newer. Xcode resolves ClerkKit and ClerkKitUI through Swift Package Manager.

The app uses the existing Clerk instance, bundle identifier `io.eidola.app` and API. The target build settings expose `CLERK_PUBLISHABLE_KEY` and `EIDOLA_API_URL` for a staging environment. Set both to values from the same environment. The public key in the project matches the one shipped in the web client.

## Production API and media

The native app calls `https://api.eidola.io/api`. The Eidola routes run in Vercel project `eidola-native-api`. Supabase project `svoyak-bamberg` holds the `eidola` schema and private `eidola-media` bucket. The mobile client uses its Clerk session for writes. Its bundle contains only public configuration.

Uploads stay private until the API completes OCR and visual moderation. An approved photo receives a stable API link that redirects to a short-lived Supabase Storage URL. The owner can check pending and rejected uploads under Profile → Upload status. The Vercel cron retries pending reviews every five minutes.

## Build

Run this from the `iphone` directory on a Mac with Xcode selected.

```sh
xcodebuild -project Eidola.xcodeproj -scheme Eidola -configuration Debug \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

To run on a device, select the existing Apple Developer team and an iPhone in Xcode. Check that the existing Clerk application allows the iOS bundle identifier and the SDK callback `io.eidola.app://callback`. The **Sign In** button presents the native Clerk authentication form for the existing Eidola instance. ClerkKit manages the local session and obtains tokens for the API. Existing profile and post ownership comes from the Clerk user ID mapped by the backend.

## Verify on iPhone

- Sign in with an existing Apple or Google account, check its username and earlier posts, reopen the app, then sign out and switch accounts.
- Open an older discovery, toggle its drawing, publish a new annotated photo, then reopen it from the profile grid. The API returns separate media links for the original and the composite drawing in `userDrawing.dataUrl`.
- Check a temporary post, a map pin, a chain check-in and a second attempt to join the same chain. Submit both a drawing challenge and a text challenge from a second account.
- Verify likes, comment likes, votes, confession points, notifications and profile changes with a test account. Test destructive moderator actions only against disposable posts in a staging environment.

The API response contract checks can run with a standalone Swift toolchain.

```sh
swiftc Eidola/Models.swift Tests/Contracts.swift -o /tmp/eidola-contracts
/tmp/eidola-contracts
```

## Mac mini build

The manual **iOS simulator** workflow builds Release for the ARM64 iPhone simulator, runs the API contract checks and saves `Eidola-Simulator.zip` as a GitHub Actions artifact. It uses the shared Mac mini queue and requires the repository runner label `eidola-build`. It exercises the original creation steps and live discovery screens and exports screenshots. With repository secret `E2E_TEST_PASSWORD` configured it also signs in as `e2e-test@eidola.io`, opens its profile and checks session restoration. XCTest reports this case as skipped when the secret is missing.

```sh
gh workflow run ios-simulator.yml -R 3ginger/eidolaio_app --ref main
gh run list -R 3ginger/eidolaio_app --workflow ios-simulator.yml --limit 1
```

## TestFlight

Changes under `iphone/` (except Markdown) or the TestFlight workflows pushed to `main` automatically queue **iOS TestFlight**. A small cloud job dispatches the release workflow on `main`, as required by the shared Mac mini hooks. It builds, signs, verifies and uploads the IPA, then waits up to 20 minutes for Apple to report `VALID` and `IN_BETA_TESTING`. The existing `inner` internal testing group automatically receives new builds. This does not submit an App Store release or external beta review.

From a cloud agent or any machine with repository Actions write access, the same complete pipeline can also be started explicitly:

```sh
gh workflow run ios-testflight-build.yml -R 3ginger/eidolaio_app --ref main
gh run list -R 3ginger/eidolaio_app --workflow ios-testflight-build.yml --limit 3
gh run watch RUN_ID -R 3ginger/eidolaio_app --exit-status
```

After pushing iOS changes, follow the automatically created run instead of dispatching a duplicate. Build numbers are selected above every existing Apple build and upload reservation, under the shared queue lock. A successful normal run means that internal TestFlight availability was confirmed; its summary links to the build. Signed IPA, dSYMs, checksums and source/build metadata are retained as an artifact for 14 days. Apple failures or processing timeouts fail the workflow; inspect the status before retrying an uncertain upload.

The `testflight` GitHub environment is restricted to `main` and holds `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_PRIVATE_KEY_P8`, `IOS_DISTRIBUTION_P12_BASE64`, `IOS_DISTRIBUTION_P12_PASSWORD` and `IOS_PROVISION_PROFILE_BASE64`. The profile must be current, include the P12 certificate, identify team `CB6V77L93X` / `io.eidola.app`, and support Sign in with Apple and Associated Domains. Each job imports signing material into a temporary keychain and restores the previous keychain search list and profiles. Upload uses the App Store Connect API, following `ctale`'s working uploader, so no interactive keychain unlock or `altool` session is needed.

The Mac mini must be awake, the `mac-mini-eidola-1` runner online, and the external APFS build disk mounted. Missing storage fails closed. Shared `cleanup-signing.py` must include Eidola's temporary signing files and `eidola-asc`; the hooks recover interrupted signing jobs. Renew expired signing credentials in the environment when necessary.

For an intentional archive without delivery, set `archive_only=true` on the main workflow. **iOS TestFlight upload existing archive** remains available for such a successful run: pass its run ID and build number and `submit=true`. With `submit=false` it only verifies the downloaded IPA locally. Routine releases need neither this second workflow nor a separate upload approval.
