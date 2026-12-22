# LD/QP regression gate

LD saves phrases from continuous typing with front picks. QP finds them by the first key of each
character. This gate keeps the 23 fixed LD/QP bugs fixed.

- Run: `python3 scripts/ldqp_gate.py ios` (creates and deletes its own simulator, or `--device UDID`)
  and `python3 scripts/ldqp_gate.py android` (one connected emulator). Android replaces the installed LIME. `--full` adds the complete unit suite.
- Required tests: `scripts/ldqp_required_tests.txt`. A missing, skipped, failed or empty result fails the gate.
- Pull requests: `.github/workflows/ldqp-gate.yml`. The check to require is **LDQP gate**.
- Pre-fix code is `1ec43469`. "Fails" means that the test ran there and failed with the wrong value of the bug.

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
| 9 | Toned rows were saved and not found again | Host `testRuntimePhraseIsFoundByBothSpellings`, `testLDRuntimeToneVariantsWriteOnce` | Fails: `su3cl`, `su3cl3`; `ㄋ` with smart input off | Host `runtimePhraseIsFoundByBothSpellings`. Fails: `su3cl`, `su3cl3` |
| 10 | The old front stayed in the list | Host `testFrontPickDropsRuntimeHistory`, `testLDHistoryAndOrder` | Fails: `你好` is first | Host `frontPickDropsRuntimeHistory`, `testLDFrontPickClearsHistory`. Fails: `你好` is first |
| 11 | Backspace to empty left the phrase open | Host `testBackspaceToEmptyClosesPhrase` | Fails: `你天` is saved | Host `backspaceToEmptyClosesPhrase`. Fails: `你天` is saved |
| 12 | The next word joined the open phrase | Host `testEndInputDiscardsOpenPhrase`, `testLDTableSwitchAndInterruptedSequence` | Control for the host test | Host `hsuReadsTonesAndHasNoLD`, `endInputDiscardsOpenPhrase`. The Hsu test fails: `你你好` is saved. The other is a control |
| 13 | A cached list skipped the history | Host `testRepeatedInputStillLearns` | Fails: nothing is saved | Host `repeatedInputStillLearns`. Control, iOS only (fails for C) |
| 14 | Hsu and ETEN26 tones were consonants | Host `testHsuReadsTonesAndHasNoLD`, `testEten26ReadsTonesAndHasNoLD`, `testLDLayouts` | Fails: `suzclz`, `subclb` | Host `hsuReadsTonesAndHasNoLD`, `eten26ReadsTonesAndHasNoLD`. Control, iOS only (fails for 8, 9, 12) |
| 15 | Equal LD and QP codes were written twice | Host `testEqualCodesAreSavedOnce`, `testLDIdenticalShortcut` | Fails: score 2 | Host `equalCodesAreSavedOnce`. Bug 1 hides it before. Fails with only this fix reverted: score 2 |
| 16 | The `cj` code length stayed active | `testLDMaxCodeLengthFollowsTable` | Fails: `甲乙` is offered | `bug16_maxCodeLengthFollowsTable`. Fails: `甲乙` is offered |
| 17 | A null code stopped the worker | `testLDFinishWorkerSkipsEmptyCodeAndLearnsNext` | Control, iOS codes are never null | `bug17_finishWorkerSkipsNullCodeAndLearnsNext`. Fails: exception in the worker |
| 18 | Ranking raised cached base scores | `testLDRankingKeepsCachedBaseScores` | Control, Android only | `bug18_rankingKeepsCachedBaseScores`. Fails: 290, 240, 210 |
| 19 | Cache keys lacked the table | `testLDCacheIsIsolatedByTable` | Control, Android only | `bug19_aliasesAreEvictedInTheirOwnTableOnly`. Fails: old list stays |
| 20 | The worker shared the open phrase | `testLDWorkerLeavesNextPhraseAlone` | Fails: `天你好` is saved | `bug20_workerLeavesNextPhraseAlone`. Fails: `女你好` is saved |
| 21 | The second word was not checked | None | Intentional exception | `bug21_typedCodeIsNoSecondWord`. Fails: `你cl` is saved |
| 22 | A toned buffer lost its front character | Host `testTonedFrontPickKeepsSuffixAndSavesPhrase`, `testTonedFrontPickKeepsRest` | Fails: `你` is not offered | Host `tonedFrontPickKeepsSuffixAndSavesPhrase`, `tonedPrefixSurvivesPhraseLookupAndKeepsExactPhraseFirst`. Fails: `你` is not offered |
| 23 | A learned phrase did not extend | Host `testLearnedPhraseExtends`, `testLearnedPhraseExtendsHistory` | Fails: `你好天` is missing | Host `learnedPhraseExtends`. Control, iOS only |
| A | Dual layouts kept a suffix | Host Hsu and ETEN26 tests, `testLDLayouts` | Fails at `e8073a1e`: `你hwf`, `你hzj` | Host Hsu and ETEN26 tests. Control, iOS only |
| B | A table switch saved a phrase in the new table | `testLDPhraseStaysInItsTable` | Fails: saved in `cj` | `phraseStaysInItsTable`. Fails: saved in `cj` |
| C | A ranking tie depended on typing speed | `testLDTiedPhrasesKeepBestFrontAtAnyTypingSpeed` | Fails: `尼好` is first | `tiedPhrasesKeepBestFrontAtAnyTypingSpeed`. Fails: `尼好` is first |

A, B and C are defects that were found while this gate was built.

**Control** means that the bug does not exist on that platform or that the old code passes. The test protects the correct behavior.

## Exceptions

- Bug 21 on iOS: the second word keeps the check of the first word on purpose.
- Hsu and ETEN26 have no LD. A pick consumes the full buffer on both platforms.
- Path 3 (picking a runtime phrase) saves no QP row yet. The tests expect only `sucl`.
- Android host tests share the LIME process. They restart the keyboard service and clear its caches, not the process.
- Android tests of `PhraseLearning` cannot run on pre-fix code, because the class did not exist. They are extra to the tests in the table.
- iOS pre-fix unit tests needed two test-only shims: access to `maxCodeLength`, and `runtimeLearningCode` returning the typed keys, as the old code did.
