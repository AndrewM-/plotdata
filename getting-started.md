# Getting Started — Developer Setup

Quick checklist for working in this workspace. Run these once after cloning or
after opening the workspace fresh.

## 1. First-time setup

```bash
cd plotdata
flutter pub get          # build outputs and .dart_tool are not in the repo
```

- **Verify `PUB_CACHE`.** It must point at `E:\PubCache` (machine-wide user env
  var). Check with `echo $env:PUB_CACHE` (PowerShell). Required because Kotlin
  incremental compilation breaks if the project and the pub cache sit on
  different drives.
- **Signing files for release builds.** `plotdata/android/key.properties` and
  `plotdata/android/upload-keystore.jks` are **gitignored** and not in the repo.
  They must be present locally to produce a signed release APK. **Never commit
  them.**
- *(Optional)* Regenerate the graphify code graph: `graphify update .`

## 2. Building

The Android build redirect is automatic (committed in
`plotdata/android/build.gradle.kts`): Gradle builds on `C:/FlutterBuild/plotdata`
(NTFS) and the final APK is copied back to
`plotdata/build/app/outputs/flutter-apk/`. No manual steps.

```bash
flutter run -d <device-id>     # debug on a connected device
flutter build apk              # signed release (needs key.properties)
```

## 3. Committing and pushing

- Branch **`main`** tracks `origin/main` (`github.com/AndrewM-/plotdata`).
- Workflow: `git add -A` → `git commit -m "..."` → `git push`.
- **Run `git push` in an interactive terminal.** Git Credential Manager opens a
  browser to sign in; the `127.0.0.1 ... ERR_CONNECTION_REFUSED` page that may
  appear *after* you approve is harmless — the token was already captured.
- Do **not** commit: keystores / `key.properties` (already ignored), species
  data (`*.csv`), or anything from the private design docs.

## 4. Version bumps

Bump the version once per working session (use the `bump-version` skill or edit
`plotdata/pubspec.yaml`).
