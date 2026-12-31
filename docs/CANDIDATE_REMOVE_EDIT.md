# Candidate long press: remove any phrase, and 編輯字碼

## Status

- Classification: feature request from the owner, after a test of LIME 7 on a phone
- State: built and unit tested for iPhone and iPad in the simulator. Android has the design with the badge and the held candidate too (see "Android rules"); its new tests are the only check of it so far.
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

The owner changed the first design on 1 January: a badge only on the held candidate, and removal only of what the user taught.

- Only the candidate that the user holds changes. All other candidates look and behave as usual.
- On iPhone and iPad it is a highlighted tile that wobbles. If the user can remove it, it also has a small × badge at its top right corner, like the delete badge of an iOS icon, and it is 6 points wider. On Android see "Android rules".
- **The user can remove only their own:** a phrase that they learned or added, or such a pair. A supplied phrase or pair cannot be removed, also a much used one.
- A tap anywhere on a tile with a badge removes the phrase. The mode stays, and no other candidate gets a badge. 完成 ends the mode. A tap on a held tile without a badge does nothing.
- A tap on another candidate picks it as usual and ends the mode.
- Removal is only the choice of the user. No rule or filter removes anything by itself.
- In a narrow bar (less than 600 points: iPhone, a floating iPad keyboard), 記住新詞, 編輯字碼 and 完成 have a row of their own directly below the candidate bar, over the top row of the keys, so the candidates have the whole bar. A wider bar keeps them at its end.
- If the system asks for reduced motion (iOS: 減少動態效果, Android: animator duration scale 0), nothing wobbles. The badge and the tile stay.

### 記住新詞 in this mode

| The user held | 記住新詞 | 編輯字碼 |
| --- | --- | --- |
| A phrase that the language model does not have | Yes. The panel has this phrase. | Yes |
| A phrase of the language model | No | Yes |
| One character, more than 8 characters, or a text without Chinese characters | Yes, as before: it is not a phrase to add | Yes |
| Nothing: an empty part of the bar, the typed keys or `…` | Yes, as before | No |

"The model has it" is a row of `ngram` with an empty context and a `basescore`, the same question as in lime-core. A removed phrase is not a candidate, so it cannot be held; after a removal, 記住新詞 is there again. A phrase that the user added is not in the model, so 記住新詞 is there for it. While 自動學習新詞 is off, 記住新詞 is never there.

The calls are the ones that LIME used before:

| Candidate | Call | Way back |
| --- | --- | --- |
| Phrase of a typed code | `lime_phrase_block` | 記住新詞 (`lime_phrase_add`) |
| Related word | `lime_pair_remove` | Add the pair again in the 相關字 editor of the app (`lime_pair_allow`) |

A removal that a user made with an earlier build stays, also of a supplied phrase, and 記住新詞 still ends it.

### Which candidates have a badge

| Held candidate | Badge |
| --- | --- |
| A phrase that the user learned or added, and that is not supplied | Yes |
| A related word that the user learned or added, and that the model does not have | Yes |
| A supplied phrase (table or model), also a used, added or picked one | No |
| A supplied related word, also a picked or added one | No |
| A phrase that LIME only joins now | No |
| One character or more than 8 as a typed result | No |
| A text without Chinese characters, an emoji, an English word | No (a related word of the user that is not in the model has one) |
| The typed keys, `…` | No, and they are not held |

For a typed phrase, the sources of the lime-core result tell learned from supplied. For a related word they do not, so LIME reads the model row of the pair in `lime.db` (`LimeDB.isModelPair`). A source bit of lime-core should replace this.

### 編輯字碼

- The editing mode has 編輯字碼 for the held candidate, also for one without a badge. The typed keys and the mark `…` have none. A hold on the empty part of the bar has no held candidate and no 編輯字碼.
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

## Android rules

The rules above hold on Android, with these differences.

- The held candidate is a highlighted tile. A removable one has a small × at its top right corner and is 6 dp wider. It wobbles, except when the animator duration scale is 0.
- **One press removes one candidate.** A tap on the badged tile removes it; the next removal needs a new long press. 完成 ends the mode. A tap on another candidate picks it and ends the mode.
- Removable: a phrase of 2 to 8 characters that lime-core reports as learned and that is neither in the input table nor in the model; a related word of the user that the model does not supply (`LimeDB.isSuppliedPair`, a read of `ngram`, until lime-core has a source bit).
- A screen under 600 dp has 記住新詞, 編輯字碼 and 完成 in a row below the bar (above it when the keys are hidden), and at the bottom of the expanded list.
- 記住新詞 for a held phrase is there only if the model does not have it, and the panel has the held text.

Limits on Android:

- A joined phrase that was never picked has no badge.
- A learned phrase has no badge if the input table or the model has it. A row that the user added to the input table counts as supplied for removal; 編輯字碼 removes it.
- While the editing mode is on, the typed keys are not shown in the bar.
- 許氏 and 倚天 26: codes are typed by 注音 symbols.
- If the database is busy at the long press, a related word gets no badge, and 記住新詞 can show for a model phrase.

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

1. A supplied phrase has no badge. A removal of an earlier build stays after a new session, and 記住新詞 ends it.
2. A joined phrase has no badge.
3. A supplied related word has no badge, also a used one. A pair of the user has one, stays gone after the removal, and comes back when it is added again.
4. A single character and the typed keys have no cross.
5. 編輯字碼: add a code, change it (the picks move), and remove it.
6. The keys of the panel follow the 注音 layout.
7. A new code takes back a removal.
8. Android: a changed 注音 code is found by its keys without a tone, and the old keys no longer find it.
9. The changed rules of the present tests.
10. iPhone and iPad: only the held candidate changes, only an own phrase or pair has the badge, a tap on another one picks it and ends the mode, and 記住新詞 is there for a held phrase only if the model does not have it.

Not automatic: the wobble, the reduced motion setting, and the layout of the panel on a device. iPhone and iPad with Full Access: the change in both files and the next publication of the app.
