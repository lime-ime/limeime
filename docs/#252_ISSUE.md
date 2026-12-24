# Issue #252: Only letters appear in a field of the LINE wallet, although a Chinese input method is on

Issue: https://github.com/lime-ime/limeime/issues/252

## Current status

- **The same symptom is reproduced in two test fields and repaired.** The repair is on the branch that also adds this report. It is not in a release yet.
- **LINE was not tested.** The field in the LINE wallet and the input method of the report, 無蝦米, were not used. That the LINE field behaves like the test fields is a guess. The issue stays open until the reporter has tried the next version in LINE.
- The repair is built on the one for the lost punctuation strip (`docs/#253_ISSUE.md`), because both change the same lines. Neither needs the other to work.

## Problem statement

The report is about the field 卡片暱稱 in the LINE wallet (LINE 26.14.0, a Poco F6 Pro, 無蝦米). Every key writes a letter, and no candidates appear. The screenshot shows the Chinese keyboard. Switching between EN and 中 changes nothing. All other fields work. The report does not name the version of LIME.

## Reproduction and evidence

LIME 6.1.38 and the repair, Android 15 emulator. Two test fields behave in a special way after each change of their text:

- "Restarting" starts the input again (`restartInput`).
- "Rewriting" sets its own text again (`setText`), as a field does that removes characters.

| Field | Keys | 6.1.38 | With the repair |
|---|---|---|---|
| Normal | 行列30 `aa`, Space | 二 | 二 |
| Restarting | 行列30 `aa`, Space | **the letters `aa`, no candidates** | 二 |
| Normal | 倉頡 `hqi`, Space | 我 | 我 |
| Restarting | 倉頡 `hqi`, Space | **the letters `hqi`, no candidates** | 我 |
| Restarting | the same after EN and 中 | **letters** | 我 |
| Rewriting | 倉頡 `hqi`, Space | **letters** | 我 |
| Rewriting | the same after EN and 中 | **letters** | 我 |

In the restarting and the rewriting field LIME shows the Chinese keyboard all the time, as in the screenshot of the report.

The kind of field alone is not the cause. Eleven kinds of text fields were tested on 6.1.38 with 行列30. The fields for e-mail, web addresses and passwords start in English on purpose, and there 中 works. All others give candidates.

## Affected platforms

Android, LIME 6.1.38. iOS was not tested for this.

## Root cause

`LIMEService.onStartInput` and `onStartInputView` call `initOnStartInput` for a new input and for a restart of the same field. That method clears the composing keys with `clearComposing(false)`.

In the restarting field each key was therefore the first key of a new input. The key before it stayed in the field as a normal letter, and the candidates of the old input were gone.

Whether the LINE field starts the input again is not proven.

## Fix

`LIMEService.keepsComposing` decides after each start of the input if the typed keys go on. All of this must be true:

- it is a restart, in the same app, the same field and the same kind of field,
- the field shows composing keys, so it is no field in which LIME keeps them out of the text,
- the cursor is directly behind the keys, and the text before it is exactly these keys.

LIME then marks the keys as composing again (`setComposingRegion`) and changes nothing else.

What stays as it was: a new input, another field, and a field that cleared or changed the text start from the beginning.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **There was no test for this.** No test starts the input again while keys are being composed.
- **The test that starts the input again checks nothing there.** `LIMEServiceTest/test_5_1_2_5_OnStartInputView` calls `onStartInputView(…, true)` without composing keys and ignores every exception.
- **It needs a special field.** A normal text field does not start the input again while the user types. The keyboard tests used only normal fields.

## Regression tests now

`LIMEServiceTest/restartKeepsTypedKeys` composes `hqi` and starts the input again. The keys must stay after a restart with the same text. They must be gone if the field was cleared, if its text changed, after a new input, and in another field. The test failed on the code without the repair and passed with it.

It is in the list of required tests, so it runs in the LDQP gate on GitHub for each pull request that changes Android. The test uses the service without an app. The two special fields were tested by hand-started tests on an emulator and do not run on GitHub.

## Verification done and still open

Confirmed on an Android 15 emulator, together with other repairs that are not part of this change: the table above, with pictures before and after, and all tests of `LIMEServiceTest`.

Still open:

- The field in the LINE wallet. Only the reporter can say if the next version works there.
- 無蝦米. The table is not part of the repository.
- A real phone.

## Known limits

- A visible password field that starts the input again goes back to English after each Chinese word, also with the repair. This does not fit the report, because its screenshot shows the Chinese keyboard.
- If a field changes the typed letters, for example to capitals, LIME starts from the beginning, because the text is no longer the typed keys.
