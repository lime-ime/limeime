# Issue #266: Update the 三碼 table

Issue: https://github.com/lime-ime/limeime/issues/266. It replaces #249.

## Current status

`Database/tricode.limedb` has the new table. The Python tests pass. The test on an Android phone and an iPhone is still open.

## Source

The issue asks for v.20261031.1 and names https://3code-type.github.io/3code.cin as the source. That page had a newer version, so LIME takes the newer one.

| | |
|---|---|
| Version | v.20261222.1 |
| Last change of the page | 2026-12-21 21:57:59 UTC |
| Downloaded | 2026-12-25 |
| SHA-256 | `ffc9fca855ceceba7d5109c4e9c6d5b77e1b193ce52c7331c16753b3c300257d` |
| Copy in the repository | `Database/tricode-20261222.1.cin` |
| License | CC BY-NC-SA 4.0, and the permission of the author in #159 |

The attachment of the issue is v.20261031.1, SHA-256 `fdb498dfde2b0701695fc3cf1b78e3aaf5bf5cf2aaf2d80c4c123c0cd1b131fc`.

## Current update: v.20261226.1

The [author’s update](https://github.com/lime-ime/limeime/issues/266#issuecomment-8089510561) supersedes the versions described below. The downloadable archive is rebuilt directly from the official CIN (`Database/tricode-20261226.1.cin`). It contains 23,625 mappings and adds 11 relative to v.20261222.1 without removing any. Both catalogs show 23,625 entries and approximately 371 KB. The all-table order gate and deterministic 三碼 checks pass locally. After publication, existing installations need to remove and download the table again to use this version.

## What changed in the earlier table

| | v.20260816.2 | v.20261031.1 | v.20261222.1 |
|---|---:|---:|---:|
| Rows | 23,359 | 23,486 | 23,614 |
| Codes | 11,097 | 11,127 | 11,205 |
| Words | 21,716 | 21,780 | 21,783 |

The 31 keys stay. The new words are full-width letters and digits, some emoji, strokes and three rare characters. No word is gone, but 11 rows are:

| Word | Old code | Codes now |
|---|---|---|
| 聯 | bva | bsh, as before |
| 卻 | nsp | 'op, as before |
| 絕 | snl | sdl, as before |
| 艭 | /ix | /.x as before, and /'x |
| 勻 | dee | d; |
| 膩 | mlr | rlr |
| 壺 | ngi | nge |
| 会 | 'es | aes |
| 酜 | ca | cea |
| 霻 | eqv | egv |
| 饵 | nb | nlb |

If a user learned such a word under its old code, 還原已學習記錄 puts the row back with its score. Both codes work then. The user's row for the old code is an additional row, so the number of rows is a little higher than in the list of the store.

## The order of the words

The scores of the file from August contradicted the order of the author: 949 of the 5,514 codes with two or more words showed another order. Now every code shows the order of the author, until the user learns a word.

A user of the August table sees another first word for 665 of 11,097 codes. For 54 of them, the author changed the first row. Ten examples:

| Code | Before | Now |
|---|---|---|
| a | 大人入金 | 人入大夫 |
| ld | 也成切边 | 成也切边 |
| gz | 家字冢 | 字家冢 |
| /q | 自白 | 白自 |
| h' | 其共艽芁 | 共其艽芁 |
| ile | 些此诞珬 | 此些诞珬 |
| /gx | 愛受爱 | 受愛爱 |
| ooo | 器品圖囂 | 品器圖囂 |
| /nj | 特待街衡 | 待特衡街 |
| fx | 友反皮叐 | 反友皮叐 |

## The scores

They come from the 繁簡 table of the app, as before (`TCSC` in `hanconvertv2.db`). This table now has the scores of the DIME language model, CC BY 4.0. `ordered_basescores` in `scripts/build_tricode_db.py` limits them for each code. It is the same rule as for a text import (#336).

## Released apps

LIME 6.1.38 downloads the same file name. The file has the same layout as before, and 6.1.38 sorts in the same way, so the name stays. The store of 6.1.38 still shows its old number of rows.
