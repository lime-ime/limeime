# LIME 7

LIME 7 is in development. It uses [lime-core](https://github.com/jrywu/lime-core) (`native/lime-core`, a submodule) for the search, the learning, 繁簡 and the emoji, on Android and on iOS.
The design of the engine and of its database is in `native/lime-core/docs`. This page has only what is special in LIME.

## One database

- One `lime.db` has the input tables, the language model and all that the user taught. The language model is `ngram.basescore`. `userscore`, `customorder`, `phrase_time` and `pair_decision` belong to the user.
- The picks of a row are in `ngram` too, with the context `@#table/code`. The lists of all input methods sort by them.
- An app has exactly one supplied `lime.db`, the file of `scripts/phone_database.py`, with the keyboards, the English words and the model. The `lime.db` of LIME 6 is in no app; a copy is a seed of the Android tests (`androidTest/res/raw`). `blank.db` and `blankrelated.db` of Android are empty files for the export of one table, and `related_released.bin` is the list of the related words that LIME 6 supplied, so that an update keeps the pairs that the user learned or changed.
- 匯入預設字庫 (Android) brings back the pairs of the model that the user deleted, with `lime_pair_restore`. It adds no row, and what the user taught stays. The iPhone has no such button.
- On Android, LIME and lime-core use the same SQLite, the one of lime-core. On iOS both use the one of the system.
- On iOS the app and the keyboard each have their own copy. They exchange only the rows of the user and the input tables, never the rows of the model. The keyboard reads the supplied file inside the app package.

## The first start

After an update from LIME 6 and after a restore, LIME brings the model and the old scores into the same `lime.db`, in the background and in short transactions (`FirstStart`).
The user can type during this time. A stop at any place loses nothing, and the next start goes on. A failed start does not repeat for 24 hours.

## The search

- Each key asks lime-core for 50 results and a mark for more (`LdSearch`). The complete list loads more when the user scrolls. An input can have up to 200 keys.
- 注音: with a typed tone, the first character of the table stays first (rule A), and an unfinished phrase of the model can be in the first group (rule B). `scripts/ldqp_examples.json` has the examples.
- Other tables: the rows of the full code come first, in the order of the table, and the best known phrase is second. `scripts/input_method_cases.txt` has the cases.
- 快拼 finds phrases by the first key of each character. It is on in both apps. It works with the table `phonetic`, on the keyboards 標準 and 倚天 41. `LD_MEASURE` is the build setting that logs the memory and the time of each search in the iPhone keyboard.

## The learning

- Each pick of a row counts. The first result of a list teaches no new phrase, because the user only confirmed the order.
- The next words come from lime-core (`NextWords`). Two picks that stand together are a pair. Typed keys and English words are none.
- Hold a candidate for ×, which removes a phrase or a related word, for 記住新詞, and for 編輯字碼. See CANDIDATE_REMOVE_EDIT.md.
- A password field teaches nothing.

## Tables

注音, 倉頡 and 行列 have one common table each, in `Database/lime7`. An older installed table gets the button 更新. The rows, the picks and the settings of the user stay (`IMOlderTable`, `TableUpdateTest`).

## The build

Each build is LIME 7: it has lime-core and the `lime.db` with the language model, and it stops if one of them cannot be made. The model is not in this repository. `scripts/phone_database.py` downloads it from [DIME](https://github.com/jrywu/DIME) at a pinned commit, checks its SHA-256, adds the English words of `Database/dictionary.db`, and makes the `lime.db` of the app and the text for its license page. lime-core needs rustup and the NDK; `python3 scripts/build_lime_core.py tools` prints the commands that install what is missing.

```
git submodule update --init native/lime-core
python3 scripts/phone_database.py          # for Xcode; Gradle runs the script itself
```

- **iOS:** every build packages the result in `LimeIME-iOS/Model` and stops without it (`LIME7_MODEL` in `Version.xcconfig`; `LIME7_MODEL=FOLDER` gives another folder). Xcode Cloud makes it in `ci_scripts/ci_post_clone.sh`. The scheme **LIME 7 Test** builds an app with its own identifiers, so it stands beside the LIME of the App Store and does not touch its data. `python3 scripts/prepare_ios.py` checks and prepares all that the Mac needs.
- **Android:** in `LimeStudio`, `./gradlew :app:assembleDebug`, `:app:assembleRelease` or the build in Android Studio. The task `makeLimeDatabase` runs the script and writes `app/build/lime-database`; it runs again after a change of its inputs or after `clean`, and then needs the network. `./gradlew :app:assembleLime7Test` makes `LIME7-test.apk` for arm64 and armv7: the app `org.limeime.lime7` with the name LIME 7 測試 stands beside an installed LIME 6 and does not touch its data. It is signed with the debug key. `-PlimeNightly` puts `(nightly build pre-release) ` before the version name; the file name then ends with `-nightly`.

Tables download from the branch `lime7` in the builds of both phones.
