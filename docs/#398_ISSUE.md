# Issue #398: first keyboard adoption can skip pending learning work

## Status

These are private English drafts for review. The issues remain unmerged and unreleased. They describe local source tests only and are not release clearance.

## Source and verification

The released baseline is LIME iOS 6.1.39 at `f0fa327339e420253e1efc856b3d4e3ea6c6ed6d`; candidate source reference `a2918a4d4d4afef70df475c8d8d7cdeb0e4bbbaa` has the same iOS source in the retained provenance. On 2026-12-28, Xcode 27.2 (27B52) ran the baseline’s six targeted suites on iPhone 16 Pro Max / iOS 18.1: 291 tests passed. The final release-source candidate ran the same suites: 319 passed, including 140 `DataSafetyTest`, 61 `TableSyncEngineTest`, 2 `IntegrationTestBackupRestore`, 2 `ColdPublisherTest`, 107 `DBServerTest`, and 7 `SyncMetaStoreTest`. Focused race/archive regressions passed 3/3. These results are for simulator test builds with project build number 0; retained earlier native evidence identifies the app and extension as 6.1.39 (62).

## Scope and remaining coverage

No physical iPhone, mixed app/keyboard version, or DIME 2 run is represented. Prior lost data cannot be reconstructed from this repair. The simulator results do not clear a release.
## Reproduction

Publish app edits, remove the input method, and do not create the keyboard database until either before or after reinstall. Compare the app-side learned backup and keyboard table after first adoption and subsequent synchronization. Repeat with a missing or damaged hot database that must be rebuilt.

## Cause and repair

First adoption or whole-database replacement can copy a current sync generation while removal backup or restore work is still pending. A later incremental scan may see no revision gap and skip that work. The repair prepares the temporary copied database for pending removal edits before installing it, and stamps the lineage/generation carried by the installed copy.

## Regression coverage

`DataSafetyTest` covers adoption before and after reinstall, missing and damaged hot database rebuild, retry after failed installation, and full-epoch replacement. New coverage also exercises an actual backup archive restore that creates a replacement epoch. The focused archive and epoch regressions passed, and all 319 tests in the final exact-release candidate six-suite run passed.

## Uncovered

The result does not establish behavior on physical devices or across mixed app and keyboard versions. A damaged keyboard database cannot supply rows that the app no longer has, and previously lost data cannot be recovered.
