# Issue 401 · Stale weak-test entry blocks the LIME 7 CI gate

The LDQP scope check fails on `lime7` at `94892eda` and on PR #400 before the platform jobs can start. The checker reports that `LimeDBTest/testLimeDBAddScoreBranches` is no longer weak because the test no longer exists.

## Why it was missed

The old iOS test conditionally called both branches of `LimeDB.addScore` and ended with the unconditional assertion `XCTAssertTrue(true)`, so the checker correctly classified it as weak. The shared-database change removed the old API and test, but retained the allowlist entry. The entry is separate from the test source, and the diagnostic uses the same wording for an improved test and a removed test.

The current tests are discovered and classified as strong. They cover the corresponding behavior using the shared database and learned context.

- `LdSearchTest/testTheSecondResultIsTheFirstOneAfterItsPick` verifies candidate order, the learned pick count, and the unchanged legacy table score.
- `NextWordTest/testALearnedPairIsThereAtOnce` verifies the next-word result, the count in `ngram.userscore`, and that migration does not count the pair twice.
- `DataSafetyTest/testPickedRelatedWordRaisesNoWordOfTheInputMethod` verifies that a related-word pick cannot update an unrelated input-table row.

## Regression checks

1. Run `python3 scripts/check_tests.py` on the original base and PR #400. Both report the same single stale entry.
2. Remove the one obsolete entry and repeat the checker on both. The count of weak tests stays the same. The CI scope selects neither platform for this maintenance change, and selects Android for PR #400.
3. In a disposable copy, replace the learned-pair test body with `XCTAssertTrue(true)`. The checker must still reject the newly weak test. Restore the original body after the check.

The checker, existing test bodies, remaining allowlist entries, and workflow are unchanged.

[GitHub issue #401](https://github.com/lime-ime/limeime/issues/401) · [PR #400](https://github.com/lime-ime/limeime/pull/400)
