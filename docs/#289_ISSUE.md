# Issue #289: The code length of 倉頡 stays active after a change of the input method

Issue: https://github.com/lime-ime/limeime/issues/289

## Current status

The repair was merged with pull request #276. It is not in a release yet. The effect is small: nothing is lost.

## Problem statement

After 倉頡 was used once, every other input method works with its limit of five keys until the keyboard restarts. LIME then builds phrases that it would not build otherwise, and it suggests English one key later.

## Reproduction and evidence

- The test searches in 倉頡 and then in 注音 for an input whose second part has five keys.
- Released code: 甲乙 (made-up words of the test) is offered in 注音 too. The test failed on `1ec43469` on both platforms.
- With real tables only some inputs are different. We have no report of it from a user.

## Affected platforms

Android and iOS, LIME 6.1.38, with 智慧組詞 on.

## Root cause

`setTableName` in `SearchServer` sets `maxCodeLength` to 5 for a table that begins with "cj" and never sets it back to 4. Android has this since June 2015 (5bf9c336). The iOS code took it over with its first version in April 2026 (c0300da2).

## Fix

The limit is set for each change of the table: 5 for 倉頡, 4 for all others (321c56b2 on Android, 9f73b5d8 on iOS).

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **It was tested only in part.** Tests of `setTableName` checked the name and the cache. No test of either platform read `maxCodeLength`, and none changed from 倉頡 to another table and then built a phrase.
- The limit is a value that stays for the life of the process. A test that starts with a new object cannot see it on iOS. On Android the value is static, so one test can change it for the next one.

## Regression tests now

Android `LDQPRegressionTest/bug16_maxCodeLengthFollowsTable`, iOS `SearchServerTest/testLDMaxCodeLengthFollowsTable`. Both failed on the released code and pass now. The iOS test needed a small addition to the old code to read the value.

They run in the LDQP gate on GitHub for pull requests. The Android half passed on GitHub, the iOS half has not finished there yet.

## Verification done and still open

Confirmed:

- The fault: the tests fail on the released code on both platforms.
- The repair: they pass on an Android 15 emulator, on GitHub (Android) and on iOS 27.2 and iOS 18.1 simulators.

Still needs a test:

- A case that a user can see with a real table. The test uses made-up rows.
- The iOS half of the gate on GitHub.
- A real phone.

## Known limits

Tables with codes longer than four keys that are not 倉頡 keep the limit of four, as before.
