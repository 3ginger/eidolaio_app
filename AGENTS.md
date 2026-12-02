# Eidola iOS delivery

The native iPhone app is `iphone/`. Its bundle is `io.eidola.app`, Apple team `CB6V77L93X`.

The owner authorized automatic internal TestFlight delivery after iOS changes reach `main`. Follow `iphone/README.md`: a push starts the entire build/sign/upload/status pipeline. Watch that run; do not start a duplicate or stop after archiving. For a release without a source change, dispatch `ios-testflight-build.yml` on `main` once and wait for its result. The workflow obtains the next unused build number from Apple. A normal successful run confirms internal TestFlight availability. Use `archive_only=true` only when the user requests an archive without upload. App Store publication and external beta review are separate actions.

All heavy Apple builds use the shared Mac mini Actions queue and verified external APFS storage. Never run Xcode builds directly in an agent shell, bypass the queue, or fall back to an internal workspace. Signing credentials stay in the `testflight` environment. Temporary signing must restore the pre-job keychain search list and changed profiles; never broadly delete owner profiles or commit credentials. Inspect staged files for secrets before pushing.
