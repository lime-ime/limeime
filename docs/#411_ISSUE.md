# Issue #411: macOS Settings link does not open 版權說明

## Status

- GitHub issue: https://github.com/lime-ime/limeime/issues/411
- Classification: `bug`, macOS
- State: open; repaired on branch `jrywu/lime7-macos`, passes the automated tests on arm64 and x86_64, **not yet typed live**
- Source: live typing test of the macOS build of `02bbb662`
- Confirmed environment: LIME 7 for macOS, commit `02bbb662`

## Problem statement

In Settings, clicking 版權說明 does nothing. Return on the focused link does nothing either.

## Source evidence inspected

- `LimeIME-macOS/Sources/LIME/Settings.swift`: the link was a SwiftUI `Link` to the bundled `版權說明.md`.
- Earlier tracing: the click reaches the inherited `openURL` action, which is rejected. Opening the same file directly works. Why macOS rejects the action was not determined.
- Return on the focused link sent nothing.

## Cause

`Link` depends on the `openURL` action, which is rejected in the LIME process. The link also does not take Return.

## Fix

`DocumentLink`, a borderless `NSButton` with the look of a link, opens the bundled document with `NSWorkspace` and brings the viewer to the front. Mouse, Space, Return and Enter all work. The license text is not copied anywhere else.

## Why no test found it, and which test finds it now

No test activated the Settings link. `SettingsWindowTests/testLicenseLinkFollowsMouseSpaceAndReturn` now finds the link in the real Settings form and checks that a click, Space, Return and Enter each open the document. It replaces the call that opens the file.

## Remaining verification

Click the link live, and reach it with the keyboard and press Space and Return. Keyboard focus moves to it only as the macOS keyboard navigation setting allows.

## Later change (#453)

The link in the settings form and `DocumentLink` were removed, and with them the test named above. 版權說明 is now only on the 設定 page, as on the iPad. `SettingsWindowTests/testTheLicenseButtonOfTheSetupPageOpensTheBundledPageInLIME` checks the action behind it. Keyboard use of that button (focus, then Space) is not yet verified live.
