# Issue #309: iOS: an import of a full backup fills the table with the words of another one

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/309
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: wrong or lost data, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since 6.1.12, the first iOS release
- Platforms: iOS
- Last reconciled: 2026-12-24

## Problem statement

The import of a table accepts a ZIP with several databases and takes the first one. The order in a ZIP says nothing, so the table can get the words of another input method.

## Reproduction and evidence

- Automatic test on the code before the repair: a ZIP with two databases was imported without an error.

## Affected platforms

- iOS: yes.
- Android: it did not use a wrong database, but it showed no error. It now shows one.

## Root cause

`DBServer.importFromZip` takes `files.first(where:)` for the endings `.db` and `.limedb`.

## Fix

- An import accepts only a ZIP with exactly one database, and refuses a full backup with a text that names "還原".

What stays as it was: normal files with one table, from both platforms.

Commits: `f900a955`, `dc7c5025`.

## Why no regression test found it

- `testAsyncImportDBFileImportsZippedLimedb` and `...AndroidShapeZippedLimedb` used only good ZIP files with one database.
- There was no test with several databases or with a full backup.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `testFault6ZipWithSeveralDatabasesIsRefused` | iOS | yes, in a run on the code before the repair |
| `fault6_importOfZipWithSeveralDatabasesIsRefused` | Android | yes, in a run on the code before the repair |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The real iOS app refuses the wrong kind of file.
- [x] The complete iOS test set on this branch: 1,339 passed, 0 failed, 5 skipped.

## Known limits

- None known.
