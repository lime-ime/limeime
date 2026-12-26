# 版權說明

萊姆輸入法是自由開源軟體，採用 GNU General Public License v3 授權。內建與下載的輸入法碼表、字典與第三方元件各有其授權與致謝，整理於下。

## 授權條款

- **授權：**萊姆輸入法採用 GNU General Public License version 3（`SPDX-License-Identifier: GPL-3.0-only`）授權。

- **正式條款：**GNU GPL v3 正式條款以 Free Software Foundation 維護的英文版本為準：[gnu.org/licenses/gpl-3.0.en.html](https://www.gnu.org/licenses/gpl-3.0.en.html)。

- **非正式翻譯：**GNU 另提供包含繁體中文在內的非正式翻譯連結，可協助理解授權內容：[gnu.org/licenses/translations.en.html](https://www.gnu.org/licenses/translations.en.html)。

除非個別原始碼檔案或內附素材另有相容授權或致謝聲明，本程式碼庫中的萊姆輸入法原始碼皆以 GPL v3 散布。完整原始碼公開於 [GitHub](https://github.com/lime-ime/limeime)。

## 輸入法碼表致謝

萊姆輸入法內建或可下載多種繁體中文輸入法碼表與字典，特此感謝下列作者與提供者。

| 字根表 | 致謝 |

| --- | --- |

| OpenVanilla 注音字根 | 感謝 openvanilla/openvanilla |

| OpenVanilla 注音字根（BIG5 字集） | 感謝 openvanilla/openvanilla |

| 倉頡字根、倉頡字根（BIG5 字集）、倉頡香港字字根 | 感謝朱邦復發明倉頡輸入法，並感謝倉頡之友·馬來西亞與倉頡三代補完計劃修訂碼表：[Cangjie3-Plus](https://github.com/Arthurmcarthur/Cangjie3-Plus)，MIT 授權。部分舊有字碼取自數位發展部 2026 [CNS11643中文標準交換碼全字庫](https://www.cns11643.gov.tw)（依[政府資料開放授權條款](https://data.gov.tw/license)釋出），部分取自其 94.2 舊版（檔案 cangjie.cin，載明 Public Domain，由趙惟倫轉換格式）；另感謝 [libcangjie](https://gitlab.freedesktop.org/cangjie/libcangjie)（Public Domain）與 [ibus-table-chinese](https://github.com/mike-fabian/ibus-table-chinese) 的倉頡之友碼表。 |

| 倉頡五代字根 | 感謝朱邦復發明倉頡輸入法，並感謝倉頡之友·馬來西亞與倉頡五代補完計劃修訂碼表：[Cangjie5](https://github.com/Jackchows/Cangjie5)，MIT 授權。舊有字碼來自[倉頡之友](http://www.chinesecj.com)第五代倉頡輸入法 ver.20110705；另感謝 [libcangjie](https://gitlab.freedesktop.org/cangjie/libcangjie)（Public Domain）。 |

| OpenVanilla 大易字根 | 感謝大易輸入法作者王贊傑授權 |

| 老刀行列字根 | 感謝行列輸入法作者廖明德授權，並感謝老刀（gontera）持續提供行列碼表更新。碼表來源：[gontera/array30](https://github.com/gontera/array30)，v2026-1.11。 |

| 老刀行列 10 字根 | 感謝行列輸入法作者廖明德授權，並感謝老刀持續提供行列碼表更新。 |

| 華象直覺字根 | 感謝華象直覺輸入法發明人／製作者陳華偉授權。 |

| 筆順五碼字根 | 感謝香港長者資訊天地提供授權。 |

| 哈哈倉頡字根 | 感謝尹卂提供哈哈倉頡碼表，依 CC BY 4.0 授權釋出。來源：ejsoon.vip/haha |

| 快速倉頡第六代字根 | 快倉2000／快速倉頡輸入法第六代（SmartCangJie6）來源為 [github.com/scj2000/scj-tables/scj6/scj6.txt](https://github.com/scj2000/scj-tables/blob/master/scj6/scj6.txt)，Copyright (C) 2002-2009 麥志洪與 Quintus Leung，依 GPL version 3 or later 授權。 |

| 三碼字元 | 感謝三碼輸入法作者無書自通（源自王堯世先生象形王碼輸入法二代之改編創作）授權，僅限免費使用，不得作商業用途。碼表來源：[3code-type.github.io](https://3code-type.github.io/)，v.20261222.1，[CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/)，經 LIME 改變檔案格式並加上字頻分數。 |

> 若您是碼表作者或提供者，希望修正致謝文字或提出版權異議，請透過 [GitHub Issue](https://github.com/lime-ime/limeime/issues) 提出，我們會儘快處理。

## 輸入法碼表版權聲明

萊姆輸入法是一個輸入法框架。從網路下載或自行加入的輸入法碼表與字典，可能各自有不同的版權或授權條件。使用者與散布者加入外部碼表時，應尊重原作者或提供者的授權條款。

## 第三方開源元件

本專案使用下列開源函式庫與平台元件，其授權歸屬各自作者。

### 內附資料

| 資料 | 來源 | 授權 |

| --- | --- | --- |

| 英文詞頻字典（dictionary.db 的 basescore） | Google Books Ngrams，English 1-grams v3（2020-02-17） | CC BY 3.0 |

| SmartCangJie6／快速倉頡第六代字根（`scj`） | SCJ2000／快倉2000（`scj6.txt`，[github.com/scj2000/scj-tables/scj6/scj6.txt](https://github.com/scj2000/scj-tables/blob/master/scj6/scj6.txt)） | GPL v3 or later |

| 表情符號資料（`emoji.db`） | Unicode `emoji-test.txt` 17.0（[unicode.org/Public/17.0.0/emoji/emoji-test.txt](https://unicode.org/Public/17.0.0/emoji/emoji-test.txt)），© 2025 Unicode, Inc.；emojibase-data 17.0.0（[github.com/milesj/emojibase](https://github.com/milesj/emojibase)），Copyright (c) 2017-2019 Miles Johnson | Unicode 資料：Unicode License V3（[www.unicode.org/license.txt](https://www.unicode.org/license.txt)）；emojibase-data：MIT License；[授權全文](https://github.com/lime-ime/limeime/blob/master/LimeStudio/app/src/main/assets/licenses/emoji.txt) |

| 關聯字庫（`lime.db` 的 `related`） | 取自「DIME 智慧選字詞庫」（[github.com/jrywu/DIME](https://github.com/jrywu/DIME)），經 LIME 修改：挑選詞對、機率換算為整數、調低部分數值、改為 LIME 的格式 | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)，[詞庫來源與 Tatoeba 例句作者名單](https://github.com/lime-ime/limeime/blob/master/LimeStudio/app/src/main/assets/licenses/hanconvert.txt) |

| 繁簡轉換字表（`hanconvertv2.db`） | OpenCC 1.4.2（[github.com/BYVoid/OpenCC，commit 025f371d](https://github.com/BYVoid/OpenCC/tree/025f371dc76b598d77384fbdab90c937471844d8)），經 LIME 修改：一字對一字、略去部分字、更正 87 字 | Apache License 2.0，[授權全文](https://github.com/lime-ime/limeime/blob/master/LimeStudio/app/src/main/assets/licenses/hanconvert.txt) |

| 字頻分數（`hanconvertv2.db`） | 由「DIME 智慧選字詞庫」（[github.com/jrywu/DIME](https://github.com/jrywu/DIME)）計算而得，已換算為整數 | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)，[詞庫來源](https://github.com/lime-ime/limeime/blob/master/LimeStudio/app/src/main/assets/licenses/hanconvert.txt) |

| 倉頡字根、倉頡五代字根（`cj`、`cjbig5`、`cjhk`、`cj5`） | [Cangjie3-Plus](https://github.com/Arthurmcarthur/Cangjie3-Plus)、[Cangjie5](https://github.com/Jackchows/Cangjie5)；舊有字碼：[CNS11643 全字庫](https://www.cns11643.gov.tw)（數位發展部 2026，及 94.2 舊版）、[libcangjie](https://gitlab.freedesktop.org/cangjie/libcangjie)、[ibus-table-chinese](https://github.com/mike-fabian/ibus-table-chinese)（倉頡之友）、[Unihan](https://www.unicode.org/charts/unihan.html)；經 LIME 修改 | Cangjie3-Plus、Cangjie5：MIT License；CNS11643 現行資料：[政府資料開放授權條款](https://data.gov.tw/license)；CNS11643 94.2 舊版：檔案載明 Public Domain；libcangjie：Public Domain；ibus-table-chinese 倉頡碼表：Freely redistributable without restriction；Unihan：[Unicode License V3](https://www.unicode.org/license.txt)；[授權全文與所有來源](https://github.com/lime-ime/limeime/blob/master/Database/TABLES_NOTICE.txt) |

| LIME 7 倉頡字根的補充字碼 | Unihan 18.0.0 的 `kCangjie`（[www.unicode.org/Public/18.0.0/ucd/Unihan.zip](https://www.unicode.org/Public/18.0.0/ucd/Unihan.zip)），© Unicode, Inc.；其他來源同上列 | Unicode License V3，[授權全文](https://github.com/lime-ime/limeime/blob/master/LimeStudio/app/src/main/assets/licenses/emoji.txt) |

| 注音字根（`phonetic`） | OpenVanilla `bpmf-ext.cin`（[github.com/openvanilla/openvanilla](https://github.com/openvanilla/openvanilla)）、[McBopomofo](https://github.com/openvanilla/McBopomofo) 的讀音與詞頻，經 LIME 修改 | Public Domain；McBopomofo：MIT License，[授權全文與所有來源](https://github.com/lime-ime/limeime/blob/master/Database/TABLES_NOTICE.txt) |

| 上列倉頡與注音字根，以及三碼與行列30 字根的字頻分數（`basescore`） | 由「DIME 智慧選字詞庫」（[github.com/jrywu/DIME](https://github.com/jrywu/DIME)）計算而得，已換算為整數並依字碼調整 | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)，[詞庫來源與 Tatoeba 例句作者名單](https://github.com/lime-ime/limeime/blob/master/Database/TABLES_NOTICE.txt) |

內附的英文 `basescore` 資料衍生自 Google Books Ngrams 英文 1-gram 詞頻，經彙整與對數縮放為詞頻分數，依 [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/) 重新散布。各使用者的學習分數 `score` 屬本機私人資料，不會內附或散布。

### Android 執行階段相依套件

| 元件 | 授權 |

| --- | --- |

| Android Gradle Plugin | Apache License 2.0 |

| AndroidX（AppCompat、Core、Legacy Support、Preference、SlidingPaneLayout、Lifecycle、Fragment/Test、Espresso、AndroidX Test） | Apache License 2.0 |

| Google Material Components for Android | Apache License 2.0 |

| Kotlin Gradle Plugin / Kotlin BOM | Apache License 2.0 |

| desugar_jdk_libs | Apache License 2.0 |

| Zip4j | Apache License 2.0 |

| Google Play Billing AIDL interface | Apache License 2.0 |

| lime-core | BSD 3-Clause License，內含 Yahoo! KeyKey（BSD 3-Clause）、Rust 套件（MIT License），Android 版另含 SQLite（公有領域），見[完整聲明](https://github.com/jrywu/lime-core/blob/v0.2.0/THIRD_PARTY_NOTICES.md)與[相關字詞表的來源與授權](https://github.com/jrywu/lime-core/blob/v0.2.0/src/merge/related_d9466e7_LICENSE.txt)（CC BY 4.0） |

| Rust 標準函式庫（lime-core 內） | MIT License 或 Apache License 2.0 |

### iOS 執行階段相依套件

| 元件 | 授權 |

| --- | --- |

| GRDB.swift | MIT License |

| ZIPFoundation | MIT License |

| lime-core | BSD 3-Clause License，內含 Yahoo! KeyKey（BSD 3-Clause）、Rust 套件（MIT License），Android 版另含 SQLite（公有領域），見[完整聲明](https://github.com/jrywu/lime-core/blob/v0.2.0/THIRD_PARTY_NOTICES.md)與[相關字詞表的來源與授權](https://github.com/jrywu/lime-core/blob/v0.2.0/src/merge/related_d9466e7_LICENSE.txt)（CC BY 4.0） |

| Rust 標準函式庫（lime-core 內） | MIT License 或 Apache License 2.0 |

### 僅測試用相依套件

| 元件 | 授權 |

| --- | --- |

| JUnit 4 | Eclipse Public License 1.0 |

| Mockito Core / Mockito Android | MIT License |

上述僅測試用相依套件用於開發與自動化測試，不會隨應用程式一同散布。
