# LIME 7 for macOS: Xcode Cloud build and .pkg installer

## Goal

Xcode Cloud archives the LIME 7 input method from branch `lime7`, makes a signed and notarized `.pkg`, and commits it
to branch `lime7` as `installer/LIME7-macOS.pkg`. A local script makes the same `.pkg` unsigned, without secrets.

## Design

### Project

The Mac has its own XcodeGen project: `LimeIME-macOS/project.yml` and the generated
`LimeIME-macOS/LimeMac.xcodeproj` (scheme `LIME-macOS`). Nothing under `LimeIME-iOS` changes.

```sh
cd LimeIME-macOS && xcodegen generate
```

Run this after a change to `project.yml` or after a new file in `Sources/LIME`, and commit the project.
Xcode Cloud needs `LimeMac.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` in git;
it has the same pins as the iPhone (GRDB 6.29.3, ZIPFoundation 0.9.20).

The project has one target, the app, with the sources of `Sources/LIME`. Its libraries `LimeMacCore`, `LimeIME`
and `CandidateUI` are the targets of `Package.swift`, which lists them as products for this. So no target is
defined twice and no source file is copied; `Sources/LimeIME` keeps its links to `LimeIME-iOS/Shared`.
`Package.swift` stays in use for `swift test` and `scripts/build_macos.sh`.

### Developer team

The project files have no developer team ID. `LimeIME-macOS/Signing.xcconfig` includes the file
`LimeIME-macOS/Local.xcconfig`, which git ignores and which is optional: without it the project builds, and so does
the unsigned package. In Xcode Cloud, `ci_post_clone.sh` writes that file.

### Bundle

The app has the `Info.plist`, identifier `org.limeime.inputmethod.LIME`, menu icon, `lime.db` and `版權說明.md`
of `scripts/build_macos.sh`. Both builds call `scripts/macos_resources.sh` for the resources, and
`scripts/build_macos_core.sh` for lime-core (arm64 and x86_64). There is one `lime.db`, that of LIME 7 on a
phone: `scripts/phone_database.py` makes it in `LimeIME-iOS/Model` (or give the folder in `LIME7_MODEL`). It has
the language model and no input table. The user downloads the tables, 大易 too, on the 輸入法 page. An existing
user database stays. The app also has `emoji.bin` of lime-core.

Differences from the `build_macos.sh` bundle:

- Xcode adds its usual keys to `Info.plist` (`DT...`, `CFBundleSupportedPlatforms`, `BuildMachineOSBuild`) and
  `Contents/PkgInfo`.
- Xcode adds the resource bundles of GRDB and ZIPFoundation (their privacy manifests).
- Xcode strips the symbols of the executable.
- The hardened runtime is on, because notarization needs it. There are no entitlements and no sandbox.

### Installer

`scripts/build_macos_pkg.sh` makes the package with `pkgbuild`. It installs `LIME.app` into
`/Library/Input Methods`: this is the normal place for a package, it serves every account, and a package for the
user folder depends on the choice of destination in Installer. The bundle is not relocatable, so Installer does
not follow another copy of LIME.app.

A package always replaces the installed `LIME.app`, whatever its version, and no other copy on the disk.

`LimeIME-macOS/Installer/postinstall`:

1. A copy in `~/Library/Input Methods` of the signed-in user (from `LIME.zip`) has the same identifier.
   It is renamed to `LIME-replaced-<time>.app-backup` in the same folder. Nothing is deleted.
2. A running LIME gets `SIGTERM`. It writes the waiting learned words, then ends.
3. It runs `LIME --register` as root and as the signed-in user, so that Input Sources lists LIME without a new
   login (#454). The list of Keyboard settings comes from the cache of the system, which needs the root call.
4. If LIME was not running, it ends the signed-in user's `imklaunchagent`, and macOS starts a new one. The old
   one could not start a LIME that was installed after the login (`LaunchInputMethod() Error, status=-50`).
   Another input method in an open app can then compose its next word wrong.
5. It starts LIME, if macOS has not started it meanwhile: macOS does not start it for the apps that are open. LIME
   shows the setup guide if it is not yet an input source (first installation), else no window. A second `open` of a
   running LIME is a reopen, which always shows the guide, so the script does not send one. With no one signed in,
   steps 4 and 5 are left out.

The package is a product package (`productbuild`): its last page says to log out and in if LIME is not listed.

The installer does not read or change `~/Library/Application Support/LIME`.

### Xcode Cloud

`LimeIME-macOS/ci_scripts/`:

- `ci_post_clone.sh`: for an archive, checks that all secrets are there. Installs `rustup` with Homebrew and the
  pinned Rust, gets the submodule `native/lime-core`, and runs `scripts/phone_database.py`.
- `ci_pre_xcodebuild.sh`: for the archive of `LIME-macOS` only, writes `CI_BUILD_NUMBER` into `CFBundleVersion` of
  `Info.plist` before the build, so before signing. In git the number is 0, and so it is in a local build.
- `ci_post_xcodebuild.sh`: acts only for the macOS archive of `LIME-macOS`. It takes
  `CI_DEVELOPER_ID_SIGNED_APP_PATH`, builds the package, signs it with the Developer ID Installer identity from a
  temporary keychain, notarizes it, staples it and commits it. It stops if `CFBundleVersion` of the app is not
  `CI_BUILD_NUMBER`.
- `build_macos_pkg.sh` and `postinstall` there are symbolic links. Apple says that the source code may not be
  there when a custom script runs, and that linked files are.
- `secrets.sh`: the names of the variables.

The iPhone has its own `ci_post_clone.sh` (branch `lime7`). The few lines that install `rustup` are in both;
`scripts/build_lime_core.py tools` knows only the Android and iPhone targets, so the Mac names its own.

A missing variable stops the build with its name. There is no unsigned fallback. Values are never printed.

A nightly is not a release: the script creates no GitHub release, draft or tag. It replaces
`installer/LIME7-macOS.pkg` on `lime7` of `lime-ime/limeime` (`LIME_RELEASE_REPOSITORY` names another repository)
through the Git data API, with the token `LIME_RELEASE_TOKEN` (Contents: read and write). The owner of the token is
the author and committer. The commit message has the version, build number, source commit and SHA-256; the log has
the new commit and SHA-256. If `lime7` moves during the run, the script commits on the new tip; it never forces.
Each API error fails the build.

The commit changes only the package and ends with `[ci skip]`, so that it starts no Xcode Cloud build and no GitHub
Actions run. Xcode Cloud deletes the files of custom scripts and does not put them into its artifacts, so the script
must deliver the package.

## What stays unchanged

`LimeIME-iOS` (project, scripts, build), the shared sources, the database format,
`Install.command`, the features of the app, the GitHub workflows.

## Tests

Local, without secrets and without an installation:

```sh
scripts/build_macos_pkg.sh                                      # build/macos/LIME-<version>-unsigned.pkg
pkgutil --payload-files build/macos/LIME-*-unsigned.pkg
scripts/build_macos.sh
```

`JOBS=2` limits the build jobs of `build_macos_pkg.sh`.

In a virtual machine, later: new installation; installation over the `LIME.zip` copy; upgrade while LIME runs;
learned words and settings stay.

## Apple documentation

Read: "Writing custom build scripts" and "Environment variable reference".

Documented:

- `CI_DEVELOPER_ID_SIGNED_APP_PATH` is the exported app, signed with the Developer ID certificate, for Mac apps
  outside the Mac App Store.
- Xcode Cloud needs an app record, except for frameworks.
- The place and names of `ci_scripts`, and symbolic links in it. Secret values are hidden in logs. Files of
  custom scripts are not artifacts. `ci_post_xcodebuild.sh` runs after a failed build. No `sudo`. Homebrew is
  available. A flat installer package can be notarized and stapled.

Not documented; only the first build shows it:

- When `CI_DEVELOPER_ID_SIGNED_APP_PATH` has a value. The script stops with a message if it is
  empty. It accepts the app itself or a folder that contains it.
- Apple says that Xcode Cloud deletes the files that a custom script makes. `Local.xcconfig` of
  `ci_post_clone.sh` must stay for the build (a common practice). If `lime.db` is gone, the build makes it again.
  The Rust toolchain is outside the clone.

## Open points

- `Remove.command` is in `LIME.zip`, not in the package.
- The postinstall handles the user folder of the signed-in user only.
- The package has no check for macOS 13. The app itself needs it.
