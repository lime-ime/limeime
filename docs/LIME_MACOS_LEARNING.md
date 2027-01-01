# macOS: learning, 聯想預選 and 聯想字詞 in every application

## Problem

LIME 7 for macOS learned and suggested next words only when the application was TextEdit. Every other application used a read-only model without context. Learning also depended on reading the inserted text back from the application.

## Rules

One lime-core, one database format and one `lime.db` with the input tables, the `ngram` model and the `userscore` learning. There is no second model, learning file or platform schema.

Only password fields and macOS Secure Event Input are excluded. LIME then takes no key, writes no learning, keeps no context and shows no suggestion.

## Behavior

**Database.** The user database is writable. LIME creates it from the bundled seed if it is missing. An existing database keeps its learning. LIME first repairs the file mode of its own file. If the file is damaged or cannot be opened, LIME renames it to `lime.db.damaged-<time>-<id>`, together with its journal files, and creates a new one from the seed. A busy database or a full disk does not cause this.

**大易 in an existing database.** If `lime.db` has no 大易 table and the seed has one, LIME copies the table and its `im` rows from the seed into the same file in one transaction, on a worker. Learning and the other tables stay, and the other input methods type and learn meanwhile. Keys typed in 大易 before the table is ready are held and then composed. If a step fails, the file stays as it was and held keys go to the application as typed.

**Newer model.** When the model of the bundled database is newer, LIME brings the existing `lime.db` to it with `lime_model_upgrade` of lime-core, on a worker at startup. Learning stays.

**Next-word list.** Keys follow DIME 2. A closed list takes Shift with a digit and Escape; a cursor key closes it and goes to the application. After the disclosure button expands the list, the arrows, Page Up and Down, Home and End move in it, Return or Space picks after a move, and Escape collapses it. The buttons, the wheel and the scroll bar reach every entry. As DIME 2, 智慧選字 shows no next words.

**Commit.** A text counts as committed when LIME sends it to the application, as in DIME 2 on Windows. LIME does not read it back before it learns. Each text is sent once.

**Context.** Before a new composition, LIME reads up to 64 characters before the caret, the length of its own context. lime-core searches the last 8 and DIME 2 reads 16. If the application cannot report them, or did not move its caret after the last insertion, LIME uses its own committed text. LIME forgets that text when the input session ends or moves to another document, on a mouse click, on a key that LIME passes to the application, and when a reported caret is not where LIME left it.

**Simplified output.** With 繁轉簡 the application has other characters than the model, so LIME prefers its own committed text while it has one.

**Modes.** 重碼選字方式 offers 手動選字 (default), 聯想預選 and 智慧選字. 聯想預選 only moves the highlight, as DIME 2: to the first of the next words after the preceding text that is on the first candidate page, else to the first candidate. Candidates never change places.

**Learning.**

| Action | Stored in `lime.db` |
| --- | --- |
| Commit in 手動選字 or 聯想預選 | Next-word pair of the preceding text and the word |
| Pick from the next-word list | The pick, as lime-core defines it. lime-core takes no pick of the first entry, so that one counts as a typed pair |
| Candidate pick in 聯想預選 | Also the selection record that 智慧選字 uses |
| Commit in 智慧選字 | The graph learning of lime-core |

## 大易 and the candidate window

The same change brings the standard 大易 address keys and their 地址鍵輸入符號 switch, paging and scrolling in the candidate window, the highlight of the character under correction, and the 版權說明 page.

## Acceptance

- Learning is still there after `lime.db` is opened again.
- A second application gets learning, 聯想預選 and next words.
- A client that cannot report its text gets all three.
- Secure input writes nothing.
- Context does not pass from one document to another.
- A missing or damaged database is recreated, and existing learning survives an update.
