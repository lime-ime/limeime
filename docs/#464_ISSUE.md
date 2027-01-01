# Issue #464: Voice text is lost after leaving a text field and coming back

Issue: https://github.com/lime-ime/limeime/issues/464

## Current status

The repair is on `lime7`. The same repair is tested for LIME 6 and waits for the merge into `master`. It is not in a release yet.

## Problem statement

With LIME's own recognition screen, the user leaves a text field, comes back and taps the microphone. The speech is recognised, but nothing is written. Without leaving a field first it works.

## Reproduction and evidence

`master`, Android 11 emulator, no Google voice keyboard, a test recognizer that returns a fixed text. Focus a field, go to the home screen, return to the field, tap the microphone. Without the repair the text was not written, 3 of 3 times. With it, 3 of 3 on Android 11 and 3 of 3 on Android 15.

## Affected platforms

Android: LIME 6.1.39 and `lime7` have the same code by reading the source. Phones that switch to a voice keyboard do not use this path.

## Root cause

LIME stopped listening for the recognised text when a field was left, and started listening again only when the keyboard process started.

## Fix

LIME listens from the start of the keyboard service until the service is destroyed. It registers once, in `onCreate`, and unregisters in `onDestroy`. The log now records the length of the recognised text instead of the text.

## What stays the same

- The recognition screen and the way the text is written are unchanged.
- No feature is switched off, hidden or limited.

## Why no regression test found it

No test left a field before the voice input.

## Regression tests now

`LIMEServiceVoiceAfterFieldChangeTest/voiceTextArrivesAfterLeavingAField` leaves a field and then delivers a recognised text. It failed without the repair and passes with it.

## Still open

A real phone and real speech.

## Known limits

- The emulator steps used a test recognizer, not a speech service.
