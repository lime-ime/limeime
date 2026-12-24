# Issue #265: Update the 行列30 table

Issue: https://github.com/lime-ime/limeime/issues/265

## Current status

`Database/array.limedb` has the new table. The Python tests pass. The test on an Android phone and an iPhone is still open.

## Source

| | |
|---|---|
| Method | 廖明德 |
| File | gontera, https://github.com/gontera/array30, `LIME/LIME_array30-regular.lime` |
| Version | v2026-1.11 of 2026-10-14 |
| Commit | `5f95172862e23028081cd8432c0975316bcec2a2` |
| SHA-256 | `b3cd517b91a9dcecfb7d99f9379f8057be6f6f3e9ac131a17668f0b4f884f20c` |
| Copy in the repository | `Database/array30-regular-2026-1.11.lime` |
| License | Free use, by the statement of 廖明德 in the wiki of the repository. `Database/TABLES_NOTICE.txt` has the text. |

It is the regular table, as before. The author recommends it for phones.

## What changes in the table

The version before was v2026-1.0. One row is new: `hg8` gives ㇯. Nothing is gone, and the order of the rows is the same. The file now has 32,851 rows and 29,495 codes.

The store showed 32,386 rows, which was wrong already for v2026-1.0 with its 32,850 rows. It shows the right number now.

## The order of the words

The scores of the old file contradicted the order of the author: 215 of the 1,972 codes with two or more words showed another order. Now every code shows the order of the author, until the user learns a word.

A user of v2026-1.0 sees another first word for 182 of 29,495 codes. Ten examples:

| Code | Before | Now |
|---|---|---|
| oj | 看印卬捔 | 印卬捔看 |
| clb | 沒劣汲 | 劣沒汲 |
| gk | 及雇 | 雇及 |
| ky | 信位隹 | 位隹信 |
| nor | 性產 | 產性 |
| os | 先兒扎乞 | 兒扎先乞 |
| fjs | 直莧 | 莧直 |
| aean | 聽惡 | 惡聽 |
| krr | 佳僅 | 僅佳 |
| of | 牛午垂舁 | 午牛垂舁 |

## The scores

They come from the 繁簡 table of the app, as before (`TCSC` in `hanconvertv2.db`). This table now has the scores of the DIME language model, CC BY 4.0. `scripts/build_array_db.py` limits them for each code, with the same rule as for a text import (#336).

## Released apps

LIME 6.1.38 downloads the same file name. The columns and the settings of the file are the same as before, and 6.1.38 sorts in the same way, so the name stays. The store of 6.1.38 still shows its old number of rows.
