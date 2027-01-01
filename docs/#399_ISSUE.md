# Issue 399 · Android composing hint drops a key label

## Reproduce

Save the following as a UTF-8 file with a `.lime` extension.

```text
@format@|lime-text-v2
@cname@|Unicode QA
@version@|Unicode QA
@selkey@|123456789
@imkeys@|abé𠀀z
@imkeynames@|A\|B\|É\|X\|Z
a|甲|0|0
ab|乙|0|0
aé|丙|0|0
𠀀|丁|0|0
a𠀀|戊|0|0
z|己|0|0
```

1. Open **管理輸入法** → **＋** → **自建** → **匯入 .cin / .lime** and import the file.
2. In an editable text field, long-press Space and select **Unicode QA** in **LIME 輸入法切換**.
3. Tap `a`, `z`, then `a`. The editor receives `az` and then `aza`. The composing hint should show `AZ` and then `AZA`. On the affected LIME 7 build it shows `A` and then `AA`.

## Cause and coverage

The display map consumed one label per UTF-16 unit. The supplementary root `𠀀` occupies two units, leaving the next root, `z`, without its label. Tests using only BMP roots had identical unit and code-point indexes. Import and export checks can verify both fields without exercising the display map, and candidate insertion and deletion exercise a different path.

The Android display map now consumes one label per Unicode code point. The composing hint also preserves explicit case-different labels for a table with supplementary roots. This allows the corrected `AZ` to appear when the typed text is `az`.

The mapping regression checks `AZ`, `AZA`, a lookup containing `𠀀`, ordinary BMP roots, and the fallback for an unmapped key. The hint regression checks explicit labels and the existing suppression of case-only differences for BMP-only roots. Android 15 testing reproduced the issue on clean LIME 7 and verified the fix with keyboard taps. The candidate strip matched in five paired captures, and the supplementary candidate and Backspace controls passed. The affected range of released versions is unverified.

[GitHub issue #399](https://github.com/lime-ime/limeime/issues/399) · [Related issue #52](https://github.com/lime-ime/limeime/issues/52) · [Related issue #186](https://github.com/lime-ime/limeime/issues/186)
