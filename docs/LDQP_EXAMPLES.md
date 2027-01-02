# Format of the LD and QP examples

`scripts/ldqp_examples.json` contains the examples of pull request 276 for Android, iOS and lime-core: 76 cases with 920 inputs.
`python3 scripts/test_ldqp_examples.py` checks its form and the SHA-256 values. It does not run LIME.

The expected values come from the tests of LIME at `commit`. They are the rules, not a recording of LIME.

**Not run yet:** since the move into this file, neither the Android nor the iOS tests have run. See "Who reads the file".

## File

| Field | Meaning |
|---|---|
| `commit` | The commit of LIME that has these rules and tests |
| `sha256` | The SHA-256 of each file that `data` names. If a file changes, `test_ldqp_examples.py` fails. Then run the examples again |
| `data` | The start states |
| `cases` | The examples |

**Data.** A start state is one of these:

- `file`: a table from the folder `Database` of LIME, which is public. `related` is the database with the table `related`. Without `related`,
  this table is empty. A name with `-alone` is such a state.
- `rows`: a small table in this file. One row is `[code, word, score, basescore]`. `score` counts the uses. `basescore` is the supplied
  frequency. **These 23 cases need no other file.** The names are `small`, `three` and `ez`.

## Case

| Field | Meaning |
|---|---|
| `id`, `rule` | A name that never changes, and the rule in one sentence |
| `data` | The start state |
| `rows`, `related` | Optional. More rows, or new values for a row with the same code and word. A pair is `[first, second, score, basescore]` |
| `smart` | The setting 智慧組詞. With `true` LIME also builds phrases itself |
| `keyboard` | Optional: `eten`, `hsu` or `eten26`. Without it: the standard layout. `keys` are then the keys of this layout |
| `steps` | What the user does, in this order |
| `learned` | Optional. All phrases with a score above 0 after the last step: `[code, word, score]`, in the order of code and word. `[]` means none. Single characters are not in this list |
| `platforms` | Optional: `["android"]` or `["ios"]`, if only this platform has the rule |
| `core` | Optional: `{"steps": [...], "reason": "..."}`. A difference of lime-core that is **intended**. lime-core then uses these steps in place of `steps`. LIME ignores the field. Eight cases have it |
| `tests` | The tests of LIME with this example |

**`learned` in lime-core.** LIME can save one phrase under two codes, lime-core stores the word once. So lime-core compares each word
**one time, with its largest score**, and ignores the codes. The codes are not lost: if a rule is about the code or the reading, the last
step types the keys and checks the list.

## Step

Each step has exactly one action:

| Action | Meaning |
|---|---|
| `keys` | Types these keys, with one search after each key. If keys are left from the step before, the new ones follow them. A space is a key |
| `each` | A list of inputs. Each one starts without keys and with an empty memory of the last searches. The results of the step are for each of them. After the step no keys are left |
| `pick` | Picks this word from the list |
| `erase` | Backspace, this number of times |
| `end` | The input ends. LIME saves an open phrase if it is complete, and drops keys that are left. The next step starts with an empty field. Then wait until everything is saved |

Then the result after the action. Each field is optional:

| Result | Meaning |
|---|---|
| `first` | The list starts with exactly these words. The typed keys themselves are not in the list |
| `contains` | These words are somewhere in the full list |
| `absent` | These words are not in the list |
| `within` | Word and last permitted place. 1 is the first place |
| `character` | The last permitted place of the first single character |
| `after` | `{"拓": ["諸", "豬"]}`: 拓 is in the list. The other words are not, or they come after it |
| `same`, `differs` | The list is equal, or not equal, to the list for these keys in a new input |
| `top` | With `same`: only this number of first places must be equal |
| `taken` | Word and number of keys that its pick takes |
| `text` | The text in the field, together with the keys that are left |

After a pick without a rest, the list has the related words. LIME has a short list, and the full list of the scrolled strip. `within` and
`character` are for the short list, `contains` and `taken` for the full one, the others for both. With `smart` LIME checks only the short one.

`first` is strict. If lime-core puts one more good phrase between them, the case fails. That is intended: Each
difference is then checked, and an accepted one goes into `core`. For example 拓務 for `56j4`.

## Which cases run where

- lime-core takes its phrases from the model. The cases with `complete`, `complete-alone`, `standard` and `standard-alone` therefore need
  the real model, and `first` can differ. They do not run on GitHub.
- On GitHub, lime-core runs the 23 cases with a small table.

## Who reads the file

| Reader | Cases | State |
|---|---|---|
| `LdModelTest` on both platforms | All cases that name it in `tests`, with `core` instead of `steps` where a case has it | Needs a build with the language model |
| `LDQPHostTest`, `LDQPHostUITest` | They still have the keys and words in their code. The cases say the same | To change when we may build, because these tests press real keys |

## Examples that are not in the file

They are about the app and not about the search, so they stay in the code of each platform:

- Threads, and fast typing that skips a search.
- The highlighted candidate, two spaces, Enter, and the strip after it was scrolled.
- Closing the list, Back, the change to English (`cancelledInputClosesPhrase`), and a key that is no root of the table (`otherKeyClosesPhrase`).
- The line with the reading, such as ㄋㄧˇㄏㄠˇ.

`ld_qp_cases.json` of lime-core stays as it is. It records what LIME did before pull request 276.

## Examples with another result in lime-core

- **`56j` and `56j4`: decided.** Since v0.3.1, lime-core keeps the first character of the table first. Eight cases have the field `core`:

  | Case | Expected value in `core` | Explained by |
  |---|---|---|
  | `tones-decide-the-order`, `space-between-tones-order` (first step), `space-after-tones` | 植物 職務 直 植 職 | Rule A |
  | `tones-first-only` | 植物 職務 職位 直 植 職 | Rule A |
  | `tones-longer-phrase-first` | 植物園 植物 職務 直 植 職 | Rule A |
  | `used-phrase-comes-first` | 職務 植物 直 職 植 | Rule A |
  | `tones-next-syllable-starts` | 植物 職務 植物體 直 植 職 | Rules A and B |
  | `space-after-the-input` | One more input: `2u7` and a Space gives the list of `2u7` | The Space after a typed tone |

  The two rules are in LIME7.md. `tones-decide-the-order` (豬) and `space-between-tones-order` (擬好) still differ in other values, which stay as they are.
  LIME 6 does not change: `steps` is the same as before.
- **`2u7` and a Space in `steps`.** First run it with the present search.
- **`su3c`.** With `phoneticcomplete`, v0.3.1 gives 你會 你好 妳會 你 妳 擬. It is no case yet, because the present search has not run it. `LdSearchTest` has the rule with a small table.

## Decided: `cl6` and then `3`

The user types `cl6` (ㄏㄠˊ) and then `3` (ˇ). **The last tone counts**, so `cl63` gives the list of `cl3` with 好 first. `master` (LIME 6) does it since pull request 320, and lime-core does it too. LIME 6 gave 蒿 before, by accident.
The test is `theLastToneCounts` in `LdModelTest`. It is no case of this file yet.
