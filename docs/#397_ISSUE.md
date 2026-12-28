# Issue #397: iOS keyboard can acknowledge a revision from a different snapshot

## Status

These are private English drafts for review. The issues remain unmerged and unreleased. They describe local source tests only and are not release clearance.

## Source and verification

The released baseline is LIME iOS 6.1.39 at `f0fa327339e420253e1efc856b3d4e3ea6c6ed6d`; candidate source reference `a2918a4d4d4afef70df475c8d8d7cdeb0e4bbbaa` has the same iOS source in the retained provenance. On 2026-12-28, Xcode 27.2 (27B52) ran the baseline’s six targeted suites on iPhone 16 Pro Max / iOS 18.1: 291 tests passed. The final release-source candidate ran the same suites: 319 passed, including 140 `DataSafetyTest`, 61 `TableSyncEngineTest`, 2 `IntegrationTestBackupRestore`, 2 `ColdPublisherTest`, 107 `DBServerTest`, and 7 `SyncMetaStoreTest`. Focused race/archive regressions passed 3/3. These results are for simulator test builds with project build number 0; retained earlier native evidence identifies the app and extension as 6.1.39 (62).

## Scope and remaining coverage

No physical iPhone, mixed app/keyboard version, or DIME 2 run is represented. Prior lost data cannot be reconstructed from this repair. The simulator results do not clear a release.
## Reproduction

Use a deterministic test hook to publish a table-clear snapshot after the keyboard reads snapshot metadata but before it attaches the snapshot database. The keyboard can otherwise use the old revision with the new empty table and advance its receipt without applying the pending rows.

## Cause and repair

Reading metadata and table rows through separate opens of a replaceable snapshot path can mix two published snapshots. Incremental sync and the legacy transition now attach first and read the epoch, generation, revision fences, lifecycle state, and rows from that same attached database. When epoch or generation changes between the initial metadata read and attachment, the scan retries once against a coherent snapshot; repeated churn remains retryable.

## Regression coverage

`testEdgePublicationBetweenStateReadAndAttach` deterministically replaces the snapshot in the vulnerable window. `testEdgeEpochReplacementBetweenMetadataReadAndAttach` exercises a same-lineage epoch change. Both passed in the final exact-release candidate suite; all 319 tests across the six targeted suites passed. Earlier retained evidence had the publication-between-state-and-attach case fail before the repair and pass after it.

## Uncovered

The tests cover controlled simulator interleavings, not every scheduler ordering, physical-device timing, or mixed-version app and keyboard pair. No production incident frequency is inferred.
