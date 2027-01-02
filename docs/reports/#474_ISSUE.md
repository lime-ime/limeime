# #474 LIME 7 iOS and macOS: a nightly build says so before the version number

## Request
- In an iOS or macOS nightly, the version shown in the app starts with `(nightly build) `, for example `(nightly build) 7.0.1 (5)`.
- A store build shows no label. The version fields of the packages stay numbers.
- Android does this already (`-PlimeNightly`).

## Status
Done on macOS and iOS. Not yet seen in an Xcode Cloud build.

## Changes
- `LimeIME-iOS/Shared/Preferences/AppIdentity.swift`: new `shownVersion`. It adds the label if `Info.plist` has `LIMENightly` true.
- `LimeIME-iOS/LimeSettings/Views/SetupTabView.swift`: `appVersion()` and `copyrightLine()` use it. The Mac compiles the same view.
- `LimeIME-macOS/ci_scripts/ci_pre_xcodebuild.sh`: sets `LIMENightly` for the Xcode Cloud archive of `LIME-macOS`.
- `LimeIME-iOS/ci_scripts/nightly_label.sh`: new. Sets `LIMENightly` in the `Info.plist` of the app for the iOS nightly.
- `LimeIME-iOS/ci_scripts/ci_post_clone.sh`: runs it.
- `LimeIME-macOS/Tests/LimeTests/NightlyVersionTests.swift`: new.

## How a nightly is detected
- macOS: `CI_XCODEBUILD_ACTION=archive` and `CI_XCODE_SCHEME=LIME-macOS`. `ci_post_xcodebuild.sh` publishes every such archive as a nightly, and there is no store route. Local and GitHub builds show no label.
- iOS: `CI_WORKFLOW=Default` and `CI_BRANCH=lime7`. The maintainer gave this rule; the repository does not name the workflow. LIME 7 is unreleased, so every `Default` build of `lime7` is a nightly. A store build is made from `master` or a tag and shows no label.
- **The release candidate must not be built from branch `lime7` by the workflow `Default`**, or it shows the label. A rename of that workflow or branch removes the label from the nightly.

## Tests
`swift test --filter NightlyVersionTests`: 3 tests, each run once, all passed. They run `ci_pre_xcodebuild.sh` and `nightly_label.sh` on copies of the `Info.plist` files, in the nightly and other cases, and check the version text and the version fields.

iOS on a simulator (scheme `LimeIME`, Debug, iPad Pro 13-inch, iOS 27.3, small text size so that the footer is on screen):
- With `LIMENightly` set by `nightly_label.sh` (`CI_WORKFLOW=Default`, `CI_BRANCH=lime7`): build succeeded. The footer shows `萊姆輸入法 (nightly build) 7.0.1 (0)` and `© LIME 萊姆輸入法 (nightly build) 7.0.1 - 2027`.
- With the source `Info.plist` restored: build succeeded. The footer shows `萊姆輸入法 7.0.1 (0)` and `© LIME 萊姆輸入法 7.0.1 - 2027`.

Not run: an Xcode Cloud run, and a look at the screen of the Mac app.

## Limits compared with the previous build and DIME 2
None: no feature is removed, hidden or limited.

2027-01-02: the iPhone nightly is started with the workflow "LIME 7 Internal TestFlight". `nightly_label.sh` now sets the label for that workflow and for `Default`, both only on `lime7`.
