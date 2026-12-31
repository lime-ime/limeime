# Candidate long press: remove any phrase, and 編輯字碼

## Status

- Classification: feature request from the owner, after a test of LIME 7 on a phone
- State: implemented in patches against `7d07b2008edbeb84e38b1319ae551a0753c90c74` (lime-core `0b8545ac2330ba5168642e57c17b2ea9a17bab61`). Not built and not tested yet.
- Scope: iPhone, iPad and Android. No change of lime-core.

## Request

The user typed `5j/` in 倉頡. `植物鞥` was first, and `中華` was about ninth. The long press showed only ＋ 記住新詞 and 完成.

The owner asked:

- "We should have remove and edit."
- "Remove can show a cross label on the phrase and wobble animation let use click the cross label to remove."
- Add, edit and remove word-to-code mappings through 編輯字碼 on a long press. Keep this separate from phrase learning. Ask before a mapping is removed.

The wrong order of `植物鞥` and `中華` is repaired in lime-core. It is not a part of this feature.

## Behavior before

The editing mode showed ` ⓧ` only on a phrase that the user taught: a learned phrase that is not supplied, or a related word of the user. A supplied phrase and a phrase that LIME only joins, such as `植物鞥`, had no cross. There was no way to change the codes of a word from the keyboard.

## Chosen behavior

### Remove

- Each candidate that lime-core can remove has the cross ` ⓧ` and wobbles: a phrase of 2 to 8 characters with at least one Chinese character, from any source, and a related word.
- A tap on the candidate with the cross removes it, as before. The mode stays. 完成 ends it.
- iPhone and iPad: in a bar narrower than 600 points, 記住新詞, 編輯字碼 and 完成 have a row of their own directly below the bar, over the top row of the keys, so the candidates have the whole bar. A wider bar keeps them at its end.
- If the system asks for reduced motion (iOS: 減少動態效果, Android: animator duration scale 0), nothing wobbles. The cross stays.
- Removal is only the choice of the user. No rule or filter removes anything by itself.

The calls are the ones that LIME used before:

| Candidate | Call | Way back |
| --- | --- | --- |
| Phrase of a typed code | `lime_phrase_block` | 記住新詞 (`lime_phrase_add`) |
| Related word | `lime_pair_remove` | Add the pair again in the 相關字 editor of the app (`lime_pair_allow`) |

`lime_pair_restore` is not in the pinned lime-core, and this feature does not use it.

#### Proof for supplied phrases and pairs (lime-core source)

- `lime_phrase_block` writes a row with the mark -2 for the text (`src/learn.rs` `set_mark`). It does not require an earlier learned row.
- `phrases::blocked` (`src/phrases.rs`) matches the mark by the text only, so it is valid for all keys and all tables.
- The search reads the mark for every source of a phrase: the rows of the input table for the typed keys (`src/continuous.rs`, `out.more.rows.retain`), the longer phrases of the model (`open_heads`), the joined phrases (`Listed.blocked`), the longer and shorter codes of a table without tones (`src/ld.rs`, `near`), the learned phrases and the phrases of 快拼 (`src/ld.rs`, `learned` and `with_quick`), and the next words (`src/next.rs` and `src/next/weighed.rs`).
- `lime_pair_remove` writes a decision in `pair_decision`. The next words filter every source of a word with it: the model, the uses, and the added pairs (`src/next.rs`, `deleted`; `src/next/weighed.rs`, `one.model.retain`). `lime_pairs.h` says: "Delete a pair from the next words, also a pair of the model."

### Which candidates cannot get a cross

The present calls cannot remove these, so they have no cross:

- a typed result of one character, because `lime_phrase_block` needs 2 to 8 characters
- a typed result of more than 8 characters
- a text without a Chinese character: emoji, punctuation, English words, digits
- an English suggestion and an added emoji, also in the list of related words, because they are not pairs
- the typed keys and the mark `…`

A related word of one character has a cross, because it is a pair.

To remove the others, lime-core would need a new call. Proposal:

```c
/* Hide a text of 1 to 64 characters from the candidates. An empty `key` means all keys; a code means only the rows of that
 * code, so that a single character stays typable with its other codes. */
LimeResult lime_text_block(LimeUtf8 database, LimeUtf8 table, LimeUtf8 key, LimeUtf8 text,
                           int32_t options, int32_t generation, int32_t *before);
LimeResult lime_text_allow(LimeUtf8 database, LimeUtf8 table, LimeUtf8 key, LimeUtf8 text,
                           int32_t options, int32_t generation);
```

This covers the results of lime-core. Emoji and English suggestions come from other sources, so LIME would also need a call that lists or checks the hidden texts.

### 編輯字碼

- The editing mode has 編輯字碼 for the held candidate. The typed keys and the mark `…` have none. A hold on the empty part of the bar has no held candidate and no 編輯字碼.
- A panel over the keys shows the codes of the word in the present table, with ＋ 新增字碼, 修改 and 移除.
- The user types a new code with keys in the panel. 儲存 writes it. The table keeps its own code, as before.
- The keys show the name and the key of the user's keyboard. For 注音 they follow the layout that the user has set:
  - standard and 倚天 (41 keys): the symbol with its key of that layout. A code shows as, for example, ㄋㄧˇ（ne3） for 倚天.
  - 許氏 and 倚天 26: **the user chooses by the 注音 symbols, not by the keys.** A key there has two or three meanings, and the meaning depends on the place in the syllable, so the keys cannot give one clear code. A code shows with its symbols only.
- 移除 asks first: 移除字碼「…」？
- It changes only rows of the input table. It does not change the learned phrases, except that a new code takes back a removal.
- A new or changed code takes back a removal of the word, because it is a clear wish to have it. LIME does this before the change, with the call of 記住新詞 (`lime_phrase_add`), which is the only call that takes back a removal. If it fails, the code is not changed either, and LIME says so. Removing a code takes back nothing.
- **Place of a supplied phrase after this:** it does not return exactly to its old place. It is now an added phrase of the user, as after 記住新詞: lime-core gives it at least the score of an added phrase (`src/rank.rs`, `ADDED_SCORE`) and counts one use. So it is usually higher in the list than before the removal.
- The keys of that added phrase are the most used code of each character in the present table. A Chinese character without a code there gets the new code of the word, because lime-core needs a key.
- The picks of a changed row move with it (`lime_learning_move`, through the present editor calls).
- Android uses the calls of the table editor of the app: add, `updateRecord` with `movePicks`, and `deleteRecord`.
- iPhone and iPad: the keyboard has its own file. A change goes to the file of the app with the present `performEditorMutation`, which records it for the next publication, and to the file of the keyboard, so it works at once. As for the table editor of the app, this needs Full Access. Without it, the panel says 開啟完整取用以編輯字碼.

## What stays unchanged

- The order of the candidates.
- Automatic learning.
- 記住新詞 is not there while 自動學習新詞 is off.
- No editing mode in a password field, in English mode, or in the emoji search.
- One `lime.db` and lime-core. No new list, file or table.

## Limits

- While 自動學習新詞 is off, 記住新詞 is not there, so a removed phrase can come back only after the user switches it on.
- There is no list of the removed phrases.
- iPhone and iPad: the app shows a change of 編輯字碼 in its file at once, and publishes it when it runs the next time.

## Why no test found the gap

The tests of the editing mode asserted the narrow rule as correct: "LIME only joins it now" and "a phrase of the table" had to be without a cross (`LdSearchTest`, `NextWordTest`, `CandidateViewTest`). The rule was a design decision, not a defect of the code. No test started from the view of a user who sees a wrong phrase at the first place. There was no test for 編輯字碼, because it did not exist.

## Planned tests

On both platforms:

1. A supplied phrase has a cross, is gone after the tap, stays gone after a new search and after a new session, and comes back with 記住新詞.
2. A joined phrase has a cross and stays gone.
3. A supplied related word has a cross, stays gone, and comes back when the pair is added again.
4. A single character and the typed keys have no cross.
5. 編輯字碼: add a code, change it (the picks move), and remove it.
6. The keys of the panel follow the 注音 layout.
7. A new code takes back a removal.
8. Android: a changed 注音 code is found by its keys without a tone, and the old keys no longer find it.
9. The changed rules of the present tests.

Not automatic: the wobble, the reduced motion setting, and the layout of the panel on a device. iPhone and iPad with Full Access: the change in both files and the next publication of the app.
