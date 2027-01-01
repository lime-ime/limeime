# Issue #463: The LIME 7 Android release build crashes and loses emoji

Issue: https://github.com/lime-ime/limeime/issues/463

## Current status

Repaired on `lime7`. Checked with a local release build on an Android 15 emulator. It has not run in the nightly workflow yet.

## Problem statement

Expected: emoji stay available and the app stays open. Actual: some time after the start of the process, emoji suggestions and the emoji search stop working, or the app closes with `SIGSEGV` in `LimeEmoji_list` or `LimeEmoji_setUsed`.

## Affected platforms

LIME 7 Android release builds. Debug builds do not use R8. LIME 6 does not have this class. iOS is not affected.

## Root cause

`LimeEmoji.data` holds the mapped `assets/emoji.bin`. Java only writes this field, and lime-core keeps reading its memory. R8 removes a field that no Java code reads. When the buffer is collected, the mapping goes away and lime-core reads freed memory.

## Fix

`LimeStudio/app/proguard-rules.pro` keeps the field:

```
-keepclassmembers class org.limeime.core.LimeEmoji { private final java.nio.ByteBuffer data; }
```

The removed code of `org.limeime` and `org.sqlite` (`usage.txt`) and the names that the two JNI files look up were checked. No other fault of this kind was found.

## What stays unchanged

R8, resource shrinking, emoji, lime-core, the database and all Java code of this class.

## Why no test found it

All tests and all earlier nightlies used debug builds.

## Which check finds it now

A manual check of the release APK:

1. `dexdump` shows the field `data` of type `java.nio.ByteBuffer` in `org.limeime.core.LimeEmoji`.
2. Force garbage collection several times (`kill -10 <pid>`). The part of `base.apk` that holds `assets/emoji.bin` is still listed in `/proc/<pid>/maps`.

The mapping is listed under `base.apk` and its file offset, not under the name `emoji.bin`.

No automated check was added.

## Results

| Check | Without the rule | With the rule |
|---|---|---|
| Field `data` in the class | removed | present |
| `emoji.bin` mapped at start | yes | yes |
| Mapped after forced garbage collection | no | yes |
| Emoji suggestions in 注音 | not tried | work |
| Emoji search | not tried | works, no crash |

Not tested: a real device, an x86 or 32-bit device, and the signed nightly of the workflow.
