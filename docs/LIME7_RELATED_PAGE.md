# LIME 7: the page of 關聯字庫 has no 清除

## Current status

Done on Android, iPhone/iPad and Mac. It is not in a release yet. Only the settings page changes.

## Request

Decision of the owner (January 1): in LIME 7, the page of 關聯字庫 (聯想字庫) keeps its entry, but no longer has the 清除 button. Only this page changes. The other tables keep their 移除 or 清除.

## Chosen behaviour

The page keeps the count, browse and edit, and export.

| Platform | Button before | In LIME 7 |
|---|---|---|
| Android | 移除輸入法, at the bottom of the page | Not shown on the page of 關聯字庫 (`ImDetailFragment`, `BuildConfig.LIME7`) |
| iPhone and iPad | 清除關聯字庫, with its question and the hint for 完整取用 | Removed (`IMDetailView`) |
| Mac | The button at the bottom of the page | Not shown on the page of 關聯字庫 (`IMDetailView`) |

## What stays unchanged

- LIME 6. It keeps its button.
- The database. DIME 2 and LIME 7 share one engine, one database format and one `lime.db`. No table, row or format changes.
- 還原預設資料庫.
- The pages of the input tables, with their 移除輸入法.
- On Android, 匯入預設字庫 for 關聯字庫, and the removal of one related pair in the editor.

## Tests

- Android: `TableUpdateTest.onlyThePageOfTheRelatedWordsHasNoRemoveButton` checks that the page of 關聯字庫 hides the button and that the page of 倉頡 shows it. The class `TableUpdateTest` passed, 9 of 9, on an Android 15 emulator (arm64).
- No Android test pressed the button on the page of 關聯字庫, so none was removed or changed.
- iPhone and iPad: the app builds, and the page was checked in the simulator without the button.
- Mac: the app builds, and the page was checked in a macOS virtual machine without the button.
