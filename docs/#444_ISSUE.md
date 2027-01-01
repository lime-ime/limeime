# Issue #444: After a keyboard restart an SMS field gets no Chinese input

Issue: https://github.com/lime-ime/limeime/issues/444

## Current status

Repaired on `lime7`. The same change applies to `master` but has not been built or tested there.

## Problem statement

Steps: focus the field of a new message, end the keyboard process, tap the field, type `g` then `4`.

Expected: 注音 candidates. Actual: the raw keys `g4` without candidates, although the 注音 keys are shown.

## Affected platforms

Android. The same code is on `master`; LIME 6 was not tried on a device.

## Root cause

For a field of the type short message, `LIMEService.initOnStartInput` only set the keyboard picture and left. It did not call `initialIMKeyboard()`, which gives the search service the table of the input method and sets whether number and symbol keys compose. A new process has none of this until another field has had the keyboard.

## Fix

The short-message branch now calls `prepareImKeyboardConfigForChineseDraw(true)` and `initialIMKeyboard()` first.

## What stays unchanged

The branch still starts in Chinese whatever language mode was saved, and still sets the keyboard mode of a message field (`MODE_IM`) afterwards, which decides the Enter key. Other field types are unchanged.

## Why no test found it

No test started a new service with a short-message field as its first field.

## Which check finds it now

`LIMEServiceShortMessageStartTest`: a new service starts a short-message field, and the test checks the table, the number and symbol mappings and the keyboard mode.

## Results

| Check | Before | After |
|---|---|---|
| The new test | fails: the table was not set | passes |
| Steps above on an Android 15 emulator | `g4`, no candidates | candidates 市 是 事 |

Not tested: a real device, other input methods than 注音 in these steps, and other messaging apps.
