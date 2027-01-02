# Issue 450: 智慧組詞 off still joins phrases

- LIME report: https://github.com/lime-ime/limeime/issues/450
- lime-core: https://github.com/jrywu/lime-core/issues/14
- Related: https://github.com/lime-ime/limeime/issues/452

## Request

With 智慧組詞 off, LIME 7 joins no characters to a phrase. In 倉頡, `amyoo` and Space write 是, and `o` stays typed, as in LIME 6.

## Behaviour

Android and iOS, with 智慧組詞 off:

- The session calls `lime_ld_rows_only`. The list has only rows of the table.
- 選字排序 is its own setting, as in LIME 6.1.39. On, what the user picks often comes first. Off, the order is that of the table.
- A row that is not of the typed code counts for the setting of similar codes: at N there are at most N.
  At 0 there is none, except if the typed code has no row: then the rows of the longest start that has rows stay,
  as in LIME 6.1.39. So `amyoo` still gives 是.
  In 注音, the characters of the first syllable do not count.
- A 行列 row whose word is the name of its key is not listed. A word of white space is not listed.
- A removed phrase stays removed.

macOS compiles the same wrapper. Its typing does not use this search.

With 智慧組詞 on, nothing changes.

## Why no test found it

The tests of the default choice ran with 智慧組詞 off, but their expected texts were changed to allow known phrases.
The row `amyoo` expects `是|o`. It failed, and it was reported as issue 450.

## Tests

`DefaultChoiceTest` (Android) and `KeyboardViewControllerTest` (iOS):

- The expected texts with 智慧組詞 off are those of LIME 6.1.39 again.
- A new test checks the setting of similar codes at 0 and 2.

`amyoo` with 智慧組詞 on writes 是人 (issue 452) from lime-core 14c1f26d, which this branch pins.

lime-core 753d6a51 (its issue 38) orders the shorter codes as LIME 6 does, so `array10` `12345` and `2026` are right.
