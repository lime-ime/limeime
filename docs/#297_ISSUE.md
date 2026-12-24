# Issue #297: iOS: the second export in a row is empty or missing

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/297
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: data loss, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since 6.1.12, the first iOS release
- Platforms: iOS
- Last reconciled: 2026-12-24

## Problem statement

Only the first export after the start of the app works. The next one of related words gives an empty file, the next one of a table gives no file and no message. A user who relies on such a file as a backup loses the words.

Related: [#298](./%23298_ISSUE.md), a failed export without a message. The causes are different.

## Reproduction and evidence

- Real 6.1.38 app: the second export of related words had 118 bytes and no words.
- Automatic tests on the code of 6.1.38: table twice, related words twice, and related words followed by a table all failed.

## Affected platforms

- iOS: yes.
- Android: no. The test for it passes on the old code too.

## Root cause

`LimeDB.prepareBackup` attaches and detaches the export file inside one transaction. SQLite refuses the DETACH there, the error is ignored, and the next ATTACH with the same name fails.

## Fix

- ATTACH and DETACH are outside of the transaction. The import and the first filling of the keyboard list had the same pattern and were changed too.
- Errors are no longer ignored.

What stays as it was: the format of the exported files.

Commits: `f7075f79`.

## Why no regression test found it

- `SetupImControllerTest.testExportLimedbRemoveAndReimportRestoresSameCustomEntries` and `IntegrationTestBackupRestore.testCloudIMLimedbBackupClearAndRestoreWorkflow` are real round trips, but with one export for each connection.
- `DBServerTest.testDBServerExportZippedDbWithDataIntegrity` accepted no file at all as a good result.
- No test exported twice in a row.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `testExportsOneAfterTheOtherAreComplete` | iOS | yes, in a run on the code before the repair |
| `export_oneAfterTheOtherIsComplete` | Android | no, it also passes there (guard for the correct behaviour) |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The real app before and after, related words twice and a table twice.
- [x] The complete iOS test set on this branch: 1,339 passed, 0 failed, 5 skipped.

## Known limits

- None known.
