# Issue #414: macOS Settings window opens behind other windows

## Status

- GitHub issue: https://github.com/lime-ime/limeime/issues/414
- Classification: `bug`, macOS
- State: open; repaired on branch `jrywu/lime7-macos`, passes the automated tests on arm64 and x86_64, **not yet typed live**
- Source: live typing test of the macOS build of `02bbb662`
- Confirmed environment: LIME 7 for macOS, commit `02bbb662`

## Problem statement

Choosing 設定 from the input menu, or Control–Backslash, creates the Settings window, but it can stay behind the windows of other applications. The user sees nothing happen.

## Source evidence inspected

- `LimeIME-macOS/Sources/LIME/Settings.swift`: `SettingsWindow.show()` called `NSApp.activate()` on macOS 14 and later, then `makeKeyAndOrderFront(_:)`.
- DIME 2 (`jrywu/dime-2.0`, `ac132bd`), `src/DIMESettings/DIMESettings.cpp:329`: an existing settings window is brought to the front with `SetForegroundWindow`.

## Cause

macOS 14 `activate()` is cooperative. An input method is never the active application, so macOS refuses the request, and `makeKeyAndOrderFront(_:)` orders the window only among LIME's own windows.

## Fix

`show()` calls `NSApp.activate(ignoringOtherApps: true)`, then `makeKeyAndOrderFront(_:)` and `orderFrontRegardless()`, so the window is in front even if macOS does not activate LIME.

## Why no test found it, and which test finds it now

No test opened the Settings window or checked how it is ordered. `SettingsWindowTests/testSettingsWindowComesInFrontOfOtherApplications` now checks that `show()` activates LIME and orders the window in front regardless of the active application. It replaces the window and the activation, so it does not prove what macOS does on screen.

## Remaining verification

Open 設定 live while another application is in front. Check that the window is in front and takes the keyboard.
