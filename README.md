# ![萊姆輸入法](LimeStudio/app/src/main/res/drawable-hdpi/logo.png) 萊姆輸入法

LIME 是一套以繁體中文輸入為核心的開源輸入法專案，持續開源維護，目前支援 Android 與 iOS 兩大平台。

本次 2026 版本為相隔多年後的長週期更新，重點包含 Android 新版相容性與整體穩定性提升。

## 官方網站與使用手冊

一般使用者請從官方網站開始：

- **官方網站**：<https://lime-ime.github.io/limeime>
- **使用手冊**：<https://lime-ime.github.io/limeime/pages>

第一次[安裝啟用](https://lime-ime.github.io/limeime/pages/quick-start.html)、[換機備份還原](https://lime-ime.github.io/limeime/pages/database-management.html)、[鍵盤輸入](https://lime-ime.github.io/limeime/pages/keyboard-input.html)、[調整喜好設定](https://lime-ime.github.io/limeime/pages/preferences.html)、[按鍵震動](https://lime-ime.github.io/limeime/pages/preferences.html)、[語音輸入](https://lime-ime.github.io/limeime/pages/troubleshooting.html)或[疑難排解](https://lime-ime.github.io/limeime/pages/troubleshooting.html)，請先閱讀使用手冊。

## 隱私與安全性

LIME 不收集、不分享任何使用者資訊，也不要求帳號登入或個人資料存取。所有輸入內容與學習資料僅保存在裝置本機。

App 僅在功能需要時宣告少數權限（如下載碼表、按鍵震動、內建語音輸入等），各權限的實際用途與平台差異，請見手冊的[隱私說明](https://lime-ime.github.io/limeime/pages/privacy.html)。

## 下載

### 最新正式版（GitHub Release）

- 版本：v6.1.39
- APK：[LIMEHD2026-6.1.39.apk](https://github.com/lime-ime/limeime/releases/download/v6.1.39/LIMEHD2026-6.1.39.apk)

<!-- LIME7_NIGHTLY_START -->
### LIME 7 夜間建置（更新日期：2027-01-03）

這是測試版本，安裝前請先備份輸入法資料。

| 平台 | 版本 | 建置日期 | 下載 | SHA-256 |
|------|------|----------|------|---------|
| Android | 7.0.1 (300000010) | 2027-01-03 | [LIME7-Android.apk](https://github.com/lime-ime/limeime/raw/d95367dc2f2001dad57ab9a6ba2c34f5324710b3/installer/LIME7-Android.apk) | `99549ffbb9673111b04980a6c3ef32e905b0c3acb675f50fa8040e49fea55a0d` |
| macOS | 7.0.1 (6) | 2027-01-03 | [LIME7-macOS.pkg](https://github.com/lime-ime/limeime/raw/032a3378fed00e35e8f89e97260bb9630820ddc4/installer/LIME7-macOS.pkg) | `5909878cc62b0a82440620db8835c9105b3f408ffa67af423295d914ce5e3275` |

#### Android

- 原始碼：[`ee78bec5`](https://github.com/lime-ime/limeime/commit/ee78bec5f1db9a75a5c9cefbf9bacf817808ba44)；lime-core：[`c38d0d85`](https://github.com/jrywu/lime-core/commit/c38d0d854e26472b3ca20fb7bfd792d6bc9fe240)
- 測試狀態：此安裝檔通過另一次獨立檢查（模擬器上：覆蓋安裝前一版夜間建置並保留學習紀錄、乾淨安裝、基本打字、表情符號）；未在實機測試。同一原始碼的完整自動測試 1513 項中有 9 項未通過、11 項未執行，未通過的項目列於下列已知問題。
- 安裝後的名稱是「萊姆輸入法N」，可與其他版本的萊姆並存。它一開始沒有您的學習紀錄；可先在原本的萊姆備份，再於這個版本還原。
- 已知問題：
  - [#475](https://github.com/lime-ime/limeime/issues/475) 部分詞語學習的自動測試未通過，原因尚未確定；學習功能請視為未完全驗證
  - [#473](https://github.com/lime-ime/limeime/issues/473) 關閉「智慧組詞」時，部分注音鍵盤的候選字順序與 LIME 6 不同
  - [#462](https://github.com/lime-ime/limeime/issues/462) 部分 wb 字根的候選字順序與 LIME 6 不同
  - [lime-core #34](https://github.com/jrywu/lime-core/issues/34) 注音連打時，首音節的單字排得很後面
  - [lime-core #41](https://github.com/jrywu/lime-core/issues/41) 注音 56j4w 會提示「植物大」
  - [#468](https://github.com/lime-ime/limeime/issues/468) 表情符號搜尋後，輸入的字根留在訊息欄
  - [#445](https://github.com/lime-ime/limeime/issues/445) 部分對話框仍可能顯示版權文字
  - [#443](https://github.com/lime-ime/limeime/issues/443) 下載的碼表缺少注音符號清單與行列簡碼、特別碼、詞彙
  - [#438](https://github.com/lime-ime/limeime/issues/438) 「匯入預設字庫」仍讀取 LIME 6 資料庫
  - [#433](https://github.com/lime-ime/limeime/issues/433) 首次啟動期間輸入的詞語配對可能遺失
  - [#460](https://github.com/lime-ime/limeime/issues/460) 長時間匯入或備份期間選的字不會學習
  - [#434](https://github.com/lime-ime/limeime/issues/434) 還原對話框沒有說明現有資料會全部被取代
  - [#399](https://github.com/lime-ime/limeime/issues/399) 擴充區字根之後，組字提示少顯示一個字根

#### macOS

- 原始碼：[`ee78bec5`](https://github.com/lime-ime/limeime/commit/ee78bec5f1db9a75a5c9cefbf9bacf817808ba44)；lime-core：[`c38d0d85`](https://github.com/jrywu/lime-core/commit/c38d0d854e26472b3ca20fb7bfd792d6bc9fe240)
- 測試狀態：此安裝檔通過另一次獨立檢查（全新 macOS 27.3.1 虛擬機：安裝、下載注音與倉頡並打字、密碼欄不學習、自前一版更新後保留學習紀錄、移除後沒有空白項目）。未在 Intel 機型與其他 macOS 版本測試。
- 已知問題：
  - [#477](https://github.com/lime-ime/limeime/issues/477) 更新後不沿用舊的「中英切換熱鍵」設定，Shift 會開始切換中／英；不能再只選左 Shift 或右 Shift
  - [#478](https://github.com/lime-ime/limeime/issues/478) 移除後未登出就重新安裝，輸入法選單看不到萊姆；登出再登入即可
  - [#475](https://github.com/lime-ime/limeime/issues/475) 部分詞語學習的自動測試未通過，原因尚未確定；學習功能請視為未完全驗證
  - [#473](https://github.com/lime-ime/limeime/issues/473) 關閉「智慧組詞」時，部分注音鍵盤的候選字順序與 LIME 6 不同
  - [#469](https://github.com/lime-ime/limeime/issues/469) ␣ 標記可能不在空白鍵實際選取的候選字旁
  - [#471](https://github.com/lime-ime/limeime/issues/471) 行列 的部分字集查詢範圍沒有資料（行列40 打不出字）
  - [#472](https://github.com/lime-ime/limeime/issues/472) 安裝檔沒有移除工具，Remove.command 不回報錯誤
  - [#453](https://github.com/lime-ime/limeime/issues/453) 設定視窗與 iPad 版不同
<!-- LIME7_NIGHTLY_END -->

## 版本與相容性

- 套件名稱：net.toload.main.hd2026
- 顯示名稱：萊姆輸入法A
- 目標 SDK：37
- 最低支援 SDK：25（Android 7.1；自 v6.1.32 起）
- GitHub Release APK 與 Google Play 版本使用不同套件名稱與簽署金鑰，可以同時安裝並共存，但不能互相直接更新或升級
- Google Play 封閉測試使用者請從 Google Play 更新。若要在 GitHub APK 與 Google Play 版本之間切換使用，請先備份輸入法資料

### 為何自 v6.1.32 起最低支援 Android 7.1（API 25）

LIME 的輸入法碼表由 GitHub 雲端下載；GitHub 會將下載導向使用 Let's Encrypt 憑證鏈的 `raw.githubusercontent.com`。Android 7.0（API 24）以前的系統 CA 信任庫不包含該憑證鏈所需的 ISRG Root X1，因此無法建立受信任的 TLS 連線，碼表下載與安裝會失敗。

系統 CA 信任庫屬於 Android 作業系統，App 無法安全地替舊系統更新。LIME 不採用略過憑證驗證或內建自訂 CA 的繞過方式，因此從 v6.1.32 起，Android 版本的最低支援層級設定為 API 25。API 21–24 裝置無法從 Google Play 安裝 v6.1.32 之後的版本，也無法側載新版 APK；仍可繼續使用 v6.1.31 或更早的相容版本。

## 開發

本專案包含 Android 與 iOS 兩套平台原始碼，2026 版本並重整了程式架構：

- **Android（`LimeStudio/`，Java / Kotlin）**：以 Android Studio 開啟 `LimeStudio/` 專案根目錄，待 Gradle Sync 完成後，選擇 `app` 設定檔即可建置與執行。建議使用近期版本的 Android Studio 與相符的 Android SDK / Build Tools。
- **iOS（`LimeIME-iOS/`，Swift）**：以 Xcode 開啟 `LimeIME-iOS/LimeIME.xcodeproj`，選好目標 scheme 與簽署團隊後即可建置與執行。鍵盤擴充需在實機或模擬器上啟用後測試。

## 主要技術規格文件

開發前建議先閱讀以下核心架構與格式規格文件（位於 `docs/`）：

### 架構

- [LimeIME 架構總覽](docs/LIMEIME_ARCHITECTURE.md) — 整體架構與模組關係
- [UI 架構（MVC）](docs/UI_ARCHITECTURE.md) — 介面層的 MVC 設計
- [IMService 規格](docs/IM_SERVICE.md) — 輸入法服務核心規格

### 資料與格式

- [`limedb` 規格](docs/LIMEDB_SPEC.md) — LimeDB 資料庫格式
- [CIN / LIME 檔案格式規格](docs/CIN_LIME_SPEC.md) — 輸入法碼表文字格式

### 鍵盤佈局

- [Android / iPhone 鍵盤佈局](docs/ANDROID_IPHONE_KEYBOARD.md) — 跨平台鍵盤佈局與特殊鍵行為
- [iPad 鍵盤佈局](docs/IPAD_KEYBOARD.md) — iPad 專屬鍵盤佈局與候選列

### 設定

- [LIME Settings 規格](docs/LIME_SETTINGS.md) — 設定 App 與喜好設定規格
- [喜好設定對照表](docs/PREFS_TABLE.md) — iOS 與 Android 各喜好設定項目對照

## 問題回報

若您遇到使用問題，請優先透過 GitHub Issue 回報，並盡量提供以下資訊：

- 裝置品牌與型號（例如：Samsung Galaxy S23 / iPhone 15）
- 系統版本（例如：Android 14 / API 34，或 iOS 17）
- App 版本（例如：v6.1.34）
- 安裝來源（GitHub Release 或歷史版本 APK）
- 問題發生步驟與預期結果
- 實際結果與錯誤訊息（若有）

資訊越完整，越能加速問題重現與修正。

## 開發團隊

- Jeremy Wu
- Julian Chen
- Art Hung

## 聯絡方式

- 萊姆小編 [limeimetw@gmail.com](mailto:limeimetw@gmail.com)

## 版權說明

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](https://www.gnu.org/licenses/gpl-3.0)

萊姆輸入法採用 GNU General Public License v3 授權。完整授權條款、輸入法碼表致謝與第三方元件說明，請見手冊的[版權說明](https://lime-ime.github.io/limeime/pages/license.html)與 [LICENSE.md](LICENSE.md)。
