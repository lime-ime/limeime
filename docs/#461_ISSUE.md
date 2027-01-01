# Issue #461: The rating card of the GitHub APK and the nightly opens a Google Play page that does not exist

Issue: https://github.com/lime-ime/limeime/issues/461

## Current status

The repair is on `lime7`. The same repair is tested for LIME 6 and waits for the merge into `master`. It is not in a release yet.

## Problem statement

The button of the rating card opens Google Play. In the APK from the GitHub releases and in the LIME 7 Android nightly it asks for the page of their own application ID.

Expected: the page of LIME (`org.limeime`) opens. Actual: Google Play is asked for a page that does not exist.

## Reproduction and evidence

1. Install a LIME package whose application ID is not `org.limeime`.
2. Open LIME and tap the button of the rating card.

Found by reading the code. There is no Google Play page for `net.toload.main.hd2026` or `org.limeime.nightly` (HTTP 404).

## Affected platforms

Android: the APK on the GitHub releases (`net.toload.main.hd2026`, for example 6.1.39) and the LIME 7 nightly (`org.limeime.nightly`). The Google Play version is not affected.

## Root cause

`openPlayStore()` in `SetupFragment` built the address from `activity.getPackageName()`.

## Fix

`openPlayStore()` always uses `org.limeime`, the ID LIME is published under, for the `market://` address and for the `https` fallback. `master` and `lime7` have the same change.

## What stays the same

- The rating card, its dialog and the snooze are unchanged.
- The Google Play version opens the same page as before.
- No feature is switched off, hidden or limited.

## Why no regression test found it

No test opened the page from the rating card. The tests and local builds use the ID `org.limeime`, where the old code is right.

## Regression tests now

`SetupFragmentPlayStoreTest/ratingCardOpensPublishedListingFromAnyApplicationId` (an instrumented test) calls `openPlayStore()` with another application ID and checks the address in the sent intent.

## Verification done and still open

Confirmed on an Android 15 emulator:

- The new test failed without the repair (it got `market://details?id=net.toload.main.hd2026`) and passed with it.
- A debug build with the ID `org.limeime`: the card loaded the page of `org.limeime` through the `https` fallback, as the image has no Play app.

Still open: an installed GitHub APK or nightly on a device with Google Play.

## Known limits

- The page itself is served by Google Play; a device without the Play app uses what handles the address there.
