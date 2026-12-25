# Issue #373: A reset of the caches while LIME builds a phrase can end the keyboard (Android)

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/373
- State: **confirmed defect; repaired on its own branch, not merged and not in a release yet**
- Repair: commit `c654fa2d`
- Classification: an error that by the code ends the keyboard. Saved data is not changed or lost.
- Affected release: LIME 6.1.38, by reading its code. Older releases were not checked.
- Platforms: Android. iOS is not affected, by reading the code.
- Related: #368, where the same reset emptied the list of the picks
- Last reconciled: 2026-12-25

## Problem statement

With 中文智慧組詞, LIME builds a phrase from the typed keys, for example 你好 for `sucl`. If the caches were reset in the middle of this work, the search could end with an `IndexOutOfBoundsException`. `LIMEService` does not catch it on this thread, so by the code the keyboard ends. Pairs of words that were picked but not learned yet are then lost.

The error was seen in tests, not in the keyboard. No user has reported it. It was found while a test that failed at random was examined.

## Root cause

- `suggestionLoL` and `bestSuggestionStack` in `SearchServer` are static. They hold the phrase that is being built.
- `initialCache()` replaces both without a lock. The search on its own thread read these fields again and again, for example `isEmpty()` on the old list and then `remove()` on the new, empty one.
- `initialCache()` runs when another `SearchServer` starts, for example when LIME or its settings open, after changes in the pages of LIME, and at the next search after `resetCache(true)`, for example after an import.

On iOS, `initialCache()` and `clear()` take the same lock as the search, and only tests call them.

## How often

A test on an emulator typed without a pause, while another thread reset the caches ([run](https://github.com/lime-ime/limeime/actions/runs/51698641773)):

| Pause between two resets | Inputs | Searches that ended with the error |
|---|---|---|
| no resets | 215,420 | 0 |
| 5 ms | 194,094 | 6 |
| none | 46,567 | 1,418 |

LIME itself resets the caches only at the few moments above, so the error is much rarer in use.

## Fix

- The search takes both lists once at its start and works on them. After a reset, the rest of this search works on the old lists, and nobody reads them.
- The learning of a picked phrase also takes the list once.
- Both fields are `volatile`, so that a thread sees the new lists.

Two other ways were not used:

- A lock in `initialCache()`. This function often runs on the main thread, which would then wait for the search.
- To leave the lists alone in a reset. The complete tests showed that the phrase of an earlier input then stays, also after 中文智慧組詞 is switched off.

## Consequences

- The reset does not wait for a search.
- A phrase that is being built during a reset is still missing until the next input. The words of the table still appear. This is as before.

## Why no regression test found it

No test reset the caches from another thread during a search. One test held the lists itself while a waiting reset replaced them, and failed at random.

## Regression tests now

Both are in `LDQPRegressionTest` and in the required list of the gate.

| Test | Code before the repair | With the repair |
|---|---|---|
| `resetDuringTheSearchOfAPhraseIsNoError`: the reset comes from another thread in the middle of a search and does not wait for it | red: `IndexOutOfBoundsException` | green |
| `changedTableDropsTheBuiltPhrase`, a control | green | green |

The first test ran on the old code in [this run](https://github.com/lime-ime/limeime/actions/runs/51700321377). The complete Android tests pass with the repair, 70 on the computer and 1,455 on emulators; 8 others are switched off in the source ([run](https://github.com/lime-ime/limeime/actions/runs/51701786080)).

The same change in the learning of a picked phrase has no test of its own.

## Still open

- [ ] The gate on GitHub.
- [ ] Merge and release.
