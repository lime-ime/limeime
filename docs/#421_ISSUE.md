# Issue #421: First-tone Space on 許氏 and 倚天26 loses the characters (iOS)

Issues: https://github.com/lime-ime/limeime/issues/421 and the follow-up in https://github.com/lime-ime/limeime/issues/257

## Status

The repair is not in a release yet. It is intended for LIME 6.1.40. Test results are from a Simulator.

## Problem statement

On the iPhone, with 注音 set to 許氏 or 倚天26, a syllable followed by Space (the first tone) does not offer its characters: `bm` does not offer 班, `jn` does not offer 真, and `jew` does not offer 交. A second Space commits a wrong text, for example ㄅ, 之 or 只要. Tones 2 to 4 work. Android is not affected.

## Affected versions

iOS LIME 6.1.39 (reported) and `master` up to `eccc7e99aab9f6918d1f605e3db14978f2ba9435`. The repair of the multiple-key remap in 6.1.39 fixed tones 2 to 4, but not the first tone.

## Cause and repair

Keys of these layouts have two meanings, so the lookup also queries every other reading of the typed code. The first tone is a trailing Space, and the other readings kept that Space in their query. The tables store first-tone characters without it, so the reading was found to have no row and was dropped.

Android trims each generated reading before the query. iOS now does the same. The column is still chosen from the untrimmed reading, so a reading with a tone still queries `code`. A reading with a Space inside, which is not a first tone at the end, already had its spaces removed and does not change.

One difference from Android remains: Android uses the untrimmed reading for the range of partial matches, iOS uses the trimmed one, as its main lookup does. Exact matches come first on both.

## Why no regression test found the fault

The 許氏 and 倚天26 tests typed tones 2 to 4 or no tone. The first-tone tests used the standard 注音 layout. No test joined a two-meaning layout with the first-tone Space, and none used `phonetic.limedb`, the table that the app downloads today.

## Regression tests that find it now

- iOS `LimeDBTest`: `testDualLayoutFirstToneSpaceOffersTheCharacters` — 許氏 and 倚天26 with `phonetic.limedb`, `phonetic.zip` and `phoneticcomplete.zip`. The build now copies `phonetic.limedb` into the test bundle, not into the app or the keyboard.
- iOS `LDQPHostUITest`: `testDualLayoutFirstToneSpaceOnScreen` — taps on the real keyboard with `phonetic.limedb`.

## Verification

Xcode 27.3, iPhone Simulator, iOS 27.3.

- Database test without the repair: failed. No 許氏 case (`bm`, `jn`, `jew`) and neither 倚天26 `bm` nor `gn` offered its character, with any of the three tables.
- Database test with the repair: passed.
- Related first-tone and two-meaning key tests (8) with the repair: passed.
- Screen test `testDualLayoutFirstToneSpaceOnScreen` with the repair: passed.
- Screen check with the repair and `phonetic.limedb`: after the first Space nothing is committed, and 班, 真 and 交 are among the first candidates. The second Space commits the marked candidate: 許氏 `bm` → 班, `jn` → 真, `jew` → 教 (交 is second), 倚天26 `bm` → 班. The tones 2 to 4 of `jew` offer 嚼, 腳 and 叫.
- Screen check without the repair: all four first-tone cases failed.
- LIME 7 (`c96439035a025e0dfe026ec50118089dbd98c753`, database lookup with `phonetic.limedb`): does not have this fault.

## Uncovered

No physical device. The 許氏 layout with symbol keys (`hsu_symbol`) was not tapped on screen.
