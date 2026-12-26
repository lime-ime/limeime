# Issue #284: 智慧組詞 is shown as on, but the keyboard uses off

Issue: https://github.com/lime-ime/limeime/issues/284

## Current status

The repair comes in the same pull request as this report. It is not in a release yet.

## Problem statement

The settings page of iOS shows 智慧組詞 as on. The keyboard treats it as off until the user moves the switch. The user thinks that the function does not work.

## Reproduction and evidence

- New installation, 注音, `su3cl3`: no built phrase 你好. Switch 智慧組詞 off and on again and open the keyboard: 你好 is there.
- Pictures of the settings page and of the keyboard exist.

## Affected platforms

iOS, LIME 6.1.38, for users who never touched the switch. Android has the same default in both places.

## Root cause

`KeyboardViewController.swift` (line 1467 of 6.1.38) read the setting with `?? false`. The settings page (`PreferencesTabView.swift`) and `LIMEPreferenceManager.swift` use `true`. The keyboard has this since its first version (c0300da2, April 2026). It became visible with the settings page (7732a8b8, May 2026).

## Fix

The keyboard reads a missing value as on (05960867). A value that the user has chosen is unchanged. After the update the function starts to work for users who never touched the switch.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **It was tested only in part.** `LIMEPreferenceManagerTest/testDefaultSmartChineseInput` checks that the default is on. It asks the common settings object, but the keyboard reads this setting itself with its own default. The tests of the backup set the value first, so the default was never used.
- No test compared the settings page with the keyboard for a new installation.

## Regression tests now

iOS `KeyboardViewControllerTest/testKeyboardReadsMissingSmartInputAsTheSettingsPage`. It passed in three runs with the repair. It did not run on the old code; that it fails there is only read.

They are in the list of the LDQP gate, which runs on GitHub for pull requests.

## Verification done and still open

Confirmed:

- The settings page shows on and the keyboard uses off: pictures of an iOS simulator.
- The repair: the test passed in three runs.

Still needs a test:

- The new test on the old code.
- A real phone.

## Known limits

The other settings that the keyboard reads itself should be compared in the same way.
