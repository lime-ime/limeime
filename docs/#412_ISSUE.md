# Issue 412 · LIME 7 iOS CI lacks the shared model and misses a required test

The required LDQP iOS gate failed on `lime7` for [PR #404](https://github.com/lime-ime/limeime/actions/runs/52099900440) and [PR #409](https://github.com/lime-ime/limeime/actions/runs/52106135242). The gate rejected both runs correctly. Both runs skipped the same 16 required cases, did not find one required test, failed the same score assertion in `LimeDBTest/testImportKeepsTheScoresInTheFile` and failed 12 keyboard cases.

## Root cause

- The workflow never made the `lime.db` with the language model. It ran `test_phone_database.py`, which tests the script on a made-up file, and then built without `LIME7_MODEL`. The build then packaged the checked-in `lime.db`, which has no `ngram` and no `metadata` table.
- `scripts/ldqp_required_tests.txt` named `LdSearchTest/testAPickRaisesTheScoreOfTheRowThatTheUserTyped`. LIME 7 replaced that test with `testAPickCountsForTheRowThatTheUserTyped`, and the list kept the old name.

The missing model explains the skipped model cases. It is the likely cause of the score assertion and of the 12 keyboard cases, but only a hosted run can show this.

## Why it was missed

- No step checked what the built app contains. A missing model showed only as skipped tests after the whole run.
- The tests of the gate replace the build with a stand-in, and `test_phone_database.py` does not look at an app.
- The gate tests did not compare the required names with the test sources. A stale name showed only as "not run" at the end of a hosted run.

## Correction

- The iOS job runs `python3 scripts/phone_database.py` and its `--check`, and passes the folder `LimeIME-iOS/Model` as `LIME7_MODEL` to every `xcodebuild` command. The script downloads its pinned source and checks its SHA-256.
- A change of `phone_database.py` or its test now starts the iOS job.
- The required list names the current test.

The current test covers more than the old one. Both pick 長 with the reading `5;` and look at the two readings of 長. The old test expected the pick in the table score of `5;3` and an unchanged `t;6`. LIME 7 counts a pick in `ngram` and leaves the table score unchanged. The current test checks the count for the typed reading, no count for the other reading and both unchanged table scores. It also adds another word with the same code.

## Checks that find it now

- `ldqp_gate.py ios` stops at once without an absolute `LIME7_MODEL` folder that has a `lime.db`.
- After each build, and before the tests of that build, the app must have exactly one database, `lime.db`. It must pass `phone_database.check` (version, model and row count) and have the SHA-256 of the prepared file.
- `test_ldqp_gate.py` checks these rules, and that every required iOS test name is in the test sources. It runs in the scope job of every pull request.

## Regression checks

On a Mac, with an unsigned `build-for-testing` of the scheme `LimeIME` for the simulator:

1. The built app passed the database check. Its `lime.db` and the prepared file had the same SHA-256.
2. A copy of the app with the checked-in `lime.db` was refused.
3. A copy of the app with a second database was refused.

The complete gate, the UI suites and a device were not run.

## Still open

- A hosted run must show that no model case is skipped, that no required test is missing and what remains of the score and keyboard failures.
- `docs/LDQP_REGRESSION_GATE.md` still shows the iOS command without `--xcode LIME7_MODEL=...`.
- The Android list has a separate selector defect, [issue #403](https://github.com/lime-ime/limeime/issues/403). The new name check covers iOS only.

[GitHub issue #412](https://github.com/lime-ime/limeime/issues/412)
