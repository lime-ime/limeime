# Issue #451: 行列10 writes 乙○風 for the number 2026

Issue: https://github.com/lime-ime/limeime/issues/451

## Current status

Repaired in lime-core (https://github.com/jrywu/lime-core/issues/21). LIME 7 takes the repair with the lime-core commit of this branch.

## Problem statement

Steps: 行列10, type `2026`, then Space.

Expected: `2026` is written. Actual: 乙○風, and after a first repair 乙：風.

## Affected platforms

LIME 7 on Android and iOS. LIME 6 writes `2026`.

## Root cause

lime-core joins parts only if each step is known. A step with a character that is not Chinese, for example ○ or ：, was not checked. The joined text then had no mark that says it is only a guess, so the apps wrote it in place of the typed keys.

## Fix

In lime-core: a joined text from digit keys gets the mark `LIME_LD_LOOSE` if only signs join its characters. The apps already write the typed keys for a first result with this mark. No code of LIME changes.

## What stays unchanged

The candidate list and its order. The user can still pick the joined text. 注音 is not changed, because there the digit keys are 注音 signs. Letter keys are not changed.

## Why no test found it

A test did find it: the test below failed on `lime7` when lime-core changed its rule for joined texts.

## Which check finds it now

- Android: `DefaultChoiceTest.typedKeysAreWrittenWhereTheGuessWasWrong`
- iOS: `KeyboardViewControllerTest.testTypedKeysAreWrittenWhereTheGuessWasWrong`

## Results

| Check | lime-core 25dc3048 | with the repair |
|---|---|---|
| Android test | fails: 乙：風, not 2026 | passes |
| iOS test | not run with this commit | passes |

Not tested: a real device. A joined text with two Chinese characters side by side, for example 乙，風景, can still replace a typed number.
