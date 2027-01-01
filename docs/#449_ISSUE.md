# Issue 449: 版權說明 opens as raw Markdown in TextEdit

- Issue: https://github.com/lime-ime/limeime/issues/449
- Branch: `lime7`

## Problem

The link 版權說明 of the settings app opened `版權說明.md` in TextEdit, with the Markdown marks visible.

## Cause

The link gave the Markdown file to `NSWorkspace`. macOS has no viewer for formatted Markdown.

## Fix

LIME shows the page in its own window (`LicensePage`): headings, lists, tables, links and code blocks are
formatted. The text is the file in the app, so it needs no internet and has the notices of the Mac.

## Why no test found it

The test of the link (#411) checked only that the link gave the file to the function that opens it.

## Test

`MacFindingsTests.testTheLicensePageIsShownFormattedInLIME`.
