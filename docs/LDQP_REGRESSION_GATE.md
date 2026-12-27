# LD/QP regression gate

LD saves phrases from continuous typing with front picks. QP finds them by the first key of each
character. This gate protects the fixes of 23 LD/QP bugs, and of the faults that a review and daily use found later.

- Run on iOS: `python3 scripts/phone_database.py` makes the `lime.db` with the language model in `LimeIME-iOS/Model`. Then
  `python3 scripts/ldqp_gate.py ios --xcode "LIME7_MODEL=$PWD/LimeIME-iOS/Model"`, from the root of the repository (the folder must be an
  absolute path). It creates and deletes its own simulator, or takes `--device UDID`. The gate fails without that folder, or if the built
  app does not have this file as its only database.
- Run on Android: `python3 scripts/ldqp_gate.py android` (one connected emulator). It replaces the installed LIME.
- `--full` adds the complete unit suite.
- Required tests: `scripts/ldqp_required_tests.txt`. A missing, skipped, failed or empty result fails the gate.
- Since LIME 7 the search is in lime-core, so the tests of the old search are gone (`LDQPDictionaryTest`, `testDictionary...`, the caches). `LdModelTest` runs the same examples.
  It needs a build with the language model (LIME7.md). The table of the faults below still names the old tests, as a record of LIME 6.
- The list also has tests of the display and of the text export (#282 to #286).
- `suite Class/* N` in that list requires every test in the source file of the class, and at least N of them.
- `LIMEServiceTest/restartKeepsChinesePunctuation` (Android) protects a fault similar to #253: the 中文標點 must stay when a field starts the input again.
- `LIMEServiceTest/restartKeepsTypedKeys` (Android) protects #252: the typed keys must stay when a field starts the input again.
- `LIMEServiceTest/symbolPagesKeepHeight` (Android) protects #250: the symbol pages and the number pad keep the height of the keyboard.
- `LimeDB105IntegrationTest` (Android) and `LimeDBTest` (iOS) protect the emoji: all 1,914 are there, also ❤️ and the others with U+FE0F, an update and a
  restore keep the used ones, and the licenses are in the app. In the candidate bar the emoji of the whole word come before those of its first character.
  More names of a flag (韓國) count only as the complete word, and 臺 and 祕 find the same emoji as 台 and 秘.
- `KeyboardViewControllerTest/testEzWritesTheSameWithEveryPhoneticKeyboard` and `LimeDBTest/testOnlyPhoneticUsesThePhoneticKeyboardSetting`
  (iOS): 輕鬆 and the other tables must not use the setting of the 注音 keyboard.
- `python3 scripts/check_tests.py` refuses the usual forms of tests that cannot fail: no assertion, an assertion that is always
  true, all assertions in a `try` block with a `catch` that checks nothing, or a `return` before the first assertion. It does not
  find all of them, for example a wrong expected value or a loop over an empty list. The old ones are in `scripts/known_weak_tests.txt`. That list can only
  become shorter: after a correction run `check_tests.py --shorten`. A pull request that adds a line fails.
- The list has all tests of `DataSafetyTest` on both platforms: a restore, import, export, backup or edit must not lose data of the user.
- Before the iOS keyboard tests the gate starts the test host app and LIME one time (three tries of two minutes). Then `testWarmUp`, which
  does not count, switches the keyboard on, types one key, ends the test app and starts it again. It must pass twice in a row, with at most
  6 rounds and no new round after 25 minutes. If the start or the warm-up never works, the gate fails with "This is a problem of the machine".
  If LIME itself fails or crashes in the warm-up, the gate is red and the warm-up is not repeated.
- An iOS keyboard test runs once more only if XCUITest itself failed: a timeout at the launch, no process ID, the test app cannot be
  ended, or a lost connection (`XCUITEST_FAILURE` in `ldqp_gate.py`). The second result counts, and the summary names the test (`GATE NOTE`).
  A failed check of LIME and a crash of LIME are never repeated. Nothing is repeated if LIME left a crash report or if more than 3 tests
  failed this way. All other suites run once.
- Before the Android tests on the emulator the gate closes dialogs of the system such as "Launcher isn't responding", and Android opens no
  new ones until the end (`hide_error_dialogs`). Such a dialog keeps the focus, and one failed `openSheet_savesTheEntryAfterATurnOfThePhone`.
  The log names a closed dialog (`LDQP note`). If it stays open, the gate fails with "This is a problem of the machine".
- Pull requests: `.github/workflows/ldqp-gate.yml`. The check to require is **LDQP gate**.
- The gate also runs the tests of issue #235 (default choice): `DefaultChoiceTest`, two tests of `LIMEServiceTest`, Host
  `everyKeyWritesTheSameGuess`, and 13 tests of `KeyboardViewControllerTest`. Their pre-fix code is `2ba90a45`.
- Pre-fix code is `1ec43469`. "Fails" means that the test ran there and failed with the wrong value of the bug.

## The complete Android set

The gate runs a selection. The workflow **Complete Android tests** (`.github/workflows/android-full-tests.yml`) runs every Android test:
the unit tests and all classes in `androidTest`, divided over several emulators. It is not for each pull request. It starts by itself only
if a pull request changes the workflow or `scripts/android_full_tests.*`.

- Start it by hand: GitHub, Actions, Complete Android tests, Run workflow. `ref` is a branch, a tag or a complete commit hash, and `jobs`
  the number of emulators. This button exists only after the workflow is on `master`. Keep 4 emulators: a run then takes about nine
  minutes. With 6 it takes about seven and a half, and the gates need machines too.
- The totals are a table on the page of the run. The logs of the tests and of the emulators are files at the end of that page.
- The app is built one time, and every emulator gets the same two files.
- Some tests import the published tables 注音, 大易 and 拼音. They get them from `Database/` of the tested commit, not from the network.
- The list of tests comes from the source, so a new class needs no line anywhere. The run fails if a test failed, if a test has no
  result, if a test ran two times, if a run ended early or if an emulator is missing. No test is repeated.
- `scripts/android_full_tests.txt` has the tests that are known not to run, each with its reason, and the least number of tests. A known
  test that passes fails the run too, so that the list stays true. Lower the number only if tests were removed on purpose.
- The same file has the measured times that divide the work. An old time only makes one emulator slower. The end of the last log prints new ones.
- `python3 scripts/android_full_tests.py plan --jobs 4` shows what each emulator runs.
- The classes of one emulator run in one process, in the order of their names, as in a complete run on one device. `LDQPHostTest` needs two
  thirds of the time, so it is divided by its tests. Each of its tests writes its own words and starts the keyboard again. It replaces the
  running keyboard service, so it runs in a process of its own after the other classes.
- If a class needs another one, add a line `together FIRST SECOND`. They then run on the same emulator. No class needs it now: on
  24 December 2026 each class of that day also passed alone, in a process of its own with cleared data.
- A commit from before this workflow can be tested too. It has no list, so its least number of tests is not checked, and the log says so.

`Host` tests touch visible keys and candidates in another app, then read the saved rows. iOS: `LDQPHostUITest`.
Android: `LDQPHostTest`. Other tests are iOS `SearchServerTest` and `LimeDBTest`, Android `LDQPRegressionTest`,
`SearchServerTest`, `LimeDBTest` and `PhraseLearningTest` (JVM).

| Bug | Problem | iOS test | iOS before | Android test and before |
|---|---|---|---|---|
| 1 | Repeated learning did not raise the score | `testRepeatedPhraseRaisesScore` | Control, the bug is Android only (stops at bug 22) | `LimeDBTest/testLimeDBAddOrUpdateMappingRecord`, Host `repeatedPhraseRaisesScore`. Fails: score 1 |
| 2 | The first reading was saved, not the picked one | Host `testPickedReadingIsLearnedAndRecalledCold`, `testLDSelectedReadingAndIncompleteLookup` | Fails: `bjc9`, `bc` | Host `pickedReadingIsLearnedAndRecalled`. Fails: `bjc9`, `bc` |
| 3 | A toned pick took the full buffer | Host `testTonedFrontPickKeepsSuffixAndSavesPhrase`, `testLDConsumption` | Fails: suffix empty | Host `tonedFrontPickKeepsSuffixAndSavesPhrase`, `commitsOnlyConsumedKeys`. Bug 22 hides it before. Fails with only this fix reverted: suffix empty |
| 4 | A pick in `suc` deleted `c` | Host `testShortSuffixSurvivesFrontPick` | Fails: `你` | Host `shortSuffixSurvivesFrontPick`. Fails: `你` |
| 5, 6 | An incomplete lookup saved a fragment | `testLDRejectsMissingOrEmptyLookupAndContinues` | Fails: `sucl/你好天` | `bugs5to7_incompleteLookupSkipsOnlyItsPhrase`. Fails: later phrase is lost |
| 7 | A bad phrase stopped later ones | Same test | Control, Android only | Same test. Fails |
| 8 | Typed layout keys were saved | Host `testEtenKeepsSuffixAndSavesStandardKeys`, `testLDLayouts` | Fails: `ne3hz3` | Host `etenKeepsSuffixAndSavesStandardKeys`, `testRuntimePhraseUsesOneStandardCodeAcrossToneVariants`. Fails: `ne3hz` |
| 9 | Toned rows were saved and not found again. See also R1: in the same process they stayed hidden | Host `testRuntimePhraseIsFoundByBothSpellings`, `testLDRuntimeToneVariantsWriteOnce` | Fails: `su3cl`, `su3cl3`; `ㄋ` with smart input off | Host `runtimePhraseIsFoundByBothSpellings`. Fails: `su3cl`, `su3cl3` |
| 10 | The old front stayed in the list | Host `testFrontPickDropsRuntimeHistory`, `testLDHistoryAndOrder` | Fails: `你好` is first | Host `frontPickDropsRuntimeHistory`, `testLDFrontPickClearsHistory`. Fails: `你好` is first |
| 11 | Backspace to empty left the phrase open | Host `testBackspaceToEmptyClosesPhrase` | Fails: `你天` is saved | Host `backspaceToEmptyClosesPhrase`. Fails: `你天` is saved |
| 12 | The next word joined the open phrase | Host `testEndInputDiscardsOpenPhrase`, `testLDTableSwitchAndInterruptedSequence` | Control for the host test | Host `hsuReadsTonesAndHasLD`, `endInputDiscardsOpenPhrase`. The Hsu test fails: `你你好` is saved. The other is a control |
| 13 | A cached list skipped the history | Host `testRepeatedInputStillLearns` | Fails: nothing is saved | Host `repeatedInputStillLearns`. Control, iOS only (fails for C) |
| 14 | Hsu and ETEN26 tones were consonants | Host `testHsuReadsTonesAndHasLD`, `testEten26ReadsTonesAndHasLD`, `testLDLayouts` | Fails: `suzclz`, `subclb` | Host `hsuReadsTonesAndHasLD`, `eten26ReadsTonesAndHasLD`. Control, iOS only (fails for 8, 9, 12) |
| 15 | Equal LD and QP codes were written twice | Host `testEqualCodesAreSavedOnce`, `testLDIdenticalShortcut` | Fails: score 2 | Host `equalCodesAreSavedOnce`. Bug 1 hides it before. Fails with only this fix reverted: score 2 |
| 16 | The `cj` code length stayed active | `testLDMaxCodeLengthFollowsTable` | Fails: `甲乙` is offered | `bug16_maxCodeLengthFollowsTable`. Fails: `甲乙` is offered |
| 17 | A null code stopped the worker | `testLDFinishWorkerSkipsEmptyCodeAndLearnsNext` | Control, iOS codes are never null | `bug17_finishWorkerSkipsNullCodeAndLearnsNext`. Fails: exception in the worker |
| 18 | Ranking raised cached base scores | `testLDRankingKeepsCachedBaseScores` | Control, Android only | `bug18_rankingKeepsCachedBaseScores`. Fails: 290, 240, 210 |
| 19 | Cache keys lacked the table | `testLDCacheIsIsolatedByTable` | Control, Android only | `bug19_aliasesAreEvictedInTheirOwnTableOnly`. Fails: old list stays |
| 20 | The worker shared the open phrase | `testLDWorkerLeavesNextPhraseAlone` | Fails: `天你好` is saved | `bug20_workerLeavesNextPhraseAlone`. Fails: `女你好` is saved |
| 21 | The second word was not checked | None | Intentional exception | `bug21_typedCodeIsNoSecondWord`. Fails: `你cl` is saved |
| 22 | A toned buffer lost its front character. This fix was too narrow, see R4 and O2 | Host `testTonedFrontPickKeepsSuffixAndSavesPhrase`, `testTonedFrontPickKeepsRest` | Fails: `你` is not offered | Host `tonedFrontPickKeepsSuffixAndSavesPhrase`, `tonedPrefixSurvivesPhraseLookupAndKeepsExactPhraseFirst`. Fails: `你` is not offered |
| 23 | A learned phrase did not extend | Host `testLearnedPhraseExtends`, `testLearnedPhraseExtendsHistory` | Fails: `你好天` is missing | Host `learnedPhraseExtends`. Control, iOS only |
| A | Dual layouts kept a suffix | Host Hsu and ETEN26 tests, `testLDLayouts` | Fails at `e8073a1e`: `你hwf`, `你hzj` | Host Hsu and ETEN26 tests. Control, iOS only |
| B | A table switch saved a phrase in the new table | `testLDPhraseStaysInItsTable` | Fails: saved in `cj` | `phraseStaysInItsTable`. Fails: saved in `cj` |
| C | A ranking tie depended on typing speed | `testLDTiedPhrasesKeepBestFrontAtAnyTypingSpeed` | Fails: `尼好` is first | `tiedPhrasesKeepBestFrontAtAnyTypingSpeed`. Fails: `尼好` is first |

A, B and C are defects that were found while this gate was built.

## Found later

The first fixes of bugs 9 and 22 did not cover these cases. R numbers come from the first review, S numbers from the
second one, O numbers from daily use.
"Dictionary" tests use the complete 注音連打 dictionary (`Database/phoneticcomplete.zip`). The small tables of
the other tests cannot show what thousands of rows push out of a list. The U1 tests also use the standard table
(`Database/phonetic.zip`), which has no phrases, so LIME builds them with smart input.

| | Problem | iOS test | Android test |
|---|---|---|---|
| O1 | Picking 植物 for `56j4` left `j4` in the field | Host `testDictionaryPhraseTakesItsKeysAndFrontStays`, `testDictionaryPhraseTakesExactlyItsTypedKeys` | Host `dictionaryPhraseTakesItsKeysAndFrontStays`, `phraseTakesExactlyItsTypedKeys` |
| O2 | 植 was not offered for `56j4` | Same host test, `testDictionaryFrontCharacterStaysForEverySyllableShape` | Same host test, `frontCharacterStaysForEverySyllableShape` |
| O3 | Rows that contradict a typed tone came first | `testDictionaryTypedTonesDecideTheOrder`, `testDictionaryTonelessInputAndScoresKeepTheirOrder` | `typedTonesDecideTheOrder`, `tonelessInputAndScoresKeepTheirOrder` |
| O4 | After a pick from the scrolled strip, Enter took a wrong candidate | Not affected | Host `enterTakesFirstCandidateAfterScrolledPick` |
| R1 | A learned phrase stayed hidden until the keyboard restarted | Host `testLearnedPhraseAppearsWithoutRestart`, `testLDLearnedPhraseReplacesEveryTypedSpelling`, `testLDSlowSearchDoesNotRestoreOldRows` | Host `learnedPhraseAppearsWithoutRestart`, `learnedPhraseReplacesEveryTypedSpelling`, `slowSearchDoesNotRestoreOldRows` |
| R2 | A cancelled input left the phrase open | Host `testCancelledInputClosesPhrase`, `testKeyThatIsNoRootEndsPhrase` | Host `cancelledInputClosesPhrase`, `otherKeyClosesPhrase` |
| R3 | On ETEN 41 a runtime phrase deleted the keys after it | Host `testEtenRuntimePhraseKeepsLaterKeys`, `testLDRuntimePhraseKeepsLaterKeysOnETEN` | Host `etenRuntimePhraseKeepsLaterKeys` |
| R4 | A tone on the second syllable only removed the front character | Host `testFrontStaysWhenOnlyLaterToneIsTyped` | Host `frontStaysWhenOnlyLaterToneIsTyped` |
| R5 | On EZ a front pick deleted the rest | Not affected | Host `ezFrontPickKeepsRest` |
| R6 | A pick could lower a saved score, or change it in another table | Host `testRuntimePickKeepsHigherScore`, `testLDPickNeverLowersSavedScore` | Host `runtimePickKeepsHigherScore`, `runtimePhrasePickWritesNoScore`, `addScoreNeverLowersSavedScore` |
| R9 | Searches that ended after a pick could bring the old front back. The first version of this test could not fail | `testLDLateSearchDoesNotBringOldFrontBack` | `lateSearchDoesNotBringOldFrontBack` |
| R11 | Rows of a new table could be cached for the old one | Not affected | `tableSwitchDoesNotMixCachedRows` |
| S1 | The first of the two spaces that pick a candidate changed the order: `56j4` and a space began with 列 | Host `testSpaceTwicePicksFirstCandidate`, `testDictionarySpaceKeepsTheOrder` | Host `spaceTwicePicksFirstCandidate`, `spaceKeepsTheOrder` |
| S2 | A phrase with more characters than were typed left keys behind: 體育會 for `wu3m4cj` left `j` | Host `testPickedPhraseMovesUp`, `testDictionaryPhraseTakesEveryPrefixOfItsKeys`, `testLDConsumption` | Host `pickedPhraseMovesUp`, `phraseTakesEveryPrefixOfItsKeys`, `longerPhraseTakesEveryTypedKey` |
| S3 | A picked phrase did not move up for toned input until the keyboard restarted | Host `testPickedPhraseMovesUp`, `testDictionaryPickedPhraseMovesUp` | Host `pickedPhraseMovesUp`, `pickRefreshesEveryTypedSpelling` |
| S4 | A search during a cache reset could keep old rows | `testLDResetDuringSearchDropsItsRows` | `resetDuringSearchDropsItsRows` |
| T1 | A space that is no first tone changed the list: `56 j4` began with 列, `ej/ru` and a space with 功績, `su` and a space with 農業 | Host `testFastSpacesPickHighlightedCandidate`, `testDictionarySpaceThatIsNoToneKeepsTheList` | Host `fastSpacesPickHighlightedCandidate`, `spaceThatIsNoToneKeepsTheList` |
| U1 | With smart input a space that is no first tone changed the phrase that LIME builds: `sucl` gave 你蒿, `eji6cj84` gave 國和阿 | Host `testSpaceKeepsRuntimePhrase`, `testDictionarySpaceKeepsTheRuntimePhrase` | Host `spaceKeepsRuntimePhrase`, `spaceKeepsTheRuntimePhrase` |
| U2 | A first tone in the phrase that LIME builds: `wk4fm` and a space gave 特去, `w9 vu84` gave 大下. The released code has both right, a first fix of U1 broke them | Host `testSpaceKeepsRuntimePhrase`, `testDictionaryFirstToneBuildsTheRuntimePhrase` | Host `spaceKeepsRuntimePhrase`, `firstToneBuildsTheRuntimePhrase` |
| U4 | After a space that is no first tone the phrase that LIME builds was first but not highlighted, so the second space committed the typed keys. The fix of U1 caused it | Same tests as U1 | Same tests as U1 |
| U5 | After a forgotten first tone, Backspace and fast typing, the phrase was missing for one key: `tj g` after `tjg` | `testDictionaryFirstToneBuildsTheRuntimePhrase` | `firstToneBuildsTheRuntimePhrase` |
| U6 | iOS built nothing on a phrase with score 0 and frequency 0, as every phrase of 注音連打 has: `rup wu0` gave 今提 before 今天, `suclcl` gave 你, `su3cl3wu0` gave 你好. A character without a score stood behind a built phrase as well: 倉頡 `aabt` gave 昌月 before 㬈 | `testDictionaryPhraseWithoutScoreStartsAPhrase`, `testDictionaryCharacterWithoutScoreComesFirst` | Not affected, `spaceKeepsTheRuntimePhrase` and `characterWithoutScoreComesFirst` cover it |
| O5 | LIME built 工開賽 before 公開賽 and 非行員 before 飛行員: a phrase with a known tail came before a phrase that the related table knows | Host `testSpaceKeepsRuntimePhrase`, `testDictionaryKnownPhraseComesBeforeKnownTail` | Host `spaceKeepsRuntimePhrase`, `knownPhraseComesBeforeKnownTail` |
| U3 | The phrases of the old input method could survive a change of the method | Not affected | `tableSwitchDropsRuntimePhrases` |
| T2 | A key that is no root left the keys after the last pick in the text: `明金d1` | `testKeyThatIsNoRootEndsPhrase` | Not affected |
| T3 | iOS kept the old candidates after a pick of the first character, if a word was committed before: `smc9` after 你好, pick 女, and 孩 never appeared | `testFrontPickAfterCommitSearchesTheRest`, Host `testDictionaryMainScenarios` | Not affected, Host `dictionaryMainScenarios` covers it |
| T4 | iOS did not cancel a running search when the input ended. Its late list appeared with no keys, and Space or Enter would insert the first word | `testSlowSearchShowsNothingAfterTheInputEnds` | Not checked |
| T5 | iOS: the copy of an imported table into the keyboard ended with "database is locked" when another part of the keyboard wrote at the same time, and the new table was missing until the keyboard opened again. The released code `1ec43469` has the fault too | `testScanAndApplyWaitsForAnotherWriterOfHot`, every host test that imports a table | Not checked |
| T6 | iOS 26 and later drew the candidates blurred: the system puts an effect on the edges of every scroll view | `testCandidateScrollViewKeepsGlyphsClearOfSystemEdgeEffects`, checks nothing before iOS 26 | Not affected |
| V1 | A tone that was typed over took away every tone: `cl6` and then `3` gave 蒿, and 好 stood at about place 20. `cl33` gave 蒿 too. The released code has the fault, with 好 at place 5 for `cl63` | Host `testLastToneCounts`, `testDictionaryLastToneCounts` | Host `lastToneCounts`, dictionary `lastToneCounts`, `pickTakesReplacedTones` |
| T7 | An edited 注音 row was still found under its old keys if the input had no tones, and not under the new ones. A `.limedb` file took such rows along, or rows without a toneless code. iOS also lost the toneless code of learned words that came back with a new table | `testEditOfCodeWritesTonelessCode`, `testImportWritesTonelessCode`, `testLearnedPhoneticRowsComeBackWithTonelessCode` | `editOfCodeWritesTonelessCode`, `importWritesTonelessCode` |
| E1 | If only the query for the phrases or for the characters of the first syllable failed, for example because the database was busy, the incomplete list stayed in the cache. Now the search counts as failed: no candidates for this key, and the next search reads the table again | `testFailedExtraLookupIsNotCached` | `failedExtraLookupIsNotCached` |
| E2 | The shipped tables `cj5`, `ecj` and `wb` have no index on the code, so every search read all rows. On iOS a table that the keyboard makes from the published one had none either. The index is created after the import is saved, so an import stays when the storage has no room for the index | `testCodeIndexIsCreatedByImportAndByTheApp`, `testScanAndApplyCreatesMissingCodeIndexes`, `testImportStaysWithoutRoomForTheIndex`, `testScanAndApplyKeepsTheTableWithoutItsIndex`, `testRestoreOfAnOldBackupCreatesTheMissingCodeIndexes` | `missingCodeIndexesAreCreatedByTheApp`, `importCreatesMissingCodeIndex`, `importStaysWithoutRoomForTheIndex`, `restoreOfAnOldBackupCreatesTheMissingCodeIndexes` |
| P1 | Android: words picked in the present field were not learned as related words if LIME or the settings of the keyboard opened, or a table changed, before the field ended. The new SearchServer or the reset of the caches emptied the list of picks. The released code `1ec43469` has the fault too | Not affected: the app is a process of its own, and nothing in the keyboard calls the reset that empties the list | `picksStayUntilTheInputEnds`, Host `openingLimeKeepsThePair`, `openingTheSettingsOfTheKeyboardKeepsThePair`, `newKeyboardServiceLearnsThePicksThatAreLeft`, controls `endInputLearnsThePair`, `picksOfTwoFieldsAreNoPair` |
| P2 | Android: a picked word without related words was sometimes not learned, neither its score nor its pair. The search for related words, which finds none, cleared the pick on its own thread before the learning got it. The released code `1ec43469` has the fault too | Not affected: the pick itself goes to the learning | `pickWithoutRelatedWordsIsLearned` |
| P3 | Android: a reset of the caches from another thread, while LIME built a phrase, could end the search with an error that nothing catches (#373). The released code `1ec43469` has the fault too | Not affected: the reset takes the lock of the search, and only tests call it | `resetDuringTheSearchOfAPhraseIsNoError`, control `changedTableDropsTheBuiltPhrase` |
| R10 | A clear could change the lists of a running search | `testLDClearWaitsForRunningSearch`, a guard only: it passes on the old code too | Not affected: the methods are synchronized |

Known exceptions of O5: with `Database/phonetic.zip` 哪個人 and 有個人 give 那個人. That table also gives 那 the readings
`s83`, `so3` and `u.3`, and the related table knows 那個人 but only the tail 個人 of the other two.
With the same table and every tone typed, 台灣大學 gives 臺灣大學 and 台中港 gives 臺中港.

Among the phrases that LIME builds, input without tones follows the same order: a phrase that the related table knows as
a whole comes before one with only a known tail. LIME does not build every phrase: with
`Database/phonetic.zip` `ej/d9n9` gives 公開思, not 公開賽.

## Order of the candidates

With a typed tone, such as `56j4`: up to three phrases that match every typed tone, five characters of the first
syllable, the other matching phrases, the other characters, and last the rows that contradict a tone. A phrase matches
if each of its characters has the typed reading in the table. A neutral tone after the first syllable fits every tone.
A phrase for all typed keys comes before one for the complete syllables only. Equal phrases are sorted by their score.

Without a tone, such as `sucl`, the phrases keep their order. Characters of the first syllable take the places of the
other single characters, and at most three rows stand before them. A single syllable such as `5j` keeps its list.

The first space after an input becomes a part of it, and the second one picks. The space changes the list only as a
first tone:

- After a typed tone it changes nothing, also when more keys follow: `56 j4` is `56j4`.
- After one syllable without a tone it is the first tone if the table has a character for it, as in `wu0` and a space.
  `su` has none, so `su` and a space keeps 你 first.
- After several syllables it is the first tone only if every earlier syllable has a typed tone or a space, and a phrase
  has it there: `rup wu0` and a space. Input without tones keeps its list: `ej/ru` and a space keeps 攻擊 first.
- The phrase that LIME builds with smart input follows the same decision, with one difference: a character with the
  first tone is enough, because the table can have no phrases. `wk4fm` and a space builds 特區.
- Between two syllables that would join without it, it always stays: `5 ul4` is 只要, `5ul4` is one syllable.

Of several tones in a row the last one counts, if the syllable has a character with it. `cl63` is searched as `cl3`, `su3cl63`
as `su3cl3` and `2k37` as `2k7`. The space is the first tone here, so `cl 3` is `cl3`. The typed keys stay in the field:

- If the table has no such character, all typed tones stay and the list is the one of the released order: `su37` and `su372k`
  keep 你, because ㄋㄧ˙ has no character. This is also the case for somebody who types the dot of ㄉㄜ˙ before its syllable.
- The search, the phrase that LIME builds and the pick ask the same method, `LimeDB.lastTones`. A pick of 好 takes all of
  `cl63`. A built phrase is saved without tones. Backspace gives the list of `cl6` again.
- It looks into the table only after two tones in a row: two short lookups in the index of the codes for such a key. All other
  input has the same number of lookups as before.
- Standard keys and ETEN 41: the rule applies. ETEN 41 has its own tone keys 1 2 3 4, so `hz23` is searched as `hz3`.
- Hsu and ETEN26: nothing changes. The key after a tone is a consonant there.

**Control** means that the bug does not exist on that platform or that the old code passes. The test protects the correct behavior.

## Exceptions

- Bug 21 on iOS: the second word keeps the check of the first word on purpose.
- LD and this order need a suggestion count (建議字顯示數量 in the settings) that is not 0. With 0 only exact rows are searched, so `56j4` offers neither 植物 nor 植.
- A first tone that is typed without its key can join two syllables into one. `5ul4` does not offer 只要. With a space for the first tone it does. This limit is older than the fixes here.
- The space rule makes `sucl w` equal to `suclw`. For input without tones that is longer than a phrase, the phrase is further down the list, as before.
- If the syllable has no character with the last tone, all typed tones stay, also in the learned code of a single character: a pick of
  the phrase that LIME builds for `su37cl3` can save 你 with `su37`. The released code does this for every double tone.
- If the lookup of the last tone fails with a database error, the pick treats it like a syllable without a character: 好 out of
  `cl63wu0` then takes `cl6` and leaves `3wu0`. It needs two tones in a row and an error in that moment. No wrong list is kept.
- The last tone also counts if it was the slip: `cl36` gives 號, and 好 comes back with Backspace.
- With smart input the parts of an input are searched on their own. If the last syllable has no character with its last tone, but
  its last keys have one, the phrase that LIME builds can use that one: `-4yj036` gives 二資完, before it was 二資灣.
- The space rule does not apply to Hsu and ETEN26, which keep their own order.
- Hsu and ETEN26 have no LD. A pick consumes the full buffer on both platforms.
- A key that is no root, such as `?`, commits the word, and on iOS its related words do not appear after that key. The
  fix of T4 cancels their search, because they would not fit after the `?`. Android does not cancel it, so they can still appear there.
- iOS 27.2 draws a keyboard of its own while LIME starts. If LIME needs more than about five seconds, that keyboard can stay
  visible under the keys of LIME. The released code `1ec43469` shows it too. The iOS keyboard tests open the keyboard again before they
  type, and the log of the gate says so each time (`LDQP note`).
- On iOS 27.2 XCUITest sometimes sees no keys of LIME although the keyboard is completely drawn. The test then opens the keyboard again and
  says so in the log (`LDQP note`). When a field is opened again, it does that only if the same keyboard process still runs and the keys are
  on the screen. A keyboard process that ended by itself fails the test. The cause is not known, and VoiceOver was not tested in this state.
- Limit of T5: the copy waits up to five seconds for the other write. If it still fails, the keyboard keeps its old table without a
  message, and the start clears the saved error. The next time the keyboard opens, it copies again.
- How a user can get T5: only if the related words of the keyboard are empty when it starts and a new table waits. Clearing them in the
  app and importing a table did not cause it on an iOS 27.2 simulator, because the keyboard fills them again within a second. iOS would have to
  end the keyboard in that second. The host tests empty them directly, so they meet the fault.
- Who gets the index of E2: on Android every search uses it after the LIME app was opened once, or after an import. On iOS the keyboard
  has its own tables. It gets the index with the next change that it takes over from the app, for example an import. Only updating LIME
  changes nothing until then: the searches work as before, only slower. The keyboard never creates an index because it opens.
- Path 3 (picking a runtime phrase) saves no QP row yet. The tests expect only `sucl`.
- Hsu and ETEN26 keep their own candidate order. For a fully toned input iOS also offers the first character, Android does not.
- Android host tests share the LIME process. They restart the keyboard service and clear its caches, not the process.
- Android tests of `PhraseLearning` cannot run on pre-fix code, because the class did not exist. They are extra to the tests in the table.
- iOS pre-fix unit tests needed two test-only shims: access to `maxCodeLength`, and `runtimeLearningCode` returning the typed keys, as the old code did.
