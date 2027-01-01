# Issue 446: open and save panels are in English on a Traditional Chinese system

- Issue: https://github.com/lime-ime/limeime/issues/446
- Branch: `lime7`

## Problem

On a Traditional Chinese system, the panels of export, import, backup and restore showed Save, Cancel, Open and
Documents in English.

## Cause

`LimeIME-macOS/Info.plist` declared no localization and the app has no `.lproj` folder. macOS then takes the app
for an English app, and the panels of the system use the language of the app.

## Fix

`Info.plist` declares `CFBundleDevelopmentRegion` `zh-Hant` and `CFBundleLocalizations` `zh-Hant` and `en`.
The texts of LIME are unchanged.

## Why no test found it

The tests call the actions behind the panels and do not open a panel. No test read the localizations of the app.

## Test

`MacFindingsTests.testTheAppIsLocalizedInTraditionalChinese` reads `Info.plist`.
