# Issue #250: Android symbol-mode switch dismisses LIME in Pikmin search

Issue: https://github.com/lime-ime/limeime/issues/250

## Current status

- **LIME gets lower on 123, and this is repaired.** In LIME 6.1.38 the keyboard loses 225 of 835 pixels when the user taps 123. With the repair it keeps its height. The repair is on the branch that also adds this section. It is not in a release yet.
- **Pikmin was not tested.** A test field that closes a keyboard that gets lower shows the same picture as the report: the symbol page appears for a moment, then LIME closes. That Pikmin does the same is a guess. It must be checked in Pikmin before the issue is closed.

The sections from "Classification" on are the analysis from before these tests.

## What was found: 123 makes the keyboard lower

### Problem statement

A tap on 123, or a long press on it for the number pad, changes the height of LIME. An app sees each change. If an app understands a lower keyboard as a keyboard that is closing, it can end the input, and the user reaches no numbers and symbols.

### Reproduction and evidence

LIME 6.1.38 and the repair, Android 15 emulator, 1080 x 2220 pixels. Heights of the whole keyboard with the candidate bar, in pixels:

| Keyboard | Letters | 123, before | 123, repaired | Number pad, before | Number pad, repaired |
|---|---|---|---|---|---|
| 倉頡 with number row | 835 | 610 | 835 | 738 | 835 |
| 倉頡 without number row | 715 | 610 | 715 | 738 | 715 |
| With number row, landscape | 579 | 380 | 579 | 612 | 579 |
| Without number row, landscape | 485 | 380 | 485 | 612 | 485 |

The height also stays the same with the split keyboard, the one-handed keyboard on the left, arrow keys, and the sizes 0.8 and 1.2, on all three symbol pages and on the way back to the letters.

"Closing field" is a test field that closes the keyboard as soon as it gets lower:

| Closing field, tap on 123 | 6.1.38 | With the repair |
|---|---|---|
| English and 注音 layouts, also while keys are being typed | LIME closes in less than a tenth of a second | LIME stays open and shows the symbols |

One of the four runs on 6.1.38 ended with an error of the test before the tap. The other three closed.

### Affected platforms

Android, LIME 6.1.38. The report also names 5.2.4, which was not tested. iOS uses another keyboard and was not tested.

### Root cause

`LIMEService.switchKeyboard` did two things for the symbol pages and the number pad:

- It called `forceHideCandidateView()`. The bar went away, with its 105 pixels.
- `LIMEKeyboardSwitcher` loaded a page with four rows. A keyboard with a number row has five, so 120 more pixels went away.

Whether this is the cause in Pikmin is not proven. It fits the report: the symbol page is visible for a moment, both input methods fail, and only some fields are affected.

### Fix

- The candidate bar stays, empty, on the symbol pages and the number pad (`showEmptyCandidateToolbar()`).
- `LIMEKeyboardSwitcher.keepHeight()` remembers the height of the keyboard that is replaced, and `LIMEBaseKeyboard.fitHeight()` stretches or shrinks the rows of the new page to it.

What the user sees:

- After a keyboard with a number row, the symbol keys are a little taller.
- The number pad is lower than before where it was higher than the letters.
- The emoji and microphone buttons stay visible on these pages.

What stays as it was: the letters, the English keyboard, and what every key does.

### Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. The tests existed, but none could find this:

- **They tested only a part.** Tests of `switchKeyboard(-2)` in `LIMEServiceTest` use a keyboard switcher that does nothing, or ignore every exception. None measures the keyboard.
- **Nobody had written down that the height must stay.** No document names it as a rule for Android.
- **It needs a special app.** A normal text field accepts a lower keyboard.

### Regression tests now

`LIMEServiceTest/symbolPagesKeepHeight` measures the keyboard with the bar on each symbol page and on the number pad. It failed on the code without the repair (709 became 484) and passed with it. It is in the list of required tests, so it runs in the LDQP gate on GitHub for each pull request that changes Android.

The test uses one 注音 layout in one size. The other sizes, landscape and the closing field were tested by hand-started tests on an emulator and do not run on GitHub.

### Verification done and still open

Confirmed on an Android 15 emulator, together with other repairs that are not part of this change: the tables above, with pictures before and after, and all tests of `LIMEServiceTest`.

Still open:

- The search field of Pikmin, before and after the repair.
- A real phone and a tablet, and the one-handed keyboard on the right.

### Known limits

- Between EN and 中 the height still changes if only one of the two keyboards has a number row (715 and 835 pixels). An app that closes a lower keyboard can still do so there.

## Classification

Reporter-visible Android defect. It is not reproduced in Pikmin by the maintainers.

The report was received privately and was reproduced on two Android devices in Pikmin 152.0's search field: Pixel 10 with Android 17 and LIME 6.1.38, and Pixel 5 with Android 14 and LIME 5.2.4. Both LIME installations came from Google Play. A maintainer-reviewed private recording shows the first symbol page appearing briefly before the entire IME closes and the host content expands. The reporter later confirmed that tapping the input field again immediately restores LIME, but another attempt to enter symbol/number mode still fails. Every `123` attempt reproduces on both devices, and the same failure occurs with both Daxin Cangjie and Zhuyin. Pikmin's name-entry field does not reproduce it. The recording and reporter identity must remain private.

## Problem statement

In Pikmin 152.0's Android search field, LIME is visible and accepts input, but tapping the keyboard's `123` key only shows the first symbol page briefly before the entire input method closes and the host content expands. Tapping the field again restores LIME immediately, but does not make symbol/number switching succeed. The failure occurs on every attempt with both Daxin Cangjie and Zhuyin. The issue is app/field-specific so far: both reported devices exhibit it in Pikmin's search field, while Pikmin's name-entry field is unaffected and no equivalent behavior has been reported in another Android editor. Reproduction across two input methods and LIME 5.2.4 and 6.1.38 makes a single layout or recent single-version regression less likely, but does not establish a common root cause.

The visible result conflicts with LIME's accepted mode-key contract: key code `-2` changes between the current alphabet/IM layout and symbol mode. Keyboard dismissal belongs to the separate done/dismiss key and global swipe-down path.

## Architecture preflight

Authoritative current references reviewed in full:

- `docs/ANDROID_IPHONE_KEYBOARD.md`
  - **Source Map** identifies `LIMEService` as Android's final action dispatcher and `LIMEKeyboardSwitcher` as the keyboard-type switcher.
  - **Special Key Codes** defines `-2` as symbol-mode switching and `-3` as keyboard dismissal.
  - **General Swipe Gestures** separately defines Android swipe-down as keyboard dismissal.
- `docs/KEYBOARD_TYPE.md`
  - **Field-by-field status**, URL/search row, defines Android search fields as normal text and expects ordinary IM/English layout behavior rather than a restricted field layout.
  - **Return-key adaptation** limits search-specific behavior to the host-provided action key and does not redefine `123`.
- `docs/LIMEIME_ARCHITECTURE.md`
  - **Core Components / LIMEService** assigns input-method lifecycle and keyboard switching to `LIMEService`, with `LIMEKeyboardSwitcher` managing keyboard type.
  - **IME Logic Flow / Soft Keyboard Input Flow** routes soft-key actions through `LIMEService.onKey()`.
  - **Lifecycle and Initialization / LIMEService Lifecycle** leaves IME presentation lifecycle under Android's `InputMethodService` contract.

No accepted amendment, successor, or supersession note was found that changes the `-2` contract for Android search fields.

### Constraint ledger

| Item | Constraint |
| --- | --- |
| Required behavior | A tap on `123` (`KEYCODE_MODE_CHANGE`, `-2`) must switch the visible LIME layout in place to symbol mode while the editor remains focused. |
| Governing invariant | Symbol switching and IME dismissal are separate actions. `-2` must not intentionally call the keyboard-close path used by `-3` or swipe-down. |
| Platform limitation | Android or the host app can revoke editor focus or request that the IME be hidden. LIME cannot keep its window visible after a legitimate host/framework teardown, so logs must distinguish LIME-initiated hiding from host focus/input-connection loss. |
| Removable behavior | Any LIME-side mode-switch side effect that unnecessarily tears down the input view, changes focus, or sends an editor-visible action may be removed or isolated. Legitimate host-driven hide/focus lifecycle handling must remain. |
| Consequence of change | A broad workaround that suppresses normal `onFinishInput*`, focus loss, or host hide requests could leave a stale IME attached to the wrong editor. The correction must be limited to the mode-switch transaction proven by reproduction/logs. |

## Current production flow

The current Android source does not intentionally close LIME for `123`:

1. Keyboard XML assigns `codes="-2"` to the visible `123`/symbol key.
2. `LIMEService.onKey()` routes `KEYCODE_SWITCH_TO_SYMBOL_MODE` to `switchKeyboard(-2)`.
3. `switchKeyboard(-2)` clears/commits composition as applicable, hides candidate content, sets `mEnglishOnly`, and calls `mKeyboardSwitcher.toggleSymbols()`.
4. `LIMEKeyboardSwitcher.toggleSymbols()` calls `setKeyboardMode(...)` with the symbol flag inverted.
5. `setKeyboardMode(...)` resolves `symbols1`, obtains the keyboard object, and calls `mInputView.setKeyboard(...)` in place.
6. The explicit close path is `KEYCODE_DONE -> handleClose() -> requestHideSelf(0)`, not the `-2` path.

The recording confirms that the normal mode-switch path reaches a visibly attached symbol keyboard before dismissal. This makes failure to resolve or attach `symbols1`, and a direct `requestHideSelf()` call from the normal `-2` branch, less likely. The remaining fault boundary is after attachment: a host-triggered focus/input-connection transition, an exception or state inconsistency immediately after the switch, or another app-specific lifecycle interaction that static source inspection cannot identify.

## Likely root cause

Root cause is not yet established.

The leading investigation hypothesis is a post-switch interaction at the Android editor/IME lifecycle boundary that Pikmin's search field exposes after LIME replaces its keyboard layout. The observed symbol-page frame proves the replacement starts successfully, while static inspection shows no intentional hide request in the `-2` path. A code-only claim that `toggleSymbols()` directly closes LIME would still be an overstatement. A logcat reproduction must establish which component initiates dismissal and whether the LIME process logs an exception after the symbol layout is attached.

## Proposed solution direction

1. Reproduce on a current Android build with the same Pikmin search path and record the exact `EditorInfo.inputType`, variation/flags, and `imeOptions`.
2. Instrument or capture `onKey(-2)`, `switchKeyboard(-2)`, `toggleSymbols()`, `setKeyboardMode()`, `onStartInput*`, `onFinishInput*`, `onWindowHidden`, current input-connection identity, and uncaught exceptions.
3. Compare the same LIME build and active IM in:
   - Pikmin search
   - a normal Android text field
   - another app's search field
4. Add a focused RED regression at the lowest production seam that reproduces the proven trigger. The test must assert that mode change attaches `symbols1` without invoking LIME's close path or corrupting the active editor transaction.
5. Correct only the proven LIME-side trigger. If logs instead prove Pikmin or Android explicitly removes editor focus, document the upstream boundary and evaluate a safe compatibility path without suppressing legitimate lifecycle events.

Do not implement a speculative global lifecycle override from the current static evidence.

## Follow-up questions and evidence needed

- Exact keyboard-layout option used with Daxin Cangjie and Zhuyin.
- Whether `123` works in other apps' search fields and ordinary text fields. Pikmin's name-entry field is already confirmed unaffected.
- A filtered logcat covering the tap through dismissal, including LIME exceptions and input-method lifecycle callbacks.

## Verification plan

### Android

- Reproduce the original Pikmin search-field workflow on both reported device generations when available, using Daxin Cangjie and Zhuyin.
- Compare Pikmin's failing search field with its unaffected name-entry field and record both fields' `EditorInfo` values.
- Verify `123` changes to `symbols1` and LIME remains visible.
- Verify symbol-page cycling and return from symbols still work.
- Verify Chinese IM, English, Array10/phone-style, and number-row layouts that expose `-2`.
- Verify generic text, search, URL, email/password, and restricted number/phone fields preserve their accepted routing.
- Verify composition behavior during mode switch, including empty composition and active composition.
- Verify done-key and swipe-down dismissal still close LIME.
- Verify switching fields, app background/foreground, and host-driven focus loss still follow Android lifecycle events.
- Run focused unit/instrumentation tests plus a real-device Pikmin check on the exact fixing build.

### iOS

No iOS defect is established. Pikmin and both reported devices are Android-specific, and iOS uses a separate UIKit keyboard-extension implementation. Keep iOS source unchanged unless independent evidence reproduces the same visible contract failure. As parity coverage, verify in an iOS search field that code `-2` still switches layouts while the keyboard remains visible, but do not represent that check as reproduction of issue #250.

## Public/private handling

The public issue may state the app, generic Pixel models, maintainer-observed visible sequence, and requested version/reproduction details already present in the issue. Do not publish the private recording, attachment metadata, reporter identity, or any additional private context.
