# Issue 429 · The Xcode Cloud build of LIME 7 fails

Run 70 of the Xcode Cloud workflow built and signed the app on `lime7` (`ce7e39e4`), but both required actions failed.

## Evidence

- Test action, four iPhone simulators: 146 or 147 tests failed on each, and 32 were skipped.
- Archive action: archive and export succeeded, then "Preparing build for App Store Connect failed". The log gives no reason.
- On a Mac, a `build-for-testing` of an exported copy of the unchanged tip, with the exported folder renamed before `test-without-building`, fails in the same way.

## Root causes

1. **The app had no language model.** `ci_post_clone.sh` prepared only the Rust toolchain, and the build took the checked-in `lime.db`, which has no `ngram` table. The copy step did this without a message. A TestFlight build of this workflow would have had no model. #412 describes the same gap in the GitHub workflow.
2. **The tests opened files of the source checkout.** Xcode Cloud runs them without the checkout, so paths made from `#filePath` do not exist. Some older tests already used copies in the test bundle.
3. **The version was still 6.1.38.** 6.1.39 is released, so App Store Connect accepts no new build of 6.1.38. This is the likely reason of the archive failure. Only a new run can confirm it.
4. **Tests deleted their database while it was still in use.** All instances of `LdSearch` write on one queue. A use that waits for a deleted database was tried three times with two pauses of 0.1 s, each time again, and each try ended with `disk I/O error`. These pauses added up in front of the work of later tests.
5. **A first start ran in the background after its test had ended.** With the model in the test host, `startFirstStart` now does its work after each publication, restore and import, for about 6 seconds. It wrote, published and deleted files while the same test or a later one used or removed them, and it held the lock of the first start. This gave `disk I/O error` at `VACUUM INTO`, `database is locked`, a `false` from `runFirstStart`, a missing table `ngram` and waits of 10 seconds. `LimeTests` compiles some app sources a second time, so there are two such queues.
6. **Tests of learned pairs depended on the time of the first start.** Before it, a pair is in `related`. After it, the pair is in `ngram`. A change of a pair also gets another id then. No pair was lost.
7. **One test waited 5 seconds for a row that LIME 7 does not write.** `testLearnedPhraseStaysFirst` polled the table of the input method.

## `testLDPickNeverLowersSavedScore`

The finish callback comes after the learning work, which waits on the shared queue. In the failing runs the queue was busy with the tries and pauses of cause 4, so the callback came after the 5 seconds of the test.

The missing model is **not** the cause. On the unchanged tip:

| Run | Model | Result |
| --- | --- | --- |
| All of `LimeTests` | no | failed, as in the cloud |
| All of `LimeTests` | yes | passed after 4.8 s, limit 5 s |
| The class `SearchServerTest` alone | no | passed |
| The test alone | yes | passed, 3 of 3 |
| The test alone | no | passed, 3 of 3; one earlier single run failed |

The model only changed how long the work before the test took.

## Why it was missed

- No step checked that the app has the model. The model cases were skipped, not failed.
- The tests ran on Macs that have the checkout.
- The GitHub gate builds Debug for a simulator and never prepares an upload, so the old version did not matter there.
- The waiting work shows only when many tests run in one process.
- Without the model, `startFirstStart` returns at once, so no work ran behind a test.

## Correction

- `ci_post_clone.sh` runs `scripts/phone_database.py`. It downloads the pinned public file and checks its SHA-256.
- `Version.xcconfig` sets `LIME7_MODEL = $(SRCROOT)/Model` for every configuration. `LIME7_MODEL=FOLDER` on the command line still gives another folder.
- The step "Copy lime.db to bundle" has no other source for `lime.db`. It stops with a message if the folder or the complete model is missing.
- The build of `LimeTests` packs the repository files that the tests open into `RepositoryFiles.zip` of the test bundle, and stops if one is missing. `RepositoryFiles.swift` is the only way to them. The app has none of these files. They are in one archive, so that a check of the app finds no second database in it.
- `testGetAllImConfigsLabelPrefersNameRow` and `testImportFromZipMergesImTable` use `Database/pinyin.zip` instead of a download.
- The version is 7.0.0.
- `LdSearch` does not try to write while `lime.db` is not there. What waits stays, as before. LIME replaces the file in one step, so the keyboard does not meet this state.

- `DBServer.askedFirstStarts` counts the first starts that were asked for and have not ended. Tests wait for it before they delete or replace database files. The app does not read it.
- The tests of learned pairs have one case before the first start and one after it. The second case does what the keyboard does: it runs the first start after it took the tables of the app, and then exchanges the learned rows again.
- `testLearnedPhraseStaysFirst` waits for the end of the learning.

## Checks that find it now

- Every iOS build stops without the complete model.
- A file that is not in the list of the build step fails its tests on every machine, not only in the cloud.
- `LdSearchTest.testAPickForADatabaseThatIsGoneIsNotTried` fails without the change of `LdSearch`.

## Test results

Complete test plan on a Mac, set up as in Xcode Cloud (the exported source folder renamed before `test-without-building`):

| Run | Passed | Failed | Skipped |
| --- | --- | --- | --- |
| First, before the change of `LdSearch` | 1,474 | 5 | 2 |
| Second, with the change of `LdSearch` | 1,478 | 2 | 2 |
| Last, with the waits for the first start | 1,481 | 1 | 2 |

The one failure of the last run was in a new test case, `testAChangedPairKeepsItsUsesAfterTheFirstStart`. After the first start, two pairs that become one have the uses of both, as `lime_learning_move` says, and not the larger number. After the correction of the test, `ManageRelatedControllerTest` passed six times. `testImportWorksWhileTheFirstStartAfterAnUpdateCompares`, which failed from time to time without the waits, passed ten times. The two skipped tests of `LdModelTest` need private files.

`KeyboardHapticLifecycleTests.testNormalReleaseStopsRepeatAndHaptics` failed once, on a very busy Mac, with one repeat where the test waits for three. It passed in the last run and was not changed. The load is the likely cause, but this is not proven.

The unsigned Release archive has one database, `lime.db`, which passes `phone_database.py --check`, with version 7.0.0, ID `org.limeime` and name 萊姆輸入法. The same build without the model stops with the message.

## A `lime.db` without `ngram`

A user has such a file only until the first start of LIME 7 has added the table. The finish callback does not depend on it. Until then, a pick raises `score` of the table, and a phrase that LIME joined is not saved. This is the intended behaviour of `LdSearch` and did not change.

## Still open

- Only a new Xcode Cloud run can show that the download works there, that all four simulators pass and that App Store Connect accepts the build.
- The GitHub iOS gate on `lime7` has no model step until #412 is merged. With this change its build stops with the message.

[GitHub issue #429](https://github.com/lime-ime/limeime/issues/429)
