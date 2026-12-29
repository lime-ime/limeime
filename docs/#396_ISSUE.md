# Issue #396: iOS removal can omit edits not yet received by the keyboard

## Status

These are private English drafts for review. The issues remain unmerged and unreleased. They describe local source tests only and are not release clearance.

## Source and verification

The released baseline is LIME iOS 6.1.39 at `f0fa327339e420253e1efc856b3d4e3ea6c6ed6d`; candidate source reference `a2918a4d4d4afef70df475c8d8d7cdeb0e4bbbaa` has the same iOS source in the retained provenance. On 2026-12-28, Xcode 27.2 (27B52) ran the baseline’s six targeted suites on iPhone 16 Pro Max / iOS 18.1: 291 tests passed. The final release-source candidate ran the same suites: 319 passed, including 140 `DataSafetyTest`, 61 `TableSyncEngineTest`, 2 `IntegrationTestBackupRestore`, 2 `ColdPublisherTest`, 107 `DBServerTest`, and 7 `SyncMetaStoreTest`. Focused race/archive regressions passed 3/3. These results are for simulator test builds with project build number 0; retained earlier native evidence identifies the app and extension as 6.1.39 (62).

## Scope and remaining coverage

No physical iPhone, mixed app/keyboard version, or DIME 2 run is represented. Prior lost data cannot be reconstructed from this repair. The simulator results do not clear a release.
## Reproduction

In a clean test database, let the keyboard learn a positive-score mapping. Add one positive-score mapping and one zero-score mapping in the app, publish, then remove the input method before the keyboard receives the edits. In a control run, let the keyboard receive the edits before removal. Reinstall and restore, then compare the mapping rows and scores.

The positive-score app edit should be preserved in both orders. A zero-score row is outside the learned-word backup behavior.

## Cause and repair

Removal clears the app’s live table and publishes a table-clear fence. Previously the keyboard could have only an older table revision available when constructing the backup. The repair records app-side edits with removal state and reconciles the keyboard’s positive learned rows with app edits before clearing, so pending app edits and newer keyboard learning are handled together.

## Regression coverage

`DataSafetyTest` includes immediate-removal and received-edit cases, pending add/update/delete/rekey/score changes, newer keyboard learning, repeat removal, reinstall order, and rollback/retry. The repair delta also contains race and full-epoch coverage. In the final exact-release candidate six-suite run, 319 tests passed. The retained prior artifact reported 11 failures across 14 original deterministic cases and 10 failures across 27 assertions in the narrow #396 baseline; the final combined evidence now passes the candidate suite.

## Uncovered

No physical-device or mixed-version behavior is established. Previously omitted data cannot be recovered by the repair.
