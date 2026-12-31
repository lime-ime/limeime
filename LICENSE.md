# LIME IME 授權聲明 / License

## 授權摘要

LIME IME 採用 GNU General Public License version 3 授權。

GNU GPL v3 正式授權條款以 Free Software Foundation 維護的英文版本為準。

https://www.gnu.org/licenses/gpl-3.0.en.html

GNU 也提供非正式翻譯連結，其中包含繁體中文翻譯，可協助理解授權內容。

https://www.gnu.org/licenses/translations.en.html

除非個別原始碼檔案或 bundled asset 另有相容授權或致謝聲明，本程式碼庫
中的 LIME IME 原始碼皆以 GPL v3 散布。

## License Summary

LIME IME is licensed under the GNU General Public License, version 3.

SPDX-License-Identifier: GPL-3.0-only

The official GNU GPL v3 license text is maintained by the Free Software
Foundation.

https://www.gnu.org/licenses/gpl-3.0.en.html

Unless a source file or bundled asset states a different compatible license or
attribution notice, the LIME IME source code in this repository is distributed
under GPL v3.

## 輸入法碼表致謝

LIME IME 內建或下載多種繁體中文輸入法碼表與字典。特此感謝下列作者
與提供者。

| 字根表 | 致謝 |
|--------------|-----------------|
| OpenVanilla 注音字根 | 感謝 [openvanilla/openvanilla](https://github.com/openvanilla/openvanilla) |
| OpenVanilla 注音字根 (BIG5 字集) | 感謝 [openvanilla/openvanilla](https://github.com/openvanilla/openvanilla) |
| 倉頡字根、倉頡字根 (BIG5字集)、倉頡香港字字根 | 感謝朱邦復發明倉頡輸入法，並感謝倉頡之友·馬來西亞與倉頡三代補完計劃修訂碼表：[Cangjie3-Plus](https://github.com/Arthurmcarthur/Cangjie3-Plus)，MIT 授權。部分舊有字碼取自數位發展部 2026 [CNS11643中文標準交換碼全字庫](https://www.cns11643.gov.tw)（依[政府資料開放授權條款](https://data.gov.tw/license)釋出），部分取自其 94.2 舊版（檔案 cangjie.cin，載明 Public Domain，由趙惟倫轉換格式）；另感謝 [libcangjie](https://gitlab.freedesktop.org/cangjie/libcangjie)（Public Domain）與 [ibus-table-chinese](https://github.com/mike-fabian/ibus-table-chinese) 的倉頡之友碼表。 |
| 倉頡五代字根 | 感謝朱邦復發明倉頡輸入法，並感謝倉頡之友·馬來西亞與倉頡五代補完計劃修訂碼表：[Cangjie5](https://github.com/Jackchows/Cangjie5)，MIT 授權。舊有字碼來自[倉頡之友](http://www.chinesecj.com)第五代倉頡輸入法 ver.20110705；另感謝 [libcangjie](https://gitlab.freedesktop.org/cangjie/libcangjie)（Public Domain）。 |
| OpenVanilla 大易字根 | 感謝大易輸入法作者王贊傑授權 |
| 老刀行列字根 | 感謝行列輸入法作者廖明德授權，並感謝老刀（gontera）持續提供行列碼表更新。碼表來源：[gontera/array30](https://github.com/gontera/array30)，v2026-1.11。 |
| 老刀行列10字根 | 感謝行列輸入法作者廖明德授權，並感謝老刀持續提供行列碼表更新。 |
| 華象直覺字根 | 感謝華象直覺輸入法發明人／製作者陳華偉授權。 |
| 筆順五碼字根 | 感謝香港長者資訊天地提供授權。 |
| 哈哈倉頡字根 | 感謝尹卂提供哈哈倉頡碼表，依 CC BY 4.0 授權釋出。來源與更新網址：https://ejsoon.vip/haha |
| 快速倉頡第六代字根 | 快倉2000／快速倉頡輸入法第六代（SmartCangJie6）來源為 https://github.com/scj2000/scj-tables/blob/master/scj6/scj6.txt，Copyright (C) 2002-2009 麥志洪與 Quintus Leung，依 GPL version 3 or later 授權。 |
| 三碼輸入法字根表／碼表 | 感謝三碼輸入法作者無書自通（源自王堯世先生象形王碼輸入法二代之改編創作）授權。官方網站及版本來源：https://3code-type.github.io/ 。 |

若您是下載字根表的作者或提供者，希望修正致謝文字，或提出版權異議，請透過
GitHub Issue 提出，我們會儘快處理。

## 輸入法碼表版權聲明

LIME 是一個輸入法框架。從網路下載或自行加入的輸入法碼表與字典，
可能各自有不同的版權或授權條件。使用者與散布者加入外部碼表時，
應尊重原作者或提供者的授權條款。

三碼輸入法（GitHub issue #159）：作者無書自通同意 LIME 專案保存、轉換、打包、
散布及維護更新三碼碼表；僅限免費使用，不得作商業用途。

## Third-Party Open Source Notices

The project uses the following open source libraries or platform components.
Their licenses remain with their respective authors.

### Bundled Data

| Data | Source | License |
|------|--------|---------|
| English word frequency dictionary (`dictionary.db` `basescore`) | Google Books Ngrams (<https://books.google.com/ngrams>), English 1-grams v3 (2020-02-17) | Creative Commons Attribution 3.0 Unported (CC BY 3.0) |
| SmartCangJie6 / 快速倉頡第六代 table (`scj`) | SCJ2000 / 快倉2000 (`scj6.txt`, <https://github.com/scj2000/scj-tables/blob/master/scj6/scj6.txt>) | GNU General Public License version 3 or later (GPL-3.0-or-later) |
| 三碼輸入法 table (`tricode`) | 無書自通, 三碼輸入法 (<https://3code-type.github.io/3code.cin>), v.20261222.1, page of 2026-12-21, SHA-256 `ffc9fca855ceceba7d5109c4e9c6d5b77e1b193ce52c7331c16753b3c300257d`; changed by LIME: another file format, scores added | CC BY-NC-SA 4.0 (<https://creativecommons.org/licenses/by-nc-sa/4.0/>), and the permission of the author in GitHub issue #159: free use, non-commercial (see 「輸入法碼表版權聲明」 above) |
| 行列30 table (`array`) | Method: 廖明德; file: gontera (<https://github.com/gontera/array30>), v2026-1.11 of 2026-10-14, SHA-256 `b3cd517b91a9dcecfb7d99f9379f8057be6f6f3e9ac131a17668f0b4f884f20c`; changed by LIME: another file format, scores added | Free use by the statement of 廖明德 (<https://github.com/gontera/array30/wiki>); text: [TABLES_NOTICE.txt](Database/TABLES_NOTICE.txt) |
| Emoji data (in lime-core) | Unicode `emoji-test.txt` 17.0 (<https://unicode.org/Public/17.0.0/emoji/emoji-test.txt>), © 2025 Unicode, Inc.; emojibase-data 17.0.0 (<https://github.com/milesj/emojibase>), Copyright (c) 2017-2019 Miles Johnson | Unicode data: Unicode License V3 (<https://www.unicode.org/license.txt>); emojibase-data: MIT License; full texts: [emoji.txt](LimeStudio/app/src/main/assets/licenses/emoji.txt) |
| Related words (`related` in `lime.db`) | From the DIME language model (「DIME 智慧選字詞庫」, <https://github.com/jrywu/DIME>). Changes: pairs selected, probabilities converted to whole numbers, some numbers made lower, another table format | Creative Commons Attribution 4.0 (CC BY 4.0, <https://creativecommons.org/licenses/by/4.0/>); sources of the model, with the names of the Tatoeba authors: [hanconvert.txt](LimeStudio/app/src/main/assets/licenses/hanconvert.txt) |
| Traditional/Simplified character table (`Database/hanconvertv2.db`, no part of the apps) | OpenCC 1.4.2 (<https://github.com/BYVoid/OpenCC/tree/025f371dc76b598d77384fbdab90c937471844d8>), changed by LIME: one character to one character, some rows left out, 87 corrections | Apache License 2.0; full text: [hanconvert.txt](LimeStudio/app/src/main/assets/licenses/hanconvert.txt) |
| Character scores (`Database/hanconvertv2.db`, no part of the apps) | Calculated from the DIME language model (「DIME 智慧選字詞庫」, <https://github.com/jrywu/DIME>). Changes: converted to whole numbers | Creative Commons Attribution 4.0 (CC BY 4.0, <https://creativecommons.org/licenses/by/4.0/>); sources of the model: [hanconvert.txt](LimeStudio/app/src/main/assets/licenses/hanconvert.txt) |
| 倉頡 tables (`cj`, `cjbig5`, `cjhk`, `cj5`) | Cangjie3-Plus (<https://github.com/Arthurmcarthur/Cangjie3-Plus>), Cangjie5 (<https://github.com/Jackchows/Cangjie5>). Older codes: CNS11643 (數位發展部 2026 CNS11643中文標準交換碼全字庫, <https://www.cns11643.gov.tw>, and the file cangjie.cin of its older edition 94.2, converted by 趙惟倫, 2007), libcangjie 1.4.0 (<https://gitlab.freedesktop.org/cangjie/libcangjie>), the 倉頡 tables of ibus-table-chinese (<https://github.com/mike-fabian/ibus-table-chinese>), Unihan (<https://www.unicode.org/charts/unihan.html>); for `cj5`: 倉頡之友 (<http://www.chinesecj.com>), ver.20110705. Changed by LIME | Cangjie3-Plus and Cangjie5: MIT License; CNS11643, present data: Open Government Data License (政府資料開放授權條款, <https://data.gov.tw/license>); CNS11643, edition 94.2: the file says "Public Domain"; libcangjie: public domain; ibus-table-chinese 倉頡 tables: "Freely redistributable without restriction"; Unihan: Unicode License V3 (<https://www.unicode.org/license.txt>); full texts and all sources: [TABLES_NOTICE.txt](Database/TABLES_NOTICE.txt) |
| More codes of the 倉頡 table of LIME 7 (`Database/lime7/cj.limedb`) | Unihan 18.0.0, `kCangjie` (<https://www.unicode.org/Public/18.0.0/ucd/Unihan.zip>), © Unicode, Inc.; the other sources are in the row above | Unicode License V3 (<https://www.unicode.org/license.txt>); full text: [emoji.txt](LimeStudio/app/src/main/assets/licenses/emoji.txt) |
| Code page 950 table of 字集查詢範圍 (LIME for macOS) | `bestfit950.txt`, the Windows best-fit mapping of code page 950 (<https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WindowsBestFit/bestfit950.txt>), © Unicode, Inc. LIME keeps only which characters the code page has | Unicode License V3 (<https://www.unicode.org/license.txt>); full text: [emoji.txt](LimeStudio/app/src/main/assets/licenses/emoji.txt) |
| 注音 table (`phonetic`) | OpenVanilla `bpmf-ext.cin` (<https://github.com/openvanilla/openvanilla>), readings and counts of McBopomofo (<https://github.com/openvanilla/McBopomofo>); changed by LIME | Public domain; McBopomofo: MIT License; full text: [TABLES_NOTICE.txt](Database/TABLES_NOTICE.txt) |
| Scores (`basescore`) of these 倉頡 and 注音 tables, and of the 三碼 and 行列30 tables | Calculated from the DIME language model (「DIME 智慧選字詞庫」, <https://github.com/jrywu/DIME>). Changes: converted to whole numbers and adjusted for each code | Creative Commons Attribution 4.0 (CC BY 4.0, <https://creativecommons.org/licenses/by/4.0/>); sources of the model, with the names of the Tatoeba authors: [TABLES_NOTICE.txt](Database/TABLES_NOTICE.txt) |

The bundled English `basescore` data is derived from Google Books Ngrams English
1-gram frequency counts, aggregated and log-scaled to a word-frequency score by
`scripts/build_dictionary_db.py`. It is redistributed under CC BY 3.0
(<https://creativecommons.org/licenses/by/3.0/>). Per-user learned `score` is private
local data and is not bundled or distributed.

### Android Runtime Dependencies

| Component | License |
|-----------|---------|
| Android Gradle Plugin | Apache License 2.0 |
| AndroidX AppCompat, Core, Legacy Support, Preference, SlidingPaneLayout, Lifecycle, Fragment/Test, Espresso, AndroidX Test | Apache License 2.0 |
| Google Material Components for Android | Apache License 2.0 |
| Kotlin Gradle Plugin / Kotlin BOM | Apache License 2.0 |
| desugar_jdk_libs | Apache License 2.0 |
| Zip4j | Apache License 2.0 |
| Google Play Billing AIDL interface | Apache License 2.0 |
| lime-core (<https://github.com/jrywu/lime-core>) | BSD 3-Clause License. It contains work of Yahoo! KeyKey (BSD 3-Clause), Rust crates (MIT License), and on Android SQLite (public domain). All notices: `native/lime-core/THIRD_PARTY_NOTICES.md`. The list of supplied related pairs comes from a model with the license CC BY 4.0: `native/lime-core/src/merge/related_d9466e7_LICENSE.txt` |
| Rust standard library (in lime-core) | MIT License or Apache License 2.0 |

### iOS Runtime Dependencies

| Component | License |
|-----------|---------|
| GRDB.swift | MIT License |
| ZIPFoundation | MIT License |
| lime-core (<https://github.com/jrywu/lime-core>) | BSD 3-Clause License. It contains work of Yahoo! KeyKey (BSD 3-Clause), Rust crates (MIT License), and on Android SQLite (public domain). All notices: `native/lime-core/THIRD_PARTY_NOTICES.md`. The list of supplied related pairs comes from a model with the license CC BY 4.0: `native/lime-core/src/merge/related_d9466e7_LICENSE.txt` |
| Rust standard library (in lime-core) | MIT License or Apache License 2.0 |

### Test-Only Dependencies

| Component | License |
|-----------|---------|
| JUnit 4 | Eclipse Public License 1.0 |
| Mockito Core / Mockito Android | MIT License |

These test-only dependencies are used for development and automated testing and
are not intended to be distributed as part of the runtime app.
