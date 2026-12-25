# Issue #368: Picked words are not learned as related words if LIME opens before the field ends (Android)

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/368
- State: **confirmed defect; repaired in pull request #370, which is merged; not in a release yet**
- Repair: commit `2dd41b78`
- Classification: learning lost. Saved data is not changed or lost.
- Affected release: LIME 6.1.38, by reading its code. Older releases were not checked.
- Platforms: Android. iOS is not affected, by reading the code.
- Related: #369, found by the same tests and with a cause of its own
- Last reconciled: 2026-12-25

## Problem statement

LIME collects the words that the user picks in a field and learns the pairs of neighbours when the input ends. If LIME, or the settings in the menu of the keyboard, opened before that, the pairs of this input were not learned. A frequent pair did not become a phrase of the table either.

The score of each single word is saved at once and was not affected.

No user has reported this. Two tests of the first complete run of all Android tests on GitHub found it: the pair 你 and 好 kept the score 20 instead of 21.

## Root cause

- `SearchServer.scorelist` holds the picks. It is static, and LIME, its settings and the keyboard run in one process, so they share it.
- `SearchServer.clear()` emptied this list together with the caches. The constructor calls it through `initialCache()`, so each new `SearchServer` lost the picks. LIME and its settings make one when they open.
- `resetCache(true)` leads to the same call at the next search. The import of a table and other changes of the database use it, also while the user types.

On iOS the app is a process of its own. `initialCache()` and `clear()` empty the list there too, but only tests call them, and `resetCache()` does not touch the list. When the keyboard replaces its `SearchServer`, the old one learns its picks first.

## Fix

- `clear()` empties only the caches. The list of picks is no cache.
- Only `postFinishInput()` takes the list. It copies and empties it under one lock, so a pick from another thread is in this input or in the next one, never lost and never learned two times.
- `LIMEService.onCreate()` calls `postFinishInput()`. Android can end a keyboard service without the end of its input. The new service then learns what is left, and the last word is no pair with the first word of the next input. Before, the constructor threw these words away.

## Consequences

- More pairs are learned than before, as the user expects.
- Words that LIME did not learn before the update cannot be found again. The next input of the same words learns them.

## Why no regression test found it

- The older tests of the learning ended the input before they looked at the database.
- The tests that open LIME first came with #349, but they were not in the required list of the gate, so the checks of #349 did not run them.

## Regression tests now

All are in the required list of the gate.

| Test | Code before the repair | With the repair |
|---|---|---|
| `LDQPRegressionTest.picksStayUntilTheInputEnds`: a new `SearchServer`, `initialCache()`, and `resetCache(true)` with a search | red: no pair is learned | green |
| `LDQPHostTest.openingTheSettingsOfTheKeyboardKeepsThePair` | red: the score of the pair stays 20 | green |
| `LDQPHostTest.openingLimeKeepsThePair` | red: the score of the pair stays 20 | green |
| `LDQPHostTest.newKeyboardServiceLearnsThePicksThatAreLeft` | red: the score of the pair stays 20 | green |
| `LDQPHostTest.endInputLearnsThePair`, a control | green | green |
| `LDQPHostTest.picksOfTwoFieldsAreNoPair`, a control | green | green |

`openingLimeKeepsThePair` makes the `SearchServer` itself, because LIME does not make one during a test. The test with the settings uses the real one.

## Still open

- [ ] The checks on GitHub.
- [ ] The steps of the issue by hand on a phone.
- [x] Merge.
- [ ] Release.
