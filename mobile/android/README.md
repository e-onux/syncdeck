# SyncDeck for Android

This first Android build manages OneDrive, Google Drive, Dropbox, Box and HTTPS WebDAV clients. It has cloud-to-cloud copy and comparison profiles. Copy can overwrite changed files at the destination. Comparison uses the engine's check operation without changing files.

The app uses the rclone engine in process. OAuth opens a Custom Tab using the local listener advertised by the engine. Setup verifies the primary OneDrive root before saving a drive ID. Use **Run setup again** to repeat primary drive discovery, or **Sign in again** to renew credentials for the selected drive. The config is in the app's private no-backup directory. This engine revision does not provide Keystore-backed configuration encryption.

Manual and WorkManager runs share a per-profile lock. WorkManager periodic requests are approximate. Long transfers may be interrupted if Android stops the process. The app stores the latest outcome per profile. Device folders, photo backup and cleanup are still pending.

## Build

Use JDK 17, Android SDK 35, and GitHub CLI with read access to the repository's engine release. Set ANDROID_HOME to your SDK directory and JAVA_HOME to your JDK. From mobile/android run

    ./fetch-engine.sh
    ./gradlew testDebugUnitTest assembleDebug

The fetch script checks the SHA-256 digest of the pinned engine-v1.75.2 AAR. The build reuses translations from the iOS catalog and adds Android-specific strings from app/strings.tsv. The debug APK is written to app/build/outputs/apk/debug/app-debug.apk.

## Device checks

- Add a test OneDrive account. Close the Custom Tab during setup, retry, and check that only one sign-in is active. Finish authorization and test the connection.
- Test a second service. Use two disposable folders with separate, non-overlapping paths. Run a comparison before using copy.
- Start two independent profiles. Stop one and confirm the other retains its own progress and finishes. Check the latest results after relaunch.
- Remove a test client and verify its profiles cannot run until repaired.
