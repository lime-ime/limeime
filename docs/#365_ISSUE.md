# Issue #365: Typing during a change of the input method can end the iOS keyboard

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/365
- State: **confirmed by tests on a simulator and an emulator; repaired in pull request #367, which is merged; not in a release yet**
- Repair: commit `23134fa6`
- Classification: crash of the keyboard on iOS, keys read wrongly on Android. Saved data is not lost.
- Affected release: LIME 6.1.38, by reading its code. Older releases were not checked.
- Platforms: iOS and Android
- Last reconciled: 2026-12-25

## Problem statement

After a change of the input method, LIME looks up the first keys in the background while the user already types. Both use the same maps of the keys. On iOS, two threads that change such a dictionary at the same time can end the keyboard. What was saved stays, but words picked just before, and not learned yet, are not learned.

On Android, a thread can find only one of the two maps of 倚天26 or 許氏. It then reads the keys wrongly, and the wrong name of the keys stays in the cache.

No user has reported this. It was found when one run of a Mac program with the shared iOS code ended in `LimeDB.preProcessingForExtraQueryConditions`. 40 further runs of that program did not show it, so it is rare.

## Root cause

- iOS: the dictionaries in `LimeDB` (`keysDefMap`, `keysDualMap`, `remapCacheInitial`, `remapCacheFinal`) had no lock. The same is true for some texts: the name of the table, the type of the 注音 keyboard, the last code and the selection keys. `SearchServer.clear` and `initialCache` emptied three caches without the lock of these caches. Only tests call these two functions.
- Android: `keysDefMap`, `keysReMap`, `keysDualMap` and `selKeyMap` were plain `HashMap`s, which are not made for several threads. The search, the cache, the learning and, at a pick, the screen use the first three.
- Android stored the first map before the `final_` map.
- Android checked `lastValidDualCodeList` and read it again later. A search in between can set it to null, which ends LIME.

## Fix

- iOS: a small wrapper `Locked` gives each of these values its own lock. The lock is held only while the value is read or changed. No function is called and no query runs in that time, so no lock is taken twice and two locks can never wait for each other. The functions now work with the map that they found or made and do not read the dictionary again.
- Android: `ConcurrentHashMap` for the four maps, the `final_` map first, and one read of `lastValidDualCodeList`.
- iOS also stores the `final_` map first.

## Consequences

- What the keyboard shows and learns does not change.
- Two threads can still build the same map at the same time. Both get the same result, and the second one replaces the first.

## Why no regression test found it

The tests used one thread at a time for the maps. None changed the input method during typing.

## Regression tests now

- iOS: `LimeDBTest.testTypingDuringChangesOfTheInputMethodKeepsTheKeyMaps`. Four threads read keys while the maps are filled again and again, and while another thread changes the input method and the 注音 keyboard. The names of the keys must stay right.
- Android: `LimeDBTest.searchDuringTheSetupOfTheKeyMapsReadsTheRightKeys`. It reads keys at the moment when the first map becomes visible, so it does not depend on chance.
- Android: `LimeDBTest.keyMapsAreMadeForSeveralThreads` checks the type of the three maps. Errors inside a plain `HashMap` depend on chance, so no test provokes them.

All three are in the required list of the gate.

Results of the iOS test as a Mac program with the shared code:

| Code | Runs | Result |
|---|---|---|
| before the repair | 10 | all 10 ended with a crash |
| after the repair | 25 in a row | all passed |
| after the repair, with the thread checker | 1 | no report |

A wider program (search, pick, learning, emoji and related words on several threads during changes of the input method) gave 21 reports of the thread checker before the repair. After the repair, three runs gave none.

## Results

Both runs used #367 (`1bc68eb5`), on an iPhone simulator with iOS 18.1 and on an Android emulator.

| Test | Old code | Repaired code |
|---|---|---|
| `testTypingDuringChangesOfTheInputMethodKeepsTheKeyMaps` (iOS) | the app crashes in `LimeDB.keyToKeyName` | passes |
| `searchDuringTheSetupOfTheKeyMapsReadsTheRightKeys` (Android) | fails, 倚天26 reads 3 of 6 inputs wrongly | passes |
| `keyMapsAreMadeForSeveralThreads` (Android) | fails | passes |

The old code is the branch of #367 (`1bc68eb5`) without the repairs of #363, #364, #365 and the emoji on Android. LIME 6.1.38 itself was not run.

- The complete iPhone unit suite with the repairs: 1,420 passed, 5 skipped, no failure. All 214 required tests passed. The 5 skipped tests are older ones that switch themselves off.
- Android with the repairs: all 20 required tests on the computer and all 214 on the emulator passed.

The Android test stops at the moment between the two maps. How often this happens in use is not known. The value that is now read once has no test.

## Still open

- [x] Run the iOS test on a simulator, before and after the repair.
- [x] Run the Android tests, before and after the repair.
- [x] The gate of #367 on GitHub passes on `1bc68eb5`. Android: 20 of 20 on the computer, 214 of 214 on the emulator, 30 of 30 with the real keyboard. iOS: 214 of 214, and 27 of 27 with the real keyboard.
- [ ] Merge and release.
