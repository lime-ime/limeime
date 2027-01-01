# Issue #457: LIME 7 macOS: five tests fail because the supplied lime.db has no input tables

**Issue:** https://github.com/lime-ime/limeime/issues/457
**Platform:** LIME 7 macOS, development tests only. Users are not affected.
**State:** open. The cause is known, the fix is planned.

## Problem

Five tests fail when `LIME_DATABASE` is the `lime.db` of the built app, as the guide and the workflow `lime7-macos.yml` say:

| Test | Failure |
|---|---|
| `DatabasePageTests`: backup of the data layer, backup of the page | The typed keys are not taken |
| `DatabasePageTests`: change after typing, held keys | The keys are not taken, then the array table cannot be built |
| `LearningTests.testMissingAndDamagedDatabasesRecover` | The word lookup gives `nil` instead of `你`. The checks of the damaged file pass |

## Cause

LIME 7 ships the common `lime.db` without input tables, because users download them (`scripts/phone_database.py` empties them). `phonetic`, `cj`, `array`, `dayi` and `im` have no rows. The tests still expect these rows. With a database that has them, all five pass.

## Planned fix

The tests make their own small input tables and do not depend on what the app ships. The shipped `lime.db` does not change.

## Why no test found it

The workflow runs only for pushes to `lime7-macos`, so it did not run after the supplied database changed on `lime7`.

## Result

Open.
