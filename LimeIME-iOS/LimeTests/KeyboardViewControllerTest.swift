/*
 *
 *  *
 *  **    Copyright 2026, The LimeIME Open Source Project
 *  **
 *  **    Project Url: http://github.com/lime-ime/limeime/
 *  **
 *  **    This program is free software: you can redistribute it and/or modify
 *  **    it under the terms of the GNU General Public License as published by
 *  **    the Free Software Foundation, either version 3 of the License, or
 *  **    (at your option) any later version.
 *  *
 *  **    This program is distributed in the hope that it will be useful,
 *  **    but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  **    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  **    GNU General Public License for more details.
 *  *
 *  **    You should have received a copy of the GNU General Public License
 *  **    along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *  *
 *
 */

import XCTest
import AVFoundation
import GRDB
import UIKit
@testable import LimeIME

final class KeyboardViewControllerTest: XCTestCase {
    override func setUp() {
        super.setUp()
        waitForFirstStarts()
    }

    override func tearDown() {
        waitForFirstStarts()
        super.tearDown()
    }


    @MainActor
    func testCandidateScrollViewKeepsGlyphsClearOfSystemEdgeEffects() {
        let scroll = CandidateScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 48))
        // Older systems have no edge effects. The gate counts a skipped test as a failure.
        guard #available(iOS 26.0, *) else { return }
        XCTAssertTrue(scroll.topEdgeEffect.isHidden)
        XCTAssertTrue(scroll.bottomEdgeEffect.isHidden)
        XCTAssertTrue(scroll.leftEdgeEffect.isHidden)
        XCTAssertTrue(scroll.rightEdgeEffect.isHidden)
    }

    private struct KeyboardLayoutFixture: Decodable {
        let rows: [KeyboardRowFixture]
    }

    private struct KeyboardRowFixture: Decodable {
        let isBottomRow: Bool
        let keys: [KeyboardKeyFixture]
    }

    private struct KeyboardKeyFixture: Decodable {
        let code: Int
        let label: String
        let sublabel: String
        let widthPercent: Double
        let popupKeyboard: String
        let popupCharacters: String?   // absent in simple layouts (computer_simple/phone_simple); app defaults to "" too
        let longPressCode: Int?
    }

    func testEmojiKeyboardKeyCodesUseReservedCrossPlatformRange() {
        XCTAssertEqual(LimeKeyCode.emojiPanel.rawValue, -201)
        XCTAssertEqual(LimeKeyCode.emojiABC.rawValue, -202)
        XCTAssertEqual(LimeKeyCode.emojiCategoryRecent.rawValue, -203)
        XCTAssertEqual(LimeKeyCode.emojiCategoryPeople.rawValue, -205)
        XCTAssertEqual(LimeKeyCode.emojiCategoryTravel.rawValue, -208)
        XCTAssertEqual(LimeKeyCode.emojiCategoryActivities.rawValue, -209)
        XCTAssertEqual(LimeKeyCode.emojiCategoryFlags.rawValue, -212)
    }

    /// KeyboardTypePolicy is the production forced-English decision — since #226
    /// `updateInputModeForCurrentField()` calls it instead of duplicating the set,
    /// so these assertions now cover runtime behaviour rather than a dead helper.
    func testURLAndSearchKeyboardTypesUsePersistedLanguageModeRoute() {
        XCTAssertFalse(KeyboardTypePolicy.isForcedEnglishKeyboardType(.URL))
        XCTAssertFalse(KeyboardTypePolicy.isForcedEnglishKeyboardType(.webSearch))
        XCTAssertFalse(KeyboardTypePolicy.isForcedEnglishKeyboardType(.default))

        XCTAssertTrue(KeyboardTypePolicy.isForcedEnglishKeyboardType(.emailAddress))
        XCTAssertTrue(KeyboardTypePolicy.isForcedEnglishKeyboardType(.numberPad))
        XCTAssertTrue(KeyboardTypePolicy.isForcedEnglishKeyboardType(.decimalPad))
        XCTAssertTrue(KeyboardTypePolicy.isForcedEnglishKeyboardType(.asciiCapableNumberPad))
        XCTAssertTrue(KeyboardTypePolicy.isForcedEnglishKeyboardType(.phonePad))
    }

    /// #226: English-first fields must stay switchable. Outlook re-inits its recipient
    /// field after every committed chip; without the manual-switch flag that re-init
    /// forces English again and Chinese names cannot be typed.
    func testForcedEnglishFieldKeepsManualChineseSwitch() {
        // Opens in English.
        XCTAssertTrue(KeyboardTypePolicy.forcesEnglish(
            keyboardType: .emailAddress, userSwitchedToChineseInField: false))

        // After the user taps 中, re-entering the same field must not force English.
        XCTAssertFalse(KeyboardTypePolicy.forcesEnglish(
            keyboardType: .emailAddress, userSwitchedToChineseInField: true))
        XCTAssertFalse(KeyboardTypePolicy.forcesEnglish(
            keyboardType: .phonePad, userSwitchedToChineseInField: true))

        // Ordinary fields are unaffected either way.
        XCTAssertFalse(KeyboardTypePolicy.forcesEnglish(
            keyboardType: .default, userSwitchedToChineseInField: false))

        // Switching back to English clears the flag (switchChiEng assigns !toEnglish),
        // so the field re-forces English rather than flipping to Chinese on re-init.
        XCTAssertTrue(KeyboardTypePolicy.forcesEnglish(
            keyboardType: .emailAddress, userSwitchedToChineseInField: false))
    }

    /// #226: prediction gates `updateCandidates()`, and iOS simulates composing by
    /// inserting the raw letter inline — so Chinese mode with prediction off shows bare
    /// Latin letters, no candidate bar, and nothing to commit. An English-first field
    /// turns prediction off for English typing; switching into Chinese must turn it back on.
    func testChineseModeAlwaysKeepsPredictionInEnglishFirstField() {
        // English-first, still in English: prediction stays off for email/phone.
        XCTAssertFalse(KeyboardViewController.predictionOnForField(
            keyboardType: .emailAddress, isEnglishOnly: true))
        XCTAssertFalse(KeyboardViewController.predictionOnForField(
            keyboardType: .phonePad, isEnglishOnly: true))
        // Numeric fields keep it even in English.
        XCTAssertTrue(KeyboardViewController.predictionOnForField(
            keyboardType: .numberPad, isEnglishOnly: true))

        // Switched into Chinese — prediction must be on or composing is dead.
        XCTAssertTrue(KeyboardViewController.predictionOnForField(
            keyboardType: .emailAddress, isEnglishOnly: false))
        XCTAssertTrue(KeyboardViewController.predictionOnForField(
            keyboardType: .phonePad, isEnglishOnly: false))
    }

    func testEnglishLayoutHasChineseSwitchOnBottomRow() {
        let rows = LimeKeyLayout.english.rows
        let bottomCodes = rows.last?.keys.map(\.code) ?? []

        XCTAssertTrue(bottomCodes.contains(LimeKeyCode.switchToIM.rawValue))
        XCTAssertFalse(bottomCodes.contains(LimeKeyCode.emojiPanel.rawValue))
    }

    func testContextualEnterKeyRestoreUsesSameBackgroundPolicyAsInitialRender() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardView.swift"),
                                encoding: .utf8)

        XCTAssertTrue(source.contains("private func restoredKeyBackgroundColor(for keyDef: KeyDef) -> UIColor"))
        XCTAssertTrue(source.contains("btn.backgroundColor = restoredKeyBackgroundColor(for: keyDef)"))
        XCTAssertFalse(source.contains("btn.backgroundColor = isModifier ? modifierKeyColor : normalKeyColor"))
    }

    func testSyncTriggerWiringIsOffMainThreadAndNotFAGated() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"),
                                encoding: .utf8)

        XCTAssertTrue(source.contains("SyncSignalObserver(signal: .tablesUpdated"))
        XCTAssertTrue(source.contains("syncScanInProgress"))
        // App Group access does NOT require Full Access, so the cold→hot sync must run
        // regardless of FA — else FA-off installs never reach the keyboard's hot DB and
        // there is no active IM. `hasFullAccess` is passed only to gate the App Group
        // WRITERS inside scanAndApply (backup / editor receipt, §1.5 Fix 3); the sync itself
        // is never FA-gated. See IOS_DB_COLD_HOT.md §1.0.2 / §1.5.
        XCTAssertTrue(source.contains("private func triggerSyncScan()"))
        XCTAssertFalse(source.contains("guard hasFullAccess else { return }"))
        XCTAssertTrue(source.contains("syncQueue.async"))
        XCTAssertTrue(source.contains(".scanAndApply(hasFullAccess: fa)"))
        XCTAssertFalse(source.contains("UITextInputMode.activeInputModes"))
        XCTAssertFalse(source.contains("value(forKey: \"activeInputMode\")"))
    }

    // §1.7 Rule 2: after a cold→hot sync, keep the current active IM when it survives in
    // the freshly-activated list, else the first available; empty request → first available.
    func testReconciledActiveIMKeepsSurvivorElseFallsToFirstAvailable() {
        XCTAssertEqual(
            KeyboardViewController.reconciledActiveIM(
                requested: "dayi", activated: ["cj4", "dayi", "phonetic"], firstAvailable: "cj4"),
            "dayi", "current IM still activated → keep it, query table follows the active keyboard")
        XCTAssertEqual(
            KeyboardViewController.reconciledActiveIM(
                requested: "dayi", activated: ["cj4", "phonetic"], firstAvailable: "cj4"),
            "cj4", "current IM removed by the sync → first available (original active keyboard gone)")
        XCTAssertEqual(
            KeyboardViewController.reconciledActiveIM(
                requested: "", activated: ["cj4", "phonetic"], firstAvailable: "cj4"),
            "cj4", "cold start with no saved IM → first available")
    }

    // §1.7 Rule 1: a no-op keyboard appearance must NOT rebuild the SearchServer. The scan
    // only ensures the hot DB file exists; prepareKeyboardRuntimeDatabase (which reseeds the
    // shared LimeDB.currentTableName to firstNick) must run only when a sync applies, via
    // setupDatabase() — never on every triggerSyncScan, or Dayi re-opens query cj4.
    func testSyncScanNoOpAppearanceDoesNotRebuildSearchServer() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"),
                                encoding: .utf8)
        guard let scanRange = source.range(of: "private func triggerSyncScan()"),
              let scanEnd = source.range(of: "private func reportFullAccessStatus()", range: scanRange.upperBound..<source.endIndex) else {
            return XCTFail("could not isolate triggerSyncScan body")
        }
        let body = String(source[scanRange.upperBound..<scanEnd.lowerBound])
        XCTAssertTrue(body.contains("DBServer.shared.ensureDatabaseFileReady()"),
                      "no-op appearance should only ensure the hot DB file, not rebuild the runtime")
        XCTAssertFalse(body.contains("DBServer.shared.prepareKeyboardRuntimeDatabase("),
                       "triggerSyncScan must not call prepareKeyboardRuntimeDatabase — it reseeds the shared query table")
    }

    func testDismissFlushRunsAfterPostFinishInputCompletion() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"),
                                encoding: .utf8)
        let disappearStart = try XCTUnwrap(source.range(of: "override func viewWillDisappear"))
        let disappearEnd = try XCTUnwrap(source.range(of: "#if DEBUG", range: disappearStart.upperBound..<source.endIndex))
        let body = String(source[disappearStart.lowerBound..<disappearEnd.lowerBound])

        let finishRange = try XCTUnwrap(body.range(of: "postFinishInput"))
        let flushRange = try XCTUnwrap(body.range(of: "flushPendingLearning"))
        XCTAssertLessThan(finishRange.lowerBound, flushRange.lowerBound,
                          "dismiss must queue the best-effort flush only after postFinishInput's learning completion")
        XCTAssertTrue(body.contains("let currentHasFullAccess = hasFullAccess"),
                      "Full Access must be captured on the main thread before the async dismissal work")
        XCTAssertTrue(body.contains("flushPendingLearning(hasFullAccess: currentHasFullAccess)"))
    }

    func testIPhoneEnglishJsonLayoutsHaveChineseSwitchOnBottomRow() throws {
        for layoutID in ["lime_english", "lime_english_number"] {
            let layout = try loadKeyboardLayoutFixture(layoutID)
            let bottomCodes = layout.rows.first(where: { $0.isBottomRow })?.keys.map(\.code) ?? []
            XCTAssertTrue(bottomCodes.contains(LimeKeyCode.switchToIM.rawValue),
                          "\(layoutID) should have 中 on the bottom row")
        }
    }

    func testIPhoneEnglishJsonLayoutsHaveChineseSwitchOnBottomRowAndFullSpaceWidth() throws {
        for layoutID in ["lime_english", "lime_english_number"] {
            let layout = try loadKeyboardLayoutFixture(layoutID)
            let bottom = try XCTUnwrap(layout.rows.first(where: { $0.isBottomRow }))
            let bottomCodes = bottom.keys.map(\.code)
            let space = try XCTUnwrap(bottom.keys.first(where: { $0.code == 32 }))

            XCTAssertTrue(bottomCodes.contains(LimeKeyCode.switchToIM.rawValue),
                          "\(layoutID) should place 中 on the bottom row")
            XCTAssertFalse(bottomCodes.contains(LimeKeyCode.emojiPanel.rawValue),
                           "\(layoutID) should not have emoji launcher on the bottom row")
            XCTAssertEqual(space.widthPercent, 30.0, "\(layoutID) should keep the full-width space key")
        }
    }

    func testIPhoneEnglishJsonLayoutsHaveNoEmojiLauncherKeyEmojiAccessedViaCandidateBar() throws {
        for layoutID in ["lime_english", "lime_english_number"] {
            let layout = try loadKeyboardLayoutFixture(layoutID)
            let allCodes = layout.rows.flatMap { $0.keys.map(\.code) }
            XCTAssertFalse(allCodes.contains(LimeKeyCode.emojiPanel.rawValue),
                           "\(layoutID): emoji launcher was moved to the candidate bar")
        }
    }

    // MARK: - iPad bottom-row tests (docs/IOS_KB_GAP.md §3.4)

    private let iPadLayoutsForBottomRowAudit: [String] = [
        "lime_phonetic_ipad", "lime_phonetic_ipad_shift",
        "lime_array_ipad", "lime_array_ipad_shift",
        "lime_array_number_ipad", "lime_array_number_ipad_shift",
        "lime_cj_ipad", "lime_cj_ipad_shift",
        "lime_cj_number_ipad", "lime_cj_number_ipad_shift",
        "lime_dayi_ipad", "lime_dayi_ipad_shift",
        "lime_dayi_sym_ipad", "lime_dayi_sym_ipad_shift",
        "lime_et26_ipad", "lime_et26_ipad_shift",
        "lime_et_41_ipad", "lime_et_41_ipad_shift",
        "lime_ez_ipad", "lime_ez_ipad_shift",
        "lime_hs_ipad", "lime_hs_ipad_shift",
        "lime_hsu_ipad", "lime_hsu_ipad_shift",
        "lime_wb_ipad", "lime_wb_ipad_shift",
    ]

    func testIPadBottomRowHasEmojiLeftOfSpaceAndNoVoiceKey() throws {
        for id in iPadLayoutsForBottomRowAudit {
            let layout = try loadKeyboardLayoutFixture(id)
            let bottom = try XCTUnwrap(layout.rows.first(where: { $0.isBottomRow }),
                                       "\(id): missing isBottomRow")
            let codes = bottom.keys.map(\.code)
            let spaceIx = try XCTUnwrap(codes.firstIndex(of: 32),
                                        "\(id): no space key in bottom row")
            XCTAssertEqual(codes[spaceIx - 1], LimeKeyCode.emojiPanel.rawValue,
                           "\(id): emoji (-201) must be immediately left of space")
            XCTAssertFalse(codes.contains(LimeKeyCode.voiceInput.rawValue),
                           "\(id): iOS layouts must not expose voiceInput (-220)")
        }
    }

    func testAllIPadJsonLayoutsUseEmojiInsteadOfMic() throws {
        let layoutsURL = projectFileURL("LimeKeyboard/Layouts")
        let urls = try FileManager.default.contentsOfDirectory(
            at: layoutsURL,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.contains("_ipad") && $0.pathExtension == "json" }

        XCTAssertFalse(urls.isEmpty)
        for url in urls {
            let source = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(source.contains(#""icon": "mic""#), url.lastPathComponent)
            XCTAssertFalse(source.contains(#""code": -99"#), url.lastPathComponent)
        }
    }

    func testAllIPadJsonLayoutsLabelSwitchToEnglishAsAbc() throws {
        let urls = try FileManager.default.contentsOfDirectory(
            at: projectFileURL("LimeKeyboard/Layouts"),
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.contains("_ipad") && $0.pathExtension == "json" }

        for url in urls {
            let layout = try JSONDecoder().decode(KeyboardLayoutFixture.self, from: Data(contentsOf: url))
            for key in layout.rows.flatMap(\.keys) where key.code == LimeKeyCode.switchToEnglish.rawValue {
                XCTAssertEqual(key.label, "abc", url.lastPathComponent)
            }
        }
    }

    // #191: the LIME 預設鍵盤 catalog row (keyboard code "lime", imkb "lime") must resolve to
    // real bundled layouts. The base faces were never ported from Android's lime.xml, so every
    // consumer — 許氏/倚天26（英文） with the English number row off, the keyboard picker, the
    // imported-IM fallback — silently degraded to lime_number via chineseLayoutCandidates.
    // Contract: Chinese-IM face — lowercase letters, one EN (-9) switch, never a 中 (-10) key.
    func testLimeBaseLayoutsExistAndUseChineseImFaceContract() throws {
        for id in ["lime", "lime_ipad", "lime_ipad_narrow"] {
            let layout = try loadKeyboardLayoutFixture(id)
            let codes = layout.rows.flatMap(\.keys).map(\.code)
            XCTAssertEqual(codes.filter { $0 == LimeKeyCode.switchToEnglish.rawValue }.count, 1,
                           "\(id): needs exactly one EN (-9) switch")
            XCTAssertFalse(codes.contains(LimeKeyCode.switchToIM.rawValue),
                           "\(id): a Chinese-IM face must not carry a 中 (-10) key")
            XCTAssertTrue(codes.contains(97), "\(id): expected the unshifted lowercase face")
            XCTAssertFalse(codes.contains(65), "\(id): expected the unshifted lowercase face")
        }

        // lime.json mirrors Android lime.xml = lime_number minus its number row.
        let lime = try loadKeyboardLayoutFixture("lime")
        let limeNumber = try loadKeyboardLayoutFixture("lime_number")
        XCTAssertEqual(lime.rows.map { $0.keys.map(\.code) },
                       Array(limeNumber.rows.dropFirst()).map { $0.keys.map(\.code) },
                       "lime must equal lime_number minus the number row")

        // Shift faces must follow the loader's <base>_ipad_shift naming (resourceId
        // composes base + iPad suffix + "_shift"); the pre-#191 lime_shift_ipad* names
        // were never reachable. Uppercase letters prove they are true shift faces.
        for id in ["lime_shift", "lime_ipad_shift", "lime_ipad_narrow_shift"] {
            let layout = try loadKeyboardLayoutFixture(id)
            let codes = layout.rows.flatMap(\.keys).map(\.code)
            XCTAssertTrue(codes.contains(65), "\(id): expected the uppercase shift face")
            XCTAssertFalse(codes.contains(97), "\(id): expected the uppercase shift face")
        }
    }

    func testIPadBottomRowSumsToHundredPercent() throws {
        for id in iPadLayoutsForBottomRowAudit {
            let layout = try loadKeyboardLayoutFixture(id)
            let bottom = try XCTUnwrap(layout.rows.first(where: { $0.isBottomRow }))
            let sum = bottom.keys.map(\.widthPercent).reduce(0, +)
            XCTAssertEqual(sum, 100.0, accuracy: 0.01,
                           "\(id): bottom row widthPercent should sum to 100")
        }
    }

    func testIPadBottomRowGlobeAndKeyboardKeysExposeOptionsMenuLongPress() throws {
        for id in iPadLayoutsForBottomRowAudit {
            let layout = try loadKeyboardLayoutFixture(id)
            let bottom = try XCTUnwrap(layout.rows.first(where: { $0.isBottomRow }))
            let globe = try XCTUnwrap(bottom.keys.first(where: { $0.code == LimeKeyCode.globe.rawValue }),
                                      "\(id): missing globe key")
            let keyboard = try XCTUnwrap(bottom.keys.first(where: { $0.code == LimeKeyCode.done.rawValue }),
                                         "\(id): missing keyboard dismiss/options key")

            XCTAssertEqual(globe.longPressCode, LimeKeyCode.keyboardOptionsMenu.rawValue,
                           "\(id): globe carries the legacy options sentinel but must route to the iOS picker")
            XCTAssertEqual(keyboard.longPressCode, LimeKeyCode.keyboardOptionsMenu.rawValue,
                           "\(id): keyboard key long press should open the keyboard options menu")
        }
    }

    func testIPadEnglishShiftLayoutShowsShiftedKeys() throws {
        let layout = try loadKeyboardLayoutFixture("lime_english_ipad_shift")
        let keys = layout.rows.flatMap(\.keys)
        let tilde = try XCTUnwrap(keys.first { $0.code == 126 })
        let q = try XCTUnwrap(keys.first { $0.code == 113 })
        let leftBrace = try XCTUnwrap(keys.first { $0.code == 123 })
        let lessThan = try XCTUnwrap(keys.first { $0.code == 60 })

        XCTAssertEqual(tilde.label, "~")
        XCTAssertEqual(q.label, "Q")
        XCTAssertEqual(leftBrace.label, "{")
        XCTAssertEqual(lessThan.label, "<")
    }

    func testDayiIPadAlphabetLayoutsKeepSemicolonAsRootKeyWithoutDualSlide() throws {
        for layoutID in ["lime_dayi_ipad", "lime_dayi_ipad_narrow"] {
            let layout = try loadKeyboardLayoutFixture(layoutID)
            let keys = layout.rows.flatMap(\.keys)
            let semicolons = keys.filter { $0.code == 59 }
            XCTAssertEqual(semicolons.count, 1,
                           "\(layoutID) must expose exactly one ASCII ; key for the Dayi 虫 root")
            let semicolon = try XCTUnwrap(semicolons.first,
                                          "\(layoutID) must expose ASCII ; as the Dayi 虫 root code")

            XCTAssertEqual(semicolon.label, ";")
            XCTAssertEqual(semicolon.longPressCode, 0,
                           "\(layoutID) must not turn the Dayi root into a dual-slide punctuation key")
            XCTAssertFalse(semicolon.label.contains("\n"))
            XCTAssertFalse(keys.contains { $0.code == 65306 || $0.code == 65307 },
                           "\(layoutID) must reserve this position for the ; root, not full-width punctuation")
        }
    }

    // feat#N02: computer_simple is phone_simple with the digit grid in computer-numpad
    // order — 7 8 9 on top, 4 5 6, 1 2 3, then 0 on the bottom row. The framing modifier
    // keys (123, ABC, ⌫, +-*/=, space, ↵) stay put; only the digit keys move.
    func testComputerSimpleLayoutUsesComputerNumpadDigitOrder() throws {
        let layout = try loadKeyboardLayoutFixture("computer_simple")

        func digitLabels(_ rowIndex: Int) -> [String] {
            layout.rows[rowIndex].keys.filter { (48...57).contains($0.code) }.map(\.label)
        }

        XCTAssertEqual(digitLabels(0), ["7", "8", "9"], "top row should read 7 8 9")
        XCTAssertEqual(digitLabels(1), ["4", "5", "6"], "middle row unchanged: 4 5 6")
        XCTAssertEqual(digitLabels(2), ["1", "2", "3"], "third row should read 1 2 3")
        let bottom = try XCTUnwrap(layout.rows.first(where: { $0.isBottomRow }))
        XCTAssertEqual(bottom.keys.filter { (48...57).contains($0.code) }.map(\.label), ["0"],
                       "0 stays on the bottom row")

        // Every digit key must emit the ASCII code matching its label (label "7" → code 55),
        // otherwise the key would type the wrong number.
        for key in layout.rows.flatMap(\.keys) where (48...57).contains(key.code) {
            XCTAssertEqual(key.code, (Int(key.label) ?? -1) + 48,
                           "digit key labelled \(key.label) must emit its matching ASCII code")
        }
    }

    func testET41PopupDigitsShowOnPhoneLongPressKeyLabels() throws {
        let layout = try loadKeyboardLayoutFixture("lime_et_41")
        let keys = layout.rows.flatMap(\.keys)
        let minus = try XCTUnwrap(keys.first { $0.code == 45 })
        let equals = try XCTUnwrap(keys.first { $0.code == 61 })

        XCTAssertEqual(minus.label, "- 5")
        XCTAssertEqual(minus.sublabel, "ㄥ")
        XCTAssertEqual(minus.popupCharacters, "5")
        XCTAssertEqual(minus.popupKeyboard, "@xml/popup_template")

        XCTAssertEqual(equals.label, "= 6")
        XCTAssertEqual(equals.sublabel, "ㄦ")
        XCTAssertEqual(equals.popupCharacters, "6")
        XCTAssertEqual(equals.popupKeyboard, "@xml/popup_template")
    }

    /// The keys must not move under the finger when Shift is pressed.
    func testShiftedLayoutsKeepTheKeyWidths() throws {
        let urls = try FileManager.default.contentsOfDirectory(
            at: projectFileURL("LimeKeyboard/Layouts"), includingPropertiesForKeys: nil)
        let names = Set(urls.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent })
        // The shifted page of the stroke keyboard is another keyboard, with four rows.
        let normal = names.filter { names.contains($0 + "_shift") && !$0.hasPrefix("lime_wb") }.sorted()
        XCTAssertTrue(normal.contains("lime_et_41"))
        for name in normal {
            let widths = try loadKeyboardLayoutFixture(name).rows.map { $0.keys.map(\.widthPercent) }
            let shifted = try loadKeyboardLayoutFixture(name + "_shift").rows.map { $0.keys.map(\.widthPercent) }
            XCTAssertEqual(shifted, widths, name)
        }
    }

    /// Each symbol of a phonetic keyboard has its key in every layout: iPhone, iPad and small iPad.
    /// The halves of a split keyboard and the one-handed keyboard take their keys from the same files.
    func testPhoneticLayoutsHaveAKeyForEverySymbol() throws {
        // The key and the symbol on it, in the order of the tables BPMF_KEY and ETEN_KEY of LimeDB.
        let standard = Array(zip("1qaz2wsx3edc4rfv5tgb6yhn7ujm8ik,9ol.0p;/-",
                                 "ㄅㄆㄇㄈㄉㄊㄋㄌˇㄍㄎㄏˋㄐㄑㄒㄓㄔㄕㄖˊㄗㄘㄙ˙ㄧㄨㄩㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦ"))
        let eten = Array(zip("abcdefghijklmnopqrstuvwxyz12347890-=;',./",
                             "ㄚㄅㄒㄉㄧㄈㄐㄏㄞㄖㄎㄌㄇㄋㄛㄆㄟㄜㄙㄊㄩㄍㄝㄨㄡㄠ˙ˊˇˋㄑㄢㄣㄤㄥㄦㄗㄘㄓㄔㄕ"))
        XCTAssertEqual(standard.count, 41)
        XCTAssertEqual(eten.count, 41)

        var missing: [String] = []
        for suffix in ["", "_ipad", "_ipad_narrow"] {
            for (base, table) in [("lime_phonetic", standard), ("lime_et_41", eten)] {
                let keys = try loadKeyboardLayoutFixture(base + suffix).rows.flatMap(\.keys)
                for (key, symbol) in table {
                    let code = Int(try XCTUnwrap(key.asciiValue))
                    // Two layouts print ㄧ with the Chinese character 一.
                    let printed = keys.first { $0.code == code }?.sublabel.replacingOccurrences(of: "一", with: "ㄧ")
                    if printed != String(symbol) { missing.append("\(base + suffix): \(key) \(symbol)") }
                }
            }
            // 倚天 26 and 許氏 use the letters only and print two or three symbols on some keys.
            for base in ["lime_et26", "lime_hsu"] {
                let keys = try loadKeyboardLayoutFixture(base + suffix).rows.flatMap(\.keys)
                let printed = keys.map { $0.label + $0.sublabel }.joined()
                for (_, symbol) in standard where !printed.contains(symbol) {
                    missing.append("\(base + suffix): \(symbol)")
                }
            }
            for base in ["lime_et26", "lime_hsu", "lime", "lime_number"] {
                let codes = Set(try loadKeyboardLayoutFixture(base + suffix).rows.flatMap(\.keys).map(\.code))
                for letter in "abcdefghijklmnopqrstuvwxyz" where !codes.contains(Int(letter.asciiValue ?? 0)) {
                    missing.append("\(base + suffix): \(letter)")
                }
            }
        }
        XCTAssertEqual(missing, [])
    }

    /// The page with Shift of 倚天 41 types ㄦ, ㄗ, ㄘ, ㄓ, ㄔ and ㄕ too.
    func testShiftedET41LayoutsKeepTheSymbolKeys() throws {
        for suffix in ["_shift", "_ipad_shift", "_ipad_narrow_shift"] {
            let codes = Set(try loadKeyboardLayoutFixture("lime_et_41" + suffix).rows.flatMap(\.keys).map(\.code))
            for key in "+:\"<>?" {
                XCTAssertTrue(codes.contains(Int(key.asciiValue ?? 0)), "lime_et_41\(suffix): \(key)")
            }
        }
    }

    // MARK: - #231 Easy Input popup roots

    /// Android splits `popupCharacters` on newline: first half → key.codes, second → display.
    func testEasyInputPhoneRootsDecodeToOneKeyEmittingTheTableCode() throws {
        let layout = try loadKeyboardLayoutFixture("lime_ez")
        let expected: [Int: (code: Int, label: String)] = [
            49: (45, "儿"), 50: (61, "母"), 51: (91, "匚"),
            52: (93, "]"), 53: (39, "Ｌ"), 54: (92, "ㄏ")
        ]
        let digitKeys = layout.rows.flatMap(\.keys).filter { expected.keys.contains($0.code) }
        XCTAssertEqual(digitKeys.count, expected.count)

        for sourceKey in digitKeys {
            let decoded = PopupCharacterLayoutPolicy.keys(from: sourceKey.popupCharacters ?? "")
            let wanted = try XCTUnwrap(expected[sourceKey.code])
            XCTAssertEqual(decoded.count, 1, "key \(sourceKey.code): no stray separator keys")
            XCTAssertEqual(decoded.first?.code, wanted.code, "key \(sourceKey.code)")
            XCTAssertEqual(decoded.first?.label, wanted.label, "key \(sourceKey.code)")
        }
    }

    /// 輕鬆 has roots on the keys up to `'`, and the page with Shift shows the same roots.
    func testEasyInputLayoutsHaveAKeyForEveryRoot() throws {
        for suffix in ["", "_ipad", "_ipad_narrow"] {
            let keys = try loadKeyboardLayoutFixture("lime_ez" + suffix).rows.flatMap(\.keys)
            let popups = keys.flatMap { PopupCharacterLayoutPolicy.keys(from: $0.popupCharacters ?? "") }
            let codes = Set(keys.map(\.code) + popups.map(\.code))
            for root in "',-./0123456789;=[\\]abcdefghijklmnopqrstuvwxyz" {
                XCTAssertTrue(codes.contains(Int(root.asciiValue ?? 0)), "lime_ez\(suffix): \(root)")
            }
            let shifted = try loadKeyboardLayoutFixture("lime_ez" + suffix + "_shift").rows.flatMap(\.keys)
            for key in keys where (97...122).contains(key.code) {
                XCTAssertEqual(shifted.first { $0.code == key.code - 32 }?.sublabel, key.sublabel,
                               "lime_ez\(suffix)_shift: \(key.label)")
            }
        }
    }

    /// A key with one character on it sends this character. The strokes of 筆順 are no ASCII.
    func testKeysSendTheCharacterOnTheirLabel() throws {
        let urls = try FileManager.default.contentsOfDirectory(
            at: projectFileURL("LimeKeyboard/Layouts"), includingPropertiesForKeys: nil)
        let names = urls.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent }
            .filter { $0.hasPrefix("lime") }.sorted()
        XCTAssertTrue(names.contains("lime_ez_shift"))
        for name in names {
            for key in try loadKeyboardLayoutFixture(name).rows.flatMap(\.keys) where key.code > 32 {
                // The second symbol of a key follows a tab, written as \t in the files.
                let label = key.label.components(separatedBy: "\\t")[0].lowercased()
                guard label.count == 1, let ascii = label.first?.asciiValue else { continue }
                XCTAssertEqual(String(UnicodeScalar(ascii)), Character(try XCTUnwrap(UnicodeScalar(key.code))).lowercased(), name)
            }
        }
    }

    /// Android's `labels == null` branch: no newline → one key per char, code == display.
    func testOrdinaryPopupCharactersRemainOneKeyPerCharacter() {
        let keys = PopupCharacterLayoutPolicy.keys(from: "àáâãäåæ")

        XCTAssertEqual(keys.map(\.code), [224, 225, 226, 227, 228, 229, 230])
        XCTAssertEqual(keys.map(\.label), ["à", "á", "â", "ã", "ä", "å", "æ"])
    }

    /// Android's pairwise form, e.g. digits shown as fullwidth letters.
    func testEncodedPopupAlternativesDecodePairwise() {
        let keys = PopupCharacterLayoutPolicy.keys(from: "123\nＡＢＣ")

        XCTAssertEqual(keys.map(\.code), [49, 50, 51])
        XCTAssertEqual(keys.map(\.label), ["Ａ", "Ｂ", "Ｃ"])
    }

    @MainActor
    func testPopupRootDispatchEntersComposingInsteadOfCommittingText() throws {
        let controller = KeyboardViewController()
        let bar = CandidateBarView(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        controller._testConfigureDeclaredEndkeyPath(
            imkeys: "-=\\[]'", limeendkey: "", composing: "", candidateBar: bar)
        let root = try XCTUnwrap(PopupCharacterLayoutPolicy.keys(from: "-\n儿").first)

        controller._testFirePopupKey(root)

        XCTAssertEqual(controller._testComposing, "-")
    }

    func testHSLayoutsUseLowercaseUnshiftedAndUppercaseShiftedLetterCodesAndLabels() throws {
        try assertLetterKeyCodes(in: "lime_hs", shouldBeUppercase: false)
        try assertLetterKeyCodes(in: "lime_hs_ipad", shouldBeUppercase: false)
        try assertLetterKeyCodes(in: "lime_hs_shift", shouldBeUppercase: true)
        try assertLetterKeyCodes(in: "lime_hs_ipad_shift", shouldBeUppercase: true)
    }

    /// The codes of 華象 use every character key of a standard keyboard but `.
    func testHSLayoutsHaveAKeyForEveryRoot() throws {
        for id in ["lime_hs", "lime_hs_ipad", "lime_hs_ipad_narrow"] {
            let keys = try loadKeyboardLayoutFixture(id).rows.flatMap(\.keys)
            let popups = keys.flatMap { PopupCharacterLayoutPolicy.keys(from: $0.popupCharacters ?? "") }
            let codes = Set(keys.map(\.code) + popups.map(\.code))
            for root in "',-./0123456789;=[\\]abcdefghijklmnopqrstuvwxyz" {
                XCTAssertTrue(codes.contains(Int(root.asciiValue ?? 0)), "\(id): \(root)")
            }
            let quote = try XCTUnwrap(keys.first { $0.code == 39 }, id)
            XCTAssertEqual(quote.label.last, "'", id)
        }
    }

    func testIPadOptionsMenuKeysAreNotTreatedAsDualRowSecondaryGlyphKeys() {
        let keyboardKey = KeyDef(code: LimeKeyCode.done.rawValue,
                                 widthPercent: 8,
                                 icon: "keyboard.chevron.compact.down",
                                 isModifier: true,
                                 longPressCode: LimeKeyCode.keyboardOptionsMenu.rawValue)
        let globeKey = KeyDef(code: LimeKeyCode.globe.rawValue,
                              widthPercent: 8,
                              icon: "globe",
                              isModifier: true,
                              longPressCode: LimeKeyCode.keyboardOptionsMenu.rawValue)
        let dualGlyphKey = KeyDef(code: 49,
                                  label: "!\n1",
                                  widthPercent: 6.6,
                                  longPressCode: 33)

        XCTAssertFalse(KeyboardGesturePolicy.shouldUseDualRowGesture(isPad: true,
                                                                      layoutId: "lime_english_ipad",
                                                                      keyDef: keyboardKey))
        XCTAssertFalse(KeyboardGesturePolicy.shouldUseDualRowGesture(isPad: true,
                                                                      layoutId: "lime_english_ipad",
                                                                      keyDef: globeKey))
        XCTAssertTrue(KeyboardGesturePolicy.shouldUseDualRowGesture(isPad: true,
                                                                    layoutId: "lime_english_ipad",
                                                                    keyDef: dualGlyphKey))
        XCTAssertTrue(KeyboardGesturePolicy.shouldUseDualRowGesture(isPad: true,
                                                                    layoutId: "lime_english_ipad_shift",
                                                                    keyDef: dualGlyphKey))
    }

    func testInlineMenuUsesHorizontalSegmentedRowsOnlyOnIPhoneLandscape() {
        XCTAssertEqual(LayoutMetrics.InlineMenu.segmentedAxis(isPad: false, isLandscape: true), .horizontal)
        XCTAssertEqual(LayoutMetrics.InlineMenu.segmentedAxis(isPad: false, isLandscape: false), .vertical)
        XCTAssertEqual(LayoutMetrics.InlineMenu.segmentedAxis(isPad: true, isLandscape: true), .vertical)
    }

    func testSplitPhoneDualLabelsUseRenderedHalfWidth() {
        XCTAssertTrue(KeyboardView.dualLabelUsesVerticalLayout(
            isLandscape: true, viewWidth: 393, rowWidthFraction: 10.0 / 24.0,
            keyPercent: 10, totalPercent: 50, keyHGap: 3,
            usableHeight: 42, labelLength: 1))
    }

    func testPortraitDualLabelsIgnoreStaleLandscapeWidthAfterRotation() {
        XCTAssertTrue(KeyboardView.dualLabelUsesVerticalLayout(
            isLandscape: false, viewWidth: 956, rowWidthFraction: 1,
            keyPercent: 10, totalPercent: 100, keyHGap: 3,
            usableHeight: 42, labelLength: 1))
    }

    func testShiftedSymbolKeysDoNotShowChineseRootSubLabels() throws {
        let layoutIDs = [
            "lime_phonetic_shift",
            "lime_phonetic_ipad_shift",
            "lime_phonetic_ipad_narrow_shift",
            "lime_ez_shift",
            "lime_ez_ipad_shift",
            "lime_ez_ipad_narrow_shift",
            "lime_et_41_shift",
            "lime_et_41_ipad_shift",
            "lime_et_41_ipad_narrow_shift",
            "lime_dayi_sym_shift",
            "lime_dayi_sym_ipad_shift",
            "lime_dayi_sym_ipad_narrow_shift",
        ]

        for layoutID in layoutIDs {
            let layout = try loadKeyboardLayoutFixture(layoutID)
            for key in layout.rows.flatMap(\.keys)
                where isPunctuationOrSymbolCode(key.code) && containsChineseRootSublabel(key.sublabel) {
                XCTFail("\(layoutID): shifted symbol key \(key.label) should not show root sublabel \(key.sublabel)")
            }
        }
    }

    func testGlobeRoutesToSystemPickerWhileKeyboardKeyRoutesToLimeOptionsMenu() {
        let keyboardKey = KeyDef(code: LimeKeyCode.done.rawValue,
                                 widthPercent: 8,
                                 icon: "keyboard.chevron.compact.down",
                                 isModifier: true,
                                 longPressCode: LimeKeyCode.keyboardOptionsMenu.rawValue)
        let globeKey = KeyDef(code: LimeKeyCode.globe.rawValue,
                              widthPercent: 8,
                              icon: "globe",
                              isModifier: true,
                              longPressCode: LimeKeyCode.keyboardOptionsMenu.rawValue)

        XCTAssertTrue(KeyboardGesturePolicy.shouldUseLimeOptionsMenuGesture(keyDef: keyboardKey))
        XCTAssertFalse(KeyboardGesturePolicy.shouldUseLimeOptionsMenuGesture(keyDef: globeKey))
    }

    // MARK: - Legacy iPhone globe mode (spec: docs/IPHONE_LEGACY_KB.md)

    private func makeKeyboardKey() -> KeyDef {
        KeyDef(code: LimeKeyCode.done.rawValue,
               widthPercent: 14,
               icon: "keyboard.chevron.compact.down",
               isModifier: true,
               longPressCode: LimeKeyCode.keyboardOptionsMenu.rawValue)
    }

    private func makeGlobeKey() -> KeyDef {
        KeyDef(code: LimeKeyCode.globe.rawValue,
               widthPercent: 8,
               icon: "globe",
               isModifier: true,
               longPressCode: LimeKeyCode.keyboardOptionsMenu.rawValue)
    }

    func testStandardModeKeyboardKeyOwnsLimeOptionsMenu() {
        let key = makeKeyboardKey()
        XCTAssertTrue(KeyboardGesturePolicy.shouldUseLimeOptionsMenuGesture(
            keyDef: key, legacyGlobeMode: false))
    }

    func testLegacyModeKeyboardKeyReleasesLimeOptionsMenuToSystemPicker() {
        let key = makeKeyboardKey()
        XCTAssertFalse(KeyboardGesturePolicy.shouldUseLimeOptionsMenuGesture(
            keyDef: key, legacyGlobeMode: true))
    }

    func testStandardModeGlobeKeyNeverGetsLimeOptionsMenu() {
        let key = makeGlobeKey()
        XCTAssertFalse(KeyboardGesturePolicy.shouldUseLimeOptionsMenuGesture(
            keyDef: key, legacyGlobeMode: false))
    }

    func testLegacyModeGlobeKeyStillBypassesLimeOptionsMenu() {
        let key = makeGlobeKey()
        XCTAssertFalse(KeyboardGesturePolicy.shouldUseLimeOptionsMenuGesture(
            keyDef: key, legacyGlobeMode: true))
    }

    func testStandardModeKeyboardKeyDoesNotWireSystemPicker() {
        let key = makeKeyboardKey()
        XCTAssertFalse(KeyboardGesturePolicy.shouldWireSystemPickerOnKeyboardKey(
            keyDef: key, legacyGlobeMode: false, hasInputModeViewController: true))
    }

    func testLegacyModeKeyboardKeyWiresSystemPickerWhenIVCPresent() {
        let key = makeKeyboardKey()
        XCTAssertTrue(KeyboardGesturePolicy.shouldWireSystemPickerOnKeyboardKey(
            keyDef: key, legacyGlobeMode: true, hasInputModeViewController: true))
    }

    func testLegacyModeWithoutIVCDoesNotWireSystemPicker() {
        let key = makeKeyboardKey()
        XCTAssertFalse(KeyboardGesturePolicy.shouldWireSystemPickerOnKeyboardKey(
            keyDef: key, legacyGlobeMode: true, hasInputModeViewController: false))
    }

    func testLegacyModeOnlyAppliesToKeyboardKey_NotShiftOrEnter() {
        let shift = KeyDef(code: LimeKeyCode.shift.rawValue, widthPercent: 14,
                           icon: "shift", isModifier: true)
        let enter = KeyDef(code: LimeKeyCode.enter.rawValue, widthPercent: 14,
                           icon: "return", isModifier: true)
        XCTAssertFalse(KeyboardGesturePolicy.shouldWireSystemPickerOnKeyboardKey(
            keyDef: shift, legacyGlobeMode: true, hasInputModeViewController: true))
        XCTAssertFalse(KeyboardGesturePolicy.shouldWireSystemPickerOnKeyboardKey(
            keyDef: enter, legacyGlobeMode: true, hasInputModeViewController: true))
    }

    func testIconForKeyboardKey_StandardModeReturnsNilSoJSONIconWins() {
        let key = makeKeyboardKey()
        XCTAssertNil(KeyboardGesturePolicy.iconForKeyboardKey(
            keyDef: key, legacyGlobeMode: false))
    }

    func testIconForKeyboardKey_LegacyModeReturnsGlobe() {
        let key = makeKeyboardKey()
        XCTAssertEqual(
            KeyboardGesturePolicy.iconForKeyboardKey(keyDef: key, legacyGlobeMode: true),
            "globe")
    }

    func testIconForKeyboardKey_LegacyModeIgnoresNonKeyboardKey() {
        let shift = KeyDef(code: LimeKeyCode.shift.rawValue, widthPercent: 14,
                           icon: "shift", isModifier: true)
        XCTAssertNil(KeyboardGesturePolicy.iconForKeyboardKey(
            keyDef: shift, legacyGlobeMode: true))
    }

    func testKeyLayoutHasVoiceInputCode() {
        XCTAssertEqual(LimeKeyCode.voiceInput.rawValue, -220)
    }

    func testMomentaryShiftDoesNotResetAfterCharacterWhileShiftKeyIsHeld() {
        XCTAssertFalse(ShiftResetPolicy.shouldResetAfterCharacter(isShiftOn: true,
                                                                  capsLock: false,
                                                                  shiftKeyIsHeld: true))
        XCTAssertTrue(ShiftResetPolicy.shouldResetAfterCharacter(isShiftOn: true,
                                                                 capsLock: false,
                                                                 shiftKeyIsHeld: false))
    }

    func testHeldShiftOnlyResetsOnReleaseAfterItModifiedACharacter() {
        XCTAssertTrue(ShiftResetPolicy.shouldResetAfterShiftRelease(capsLock: false,
                                                                    holdModifiedCharacter: true))
        XCTAssertFalse(ShiftResetPolicy.shouldResetAfterShiftRelease(capsLock: false,
                                                                     holdModifiedCharacter: false))
        XCTAssertFalse(ShiftResetPolicy.shouldResetAfterShiftRelease(capsLock: true,
                                                                     holdModifiedCharacter: true))
    }

    func testShiftPressPolicyIgnoresRepeatedPressDuringSamePhysicalHold() {
        XCTAssertTrue(ShiftPressPolicy.shouldHandleShiftPress(wasShiftKeyHeld: false))
        XCTAssertFalse(ShiftPressPolicy.shouldHandleShiftPress(wasShiftKeyHeld: true))
    }

    func testSingleShiftTapTogglesBetweenShiftedAndUnshiftedOnly() {
        var state = ShiftTapPolicy.nextState(shifted: false, capsLock: false, doubleTap: false)
        XCTAssertTrue(state.shifted)
        XCTAssertFalse(state.capsLock)

        state = ShiftTapPolicy.nextState(shifted: state.shifted, capsLock: state.capsLock, doubleTap: false)
        XCTAssertFalse(state.shifted)
        XCTAssertFalse(state.capsLock)

        state = ShiftTapPolicy.nextState(shifted: state.shifted, capsLock: state.capsLock, doubleTap: false)
        XCTAssertTrue(state.shifted)
        XCTAssertFalse(state.capsLock)
    }

    func testDoubleShiftTapEntersShiftLockAndSingleTapUnlocks() {
        var state = ShiftTapPolicy.nextState(shifted: false, capsLock: false, doubleTap: true)
        XCTAssertTrue(state.shifted)
        XCTAssertTrue(state.capsLock)

        state = ShiftTapPolicy.nextState(shifted: state.shifted, capsLock: state.capsLock, doubleTap: false)
        XCTAssertFalse(state.shifted)
        XCTAssertFalse(state.capsLock)

        state = ShiftTapPolicy.nextState(shifted: true, capsLock: false, doubleTap: true)
        XCTAssertTrue(state.shifted)
        XCTAssertTrue(state.capsLock)
    }

    func testShiftDoubleTapWindowNonShiftCancelsPendingShiftTap() {
        let firstShiftTime: TimeInterval = 1.0
        let afterLetter = ShiftDoubleTapPolicy.lastTapTimeAfterKey(primaryCode: 97,
                                                                   lastShiftTapTime: firstShiftTime)

        XCTAssertFalse(ShiftDoubleTapPolicy.isDoubleTap(lastShiftTapTime: afterLetter,
                                                        now: firstShiftTime + 0.1,
                                                        timeout: 0.3))
    }

    func testShiftDoubleTapWindowShiftKeepsPendingShiftTap() {
        let firstShiftTime: TimeInterval = 1.0
        let afterShift = ShiftDoubleTapPolicy.lastTapTimeAfterKey(primaryCode: LimeKeyCode.shift.rawValue,
                                                                  lastShiftTapTime: firstShiftTime)

        XCTAssertTrue(ShiftDoubleTapPolicy.isDoubleTap(lastShiftTapTime: afterShift,
                                                       now: firstShiftTime + 0.1,
                                                       timeout: 0.3))
    }

    func testShiftHoldTouchPolicyRequiresAnotherActiveTouch() {
        XCTAssertTrue(ShiftHoldTouchPolicy.isShiftStillHeld(activeTouchCount: 2))
        XCTAssertFalse(ShiftHoldTouchPolicy.isShiftStillHeld(activeTouchCount: 1))
        XCTAssertFalse(ShiftHoldTouchPolicy.isShiftStillHeld(activeTouchCount: 0))
    }

    func testShiftHoldTouchPolicyKeepsExistingHoldWhenCharacterTouchReportsOnlyItself() {
        XCTAssertTrue(ShiftHoldTouchPolicy.isShiftStillHeld(activeTouchCount: 1,
                                                           wasShiftAlreadyHeld: true))
        XCTAssertFalse(ShiftHoldTouchPolicy.isShiftStillHeld(activeTouchCount: 1,
                                                            wasShiftAlreadyHeld: false))
        XCTAssertFalse(ShiftHoldTouchPolicy.isShiftStillHeld(activeTouchCount: 0,
                                                            wasShiftAlreadyHeld: true))
    }

    /// Issue #224. Fixtures are the proxy contexts actually observed on iOS 26.5 for
    /// the document "AAAA\nBBBBBBBB\nCCCC" in a native UITextView — the context is
    /// paragraph-limited, so every case below used to stop at the line edge (or, from
    /// a line start, not move at all).
    func testUpDownCaretOffsetsCrossHardLineBoundaries() {
        // Caret 18, end of the last line: before "CCCC", after nil. Up walks back the
        // 4-char column, then the caller's -1 crosses into the line above (13).
        XCTAssertEqual(CaretMovePolicy.lineEdgeOffset(forward: false, before: "CCCC", after: nil), -4)

        // Caret 14, start of a line: the proxy hands back only the preceding newline,
        // so the column is 0 and the crossing is entirely the caller's -1. This is the
        // reporter's dead case — the old `offset > 0` guard made it a no-op.
        XCTAssertEqual(CaretMovePolicy.lineEdgeOffset(forward: false, before: "\n", after: "CCCC"), 0)

        // Caret 13, end of a *middle* line: after is nil even though the document
        // continues, so Down has to step across the newline blind.
        XCTAssertEqual(CaretMovePolicy.lineEdgeOffset(forward: true, before: "BBBBBBBB", after: nil), 0)

        // Caret 14, start of the last line: Down reaches the line end (18) and the
        // caller's +1 is then out of range and dropped — the caret stays at the
        // document end instead of the whole move being cancelled.
        XCTAssertEqual(CaretMovePolicy.lineEdgeOffset(forward: true, before: "\n", after: "CCCC"), 4)

        // Document start / end: no edge distance left, only the caller's ±1, which the
        // host drops as out of range.
        XCTAssertEqual(CaretMovePolicy.lineEdgeOffset(forward: false, before: nil, after: "AAAA"), 0)
        XCTAssertEqual(CaretMovePolicy.lineEdgeOffset(forward: true, before: "CCCC", after: nil), 0)

        // A host that returns more than one line of context must land identically.
        XCTAssertEqual(CaretMovePolicy.lineEdgeOffset(forward: false,
                                                      before: "AAAA\nBBBBBBBB",
                                                      after: "\nCCCC"), -8)
        XCTAssertEqual(CaretMovePolicy.lineEdgeOffset(forward: true,
                                                      before: "AAAA",
                                                      after: "\nBBBBBBBB\nCCCC"), 0)
    }

    func testEnglishAutoCapRecognizesNewlinesQuotesAndAbbreviations() {
        XCTAssertTrue(EnglishKeyboardPolicy.shouldAutoCapitalize(before: "Hello.\n"))
        XCTAssertTrue(EnglishKeyboardPolicy.shouldAutoCapitalize(before: "She said \"Hello.\" "))
        XCTAssertTrue(EnglishKeyboardPolicy.shouldAutoCapitalize(before: "Ready?) "))
        XCTAssertFalse(EnglishKeyboardPolicy.shouldAutoCapitalize(before: "e."))
        XCTAssertFalse(EnglishKeyboardPolicy.shouldAutoCapitalize(before: "Mr. "))
        XCTAssertFalse(EnglishKeyboardPolicy.shouldAutoCapitalize(before: "U.S. "))
    }

    func testEnglishDoubleSpacePeriodOnlyAfterWordLikeContext() {
        XCTAssertTrue(EnglishKeyboardPolicy.shouldInsertPeriodForDoubleSpace(before: "hello "))
        XCTAssertTrue(EnglishKeyboardPolicy.shouldInsertPeriodForDoubleSpace(before: "Go2 "))
        XCTAssertTrue(EnglishKeyboardPolicy.shouldInsertPeriodForDoubleSpace(before: "done) "))
        XCTAssertFalse(EnglishKeyboardPolicy.shouldInsertPeriodForDoubleSpace(before: "hello. "))
        XCTAssertFalse(EnglishKeyboardPolicy.shouldInsertPeriodForDoubleSpace(before: "http://lime-ime.github.io "))
    }

    func testIOSBundlesDoNotDeclareVoiceInputPrivacyUsageDescriptions() throws {
        for plistURL in [
            projectFileURL("LimeKeyboard/Info.plist"),
            projectFileURL("LimeSettings/Info.plist"),
        ] {
            let data = try Data(contentsOf: plistURL)
            let plist = try XCTUnwrap(
                PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            )

            XCTAssertNil(plist["NSMicrophoneUsageDescription"],
                         "\(plistURL.lastPathComponent) should not request microphone privacy usage")
            XCTAssertNil(plist["NSSpeechRecognitionUsageDescription"],
                         "\(plistURL.lastPathComponent) should not request speech-recognition privacy usage")
        }
    }

    func testKeyboardControllerAdvertisesInputClickFeedbackToUIKit() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"),
                                encoding: .utf8)

        XCTAssertTrue(source.contains("final class KeyboardViewController: UIInputViewController, UIInputViewAudioFeedback"))
        XCTAssertTrue(source.contains("var enableInputClicksWhenVisible: Bool { true }"))
    }

    func testKeyboardWindowTouchDelayIsDisabled() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"),
                                encoding: .utf8)

        XCTAssertTrue(source.contains("private func disableKeyboardWindowTouchDelay()"))
        XCTAssertTrue(source.contains("$0.delaysTouchesBegan = false"))
        XCTAssertTrue(source.contains("disableKeyboardWindowTouchDelay()"))
    }

    func testKeyPreviewIsPersistentAndHiddenInsteadOfRebuiltPerKeypress() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"),
                                encoding: .utf8)

        XCTAssertTrue(source.contains("private var keyPreviewView: UIView?"))
        XCTAssertFalse(source.contains("private weak var keyPreviewView: UIView?"))
        XCTAssertTrue(source.contains("private var keyPreviewShapeLayer: CAShapeLayer?"))
        XCTAssertTrue(source.contains("private var keyPreviewSingleLabel: UILabel?"))
        XCTAssertTrue(source.contains("private var keyPreviewDualStack: UIStackView?"))
        XCTAssertTrue(source.contains("private func ensureKeyPreviewView() -> UIView"))
        XCTAssertTrue(source.contains("private func hideKeyPreview(animated: Bool)"))
        XCTAssertTrue(source.contains("private func teardownKeyPreview()"))

        let showRange = try XCTUnwrap(source.range(
            of: #"func keyboardView\(_ view: KeyboardView, showPreviewFor keyDef: KeyDef, keyRect: CGRect\) \{[\s\S]*?\n    \}\n\n    func keyboardView\(_ view: KeyboardView, didMoveCaretBy"#,
            options: .regularExpression
        ))
        let showSource = String(source[showRange])
        XCTAssertFalse(showSource.contains("removeFromSuperview()"))
        XCTAssertTrue(showSource.contains("ensureKeyPreviewView()"))

        let dismissRange = try XCTUnwrap(source.range(
            of: #"func keyboardViewDismissPreview\(_ view: KeyboardView\) \{[\s\S]*?\n    \}"#,
            options: .regularExpression
        ))
        let dismissSource = String(source[dismissRange])
        XCTAssertFalse(dismissSource.contains("removeFromSuperview()"))
        XCTAssertTrue(dismissSource.contains("hideKeyPreview(animated: true)"))
    }

    func testKeyboardSoundFeedbackBypassesSystemInputClickToggle() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardView.swift"),
                                encoding: .utf8)

        XCTAssertTrue(source.contains("import AudioToolbox"))
        XCTAssertTrue(source.contains("private func playKeyClickSound()"))
        XCTAssertTrue(source.contains("AudioServicesPlaySystemSound"))
        XCTAssertFalse(source.contains("UIDevice.current.playInputClick()"))
    }

    func testKeypressSoundVolumePreferenceMirrorsAndroidOptionsOnIOS() throws {
        let settings = try String(contentsOf: projectFileURL("LimeSettings/Views/PreferencesTabView.swift"),
                                  encoding: .utf8)
        let controller = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"),
                                    encoding: .utf8)
        let keyboard = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardView.swift"),
                                  encoding: .utf8)

        XCTAssertTrue(settings.contains("@AppStorage(\"keypress_sound_volume\""))
        XCTAssertTrue(settings.contains("Picker(\"打字音量\", selection: $keypressSoundVolume)"))
        XCTAssertTrue(settings.contains(".disabled(!soundOnKeypress)"))
        XCTAssertTrue(controller.contains("keypressSoundVolume"))
        XCTAssertTrue(controller.contains("d?.string(forKey: \"keypress_sound_volume\") ?? \"-1\""))
        XCTAssertTrue(keyboard.contains("var keypressSoundVolume: String = \"-1\""))
        XCTAssertTrue(keyboard.contains("AVAudioPlayer"))
    }

    func testCustomKeyClickVolumeParsingAndGeneratedSoundData() throws {
        XCTAssertNil(KeyboardView.customKeyClickVolume(from: "-1"))
        XCTAssertNil(KeyboardView.customKeyClickVolume(from: "bad"))
        XCTAssertEqual(try XCTUnwrap(KeyboardView.customKeyClickVolume(from: "0.10")),
                       Float(0.10),
                       accuracy: Float(0.001))
        XCTAssertEqual(try XCTUnwrap(KeyboardView.customKeyClickVolume(from: "1.00")),
                       Float(1.00),
                       accuracy: Float(0.001))

        let data = KeyboardView.makeKeyClickWavData()
        XCTAssertEqual(String(data: data.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertGreaterThan(data.count, 44)
        XCTAssertNotNil(try AVAudioPlayer(data: data))
    }

    func testCandidateChevronExpansionAllowsEnglishSuggestionsWithoutComposingBuffer() {
        XCTAssertTrue(CandidateExpansionPolicy.shouldExpand(
            hasCandidatesShown: true,
            composing: "",
            hasChineseSymbolCandidatesShown: false
        ))
    }

    func testCandidateChevronExpansionStillRequiresVisibleCandidates() {
        XCTAssertFalse(CandidateExpansionPolicy.shouldExpand(
            hasCandidatesShown: false,
            composing: "",
            hasChineseSymbolCandidatesShown: false
        ))
    }

    func testEmojiPanelPaginatorKeepsCategoryCompactAndColumnPacked() {
        let category = (0..<75).map { index in
            Mapping(id: index, code: "", word: "e\(index)",
                    score: 0, baseScore: 0,
                    recordType: Mapping.RecordType.emoji)
        }

        let result = EmojiPanelPaginator.displayPages(sourcePages: [[], category],
                                                      cellsPerPage: 28,
                                                      rowsPerPage: 4,
                                                      categoryButtonCount: 3)

        XCTAssertEqual(result.pages.map { $0.map(\.word) }, [
            [],
            Array(0..<75).map { "e\($0)" },
        ])
        XCTAssertEqual(result.categoryStartDisplayPageIndexes, [0, 0, 1])
        XCTAssertEqual(result.sourcePageIndexes, [0, 1])
        XCTAssertEqual(result.columnCounts, [7, 19])
        XCTAssertEqual(EmojiPanelScrollLayout.cellPosition(index: 5, rows: 4).column, 1)
        XCTAssertEqual(EmojiPanelScrollLayout.cellPosition(index: 5, rows: 4).row, 1)
    }

    func testEmojiRecentSeedQueueKeepsFallbackBehindRealRecent() {
        let recent = ["🎯", "😀"].map { emojiMapping($0) }
        let fallback = ["😀", "😂", "😍"].map { emojiMapping($0) }

        let merged = EmojiRecentSeedQueue.merged(recent: recent,
                                                 fallback: fallback,
                                                 limit: 4)

        XCTAssertEqual(merged.map(\.word), ["🎯", "😀", "😂", "😍"])
    }

    func testEmojiRecentSeedQueueLetsRealRecentKickOutFallbackByLimit() {
        let recent = ["1", "2", "3"].map { emojiMapping($0) }
        let fallback = ["4", "5", "6"].map { emojiMapping($0) }

        let merged = EmojiRecentSeedQueue.merged(recent: recent,
                                                 fallback: fallback,
                                                 limit: 4)

        XCTAssertEqual(merged.map(\.word), ["1", "2", "3", "4"])
    }

    func testEmojiPanelScrollLayoutKeepsContentCoordinatesStableWhileScrolling() {
        let contentFrame = EmojiPanelScrollLayout.contentFrame(viewportWidth: 390,
                                                               contentWidth: 1400,
                                                               contentHeight: 180)
        let firstCellX = EmojiPanelScrollLayout.cellX(pageOffsetX: 390,
                                                      column: 0,
                                                      cellWidth: 52,
                                                      horizontalInset: 12)
        let laterCellX = EmojiPanelScrollLayout.cellX(pageOffsetX: 390,
                                                      column: 3,
                                                      cellWidth: 52,
                                                      horizontalInset: 12)

        XCTAssertEqual(contentFrame.origin.x, 0)
        XCTAssertEqual(contentFrame.width, 1400)
        XCTAssertEqual(firstCellX, 402)
        XCTAssertEqual(laterCellX, 558)
    }

    func testEmojiPanelSourceReturnKeyTitlesMatchSourceKeyboard() {
        XCTAssertEqual(EmojiPanelSource.english.returnKeyTitle, "ABC")
        XCTAssertEqual(EmojiPanelSource.chineseIM.returnKeyTitle, "中")
    }

    func testEmojiPanelSourceCapturesCurrentLanguageMode() {
        XCTAssertEqual(EmojiPanelSource.source(isEnglishOnly: true), .english)
        XCTAssertEqual(EmojiPanelSource.source(isEnglishOnly: false), .chineseIM)
    }

    func testDatabaseSetupAppliesResolvedInitialIMLayoutWithoutSavedKeyboardList() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        XCTAssertTrue(source.contains("private func applyResolvedActiveIMLayout()"),
                      "setupDatabase fallback path must apply the resolved first IM layout after async DB setup")
        XCTAssertTrue(source.contains("self.applyResolvedActiveIMLayout()"))
        // §1.7 Rule 2: setupDatabase reconciles via reconciledActiveIM — a missing/absent
        // active IM falls back to the first available (resolvedIM).
        XCTAssertTrue(source.contains("Self.reconciledActiveIM("),
                      "setupDatabase reconciles the active IM (keep survivor, else first available)")
        XCTAssertTrue(source.contains("firstAvailable: resolvedIM"),
                      "the fallback (removed/absent active IM) resolves to the first available IM")
        XCTAssertTrue(source.contains("let requestedIM = self.didCompleteInitialSetup\n                ? self.activeIM\n                : hotActiveIM()"),
                      "cold-start setup must restore keyboard-owned active_im, even when opening in English mode")
        XCTAssertTrue(source.contains("self.activeIM      = survivingIM"))
        XCTAssertTrue(source.contains("self.activeIMIndex = resolved.firstIndex"))
    }

    func testCandidateBarChromeUsesSystemAppearanceOnly() {
        XCTAssertTrue(CandidateBarSystemChrome.usesLightForeground(systemUserInterfaceStyle: .dark))
        XCTAssertFalse(CandidateBarSystemChrome.usesLightForeground(systemUserInterfaceStyle: .light))
        XCTAssertFalse(CandidateBarSystemChrome.usesLightForeground(systemUserInterfaceStyle: .unspecified))
    }

    // The bar shows the system backdrop. In dark mode over a white page it was #383838 on iOS 27.2 and
    // #696969 on iOS 18.1. The pill tells what Space writes, so it must stand out from both.
    func testSelectedCandidatePillIsVisibleOnDarkBackdropInEveryTheme() throws {
        let backdrops = [0x38, 0x69].map { UIColor(white: CGFloat($0) / 255, alpha: 1) }
        for theme in 0..<KeyboardPalette.palettes.count {
            let pill = try selectedPill(theme: theme, style: .dark)
            for backdrop in backdrops {
                XCTAssertGreaterThanOrEqual(contrast(pill.color, backdrop), 1.5,
                                            "theme \(theme): the pill must be visible on \(backdrop)")
            }
        }
    }

    // The bar has white text in dark mode, but the pills of the coloured themes stay light, so their text is black: 4.5.
    // Light and Dark keep white text on the grey pill, which is 3.3. The candidates are large text, and for large text
    // the WCAG asks for 3.0. That choice is intended.
    func testTextOnSelectedCandidatePillIsReadableInEveryTheme() throws {
        for theme in 0..<KeyboardPalette.palettes.count {
            for style in [UIUserInterfaceStyle.light, .dark] {
                for index in 0...1 {   // The typed keys, then a character.
                    let pill = try selectedPill(theme: theme, style: style, index: index)
                    let least: CGFloat = theme <= 1 && style == .dark ? 3.0 : 4.5
                    XCTAssertGreaterThanOrEqual(contrast(pill.text, pill.color), least,
                                                "theme \(theme), style \(style.rawValue), candidate \(index)")
                }
            }
        }
    }

    func testSelectedCandidatePillStaysWhiteInLightMode() throws {
        for theme in 0...1 {
            let pill = try selectedPill(theme: theme, style: .light)
            XCTAssertEqual(contrast(pill.color, .white), 1, accuracy: 0.001, "theme \(theme)")
        }
    }

    private func selectedPill(theme: Int, style: UIUserInterfaceStyle, index: Int = 1) throws -> (color: UIColor, text: UIColor) {
        let bar = CandidateBarView(frame: CGRect(x: 0, y: 0, width: 390, height: 48))
        bar.systemUserInterfaceStyle = style
        bar.theme = theme
        bar.setCandidates([
            Mapping(id: 0, code: "ab", word: "ab", score: 0, baseScore: 0,
                    recordType: Mapping.RecordType.composingCode),
            Mapping(id: 1, code: "ab", word: "明", score: 0, baseScore: 0),
        ], selectedIndex: index)
        let button = try XCTUnwrap(candidateButtons(in: bar).first { $0.tag == index })
        let traits = UITraitCollection(userInterfaceStyle: style)
        return (try XCTUnwrap(button.pillView.backgroundColor).resolvedColor(with: traits),
                try XCTUnwrap(button.titleColor(for: .normal)).resolvedColor(with: traits))
    }

    /// Long typed keys leave the bar to the first candidate. Short ones, selected ones and lone ones keep their width.
    func testLongTypedKeysTakeAThirdOfTheBar() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 48)), bar = CandidateBarView(frame: window.bounds)
        window.addSubview(bar)
        window.isHidden = false
        defer { window.isHidden = true }
        func show(_ keys: String, _ words: [String], selected: Int) throws -> (keys: CandidateButton, scroll: UIScrollView, word: CandidateButton?) {
            bar.setCandidates([Mapping(id: 0, code: keys, word: keys, score: 0, baseScore: 0, recordType: Mapping.RecordType.composingCode)]
                              + words.map { Mapping(id: 0, code: keys, word: $0, score: 0, baseScore: 0) }, selectedIndex: selected)
            bar.layoutIfNeeded()
            let cells = candidateButtons(in: bar), first = try XCTUnwrap(cells.first { $0.tag == 0 })
            var parent = first.superview
            while let view = parent, !(view is UIScrollView) { parent = view.superview }
            return (first, try XCTUnwrap(parent as? UIScrollView), cells.first { $0.tag == 1 })
        }
        let sentence = "今天天氣很好", keys = "rupwu0wu0fu4cp3cl3"
        for _ in 0..<2 { // The cells are used again.
            let long = try show(keys, [sentence, "今天"], selected: 1)
            XCTAssertEqual(long.keys.frame.width, long.scroll.bounds.width / 3, accuracy: 1)
            XCTAssertEqual(long.keys.titleLabel?.lineBreakMode, .byTruncatingHead)
            let word = try XCTUnwrap(long.word)
            XCTAssertLessThanOrEqual(word.convert(word.bounds, to: long.scroll).maxX, long.scroll.bounds.width, "the sentence is complete")
            for (typed, words, selected) in [("su3", ["你"], 1), (keys, [sentence], 0), (keys, [], 0)] {
                let cell = try show(typed, words, selected: selected).keys
                XCTAssertEqual(cell.frame.width, max(cell.intrinsicContentSize.width, try XCTUnwrap(cell.minWidthConstraint).constant), accuracy: 1, typed)
            }
        }
    }

    /// WCAG contrast ratio of two opaque colours.
    private func contrast(_ a: UIColor, _ b: UIColor) -> CGFloat {
        func luminance(_ color: UIColor) -> CGFloat {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            func linear(_ c: CGFloat) -> CGFloat {
                c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
        let first = luminance(a), second = luminance(b)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    // feat#N01: the candidate-bar dismiss (✕) button is 1.5× the former half-chevron tap
    // target — wider hit area only; height/color/corner style unchanged.
    func testDismissButtonWidthIs1_5xHalfChevron() {
        XCTAssertEqual(LayoutMetrics.CandidateBar.Chevron.dismissButtonWidth(isPad: false), 30, accuracy: 0.001)
        XCTAssertEqual(LayoutMetrics.CandidateBar.Chevron.dismissButtonWidth(isPad: true), 39, accuracy: 0.001)
        XCTAssertEqual(LayoutMetrics.CandidateBar.Chevron.dismissButtonWidth(isPad: false),
                       LayoutMetrics.CandidateBar.Chevron.buttonWidth(isPad: false) / 2 * 1.5, accuracy: 0.001)
    }

    // #139: pure-number fields (.numberPad/.decimalPad) route to the strict, mode-key-free
    // `phone_number` keypad (matching Android), while `.asciiCapableNumberPad` keeps `symbols1`
    // so its EN/中 keys can still reach the letter layouts. (Aligns iOS routing with Android;
    // not observable on iOS because iOS system-replaces numeric fields.)
    func testNumberFieldRoutingSplitsPureNumberFromAsciiCapable() {
        func layout(_ kt: UIKeyboardType) -> String {
            KeyboardViewController.layoutIdForCurrentInputField(
                keyboardType: kt,
                isEnglishOnly: true,
                hasActivatedIMs: true,
                englishLayout: "lime_english",
                resolvedActiveLayoutId: "lime_phonetic")
        }
        XCTAssertEqual(layout(.phonePad), "phone_number")
        XCTAssertEqual(layout(.numberPad), "phone_number")
        XCTAssertEqual(layout(.decimalPad), "phone_number")
        XCTAssertEqual(layout(.asciiCapableNumberPad), "symbols1")
    }

    func testExpandedCandidateViewUsesCandidateBarSystemChrome() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        XCTAssertTrue(source.contains("let adaptedCandiText = CandidateBarSystemChrome.labelColor(systemUserInterfaceStyle: systemStyle)"))
        XCTAssertTrue(source.contains("expandedCollapseButton?.tintColor = adaptedCandiText"))
        XCTAssertTrue(source.contains("expandedDismissButton?.tintColor = adaptedCandiText"))
        XCTAssertTrue(source.contains("dismissBtn.tintColor = adaptedCandiText"))
        XCTAssertTrue(source.contains("systemUserInterfaceStyle: candidateBar.systemUserInterfaceStyle"))
        XCTAssertTrue(source.contains("expandedCollapseButton?.tintColor = chromeText"))
        XCTAssertTrue(source.contains("expandedDismissButton?.tintColor = chromeText"))
        XCTAssertTrue(source.contains("expandedComposingLabel?.textColor = adaptedCandiText.withAlphaComponent(LayoutMetrics.ComposingPopup.textAlpha)"))
        XCTAssertTrue(source.contains("btn.setTitleColor("))
        XCTAssertTrue(source.contains(": adaptedCandiText,"))
        XCTAssertTrue(source.contains("? LayoutMetrics.CandidateBar.pillText(theme: t, barText: adaptedCandiText)"))
        XCTAssertFalse(source.contains("adaptedCandiText = pal.candiText"))
    }

    func testEmojiSearchEmptyQueryKeepsDedupeFallbackCandidates() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        XCTAssertTrue(source.contains("showEmojiSearchCandidates(loadEmojiSearchFallbackItems())"))
        XCTAssertTrue(source.contains("self.hasEmptyEmojiSearchText"))
        XCTAssertTrue(source.contains("guard seen.insert(word).inserted else { return nil }"))
        XCTAssertTrue(source.contains("showEmojiSearchCandidates(loadEmojiSearchFallbackItems())"))
    }

    func testSpacePickerIMSwitchExitsEnglishOnlyModeBeforeLoadingChineseLayout() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let functionRange = try XCTUnwrap(source.range(of: #"private func switchIM\(toIndex i: Int\) \{[\s\S]*?\n    \}"#,
                                                       options: .regularExpression))
        let function = String(source[functionRange])

        let modeRange = try XCTUnwrap(function.range(of: "mEnglishOnly = false"))
        let layoutRange = try XCTUnwrap(function.range(of: "loadChineseLayout(preferred: resolvedLayoutId(for: activeIM))"))

        XCTAssertLessThan(modeRange.lowerBound, layoutRange.lowerBound)
    }

    func testEmojiSearchKeepsTemporaryLanguageModeAndRestoresSourceLayout() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        XCTAssertTrue(source.contains("private var emojiSearchEnglishOnly = false"))
        XCTAssertTrue(source.contains("private var emojiSearchSourceLayout: LimeKeyLayout?"))
        XCTAssertFalse(source.contains("private var emojiSearchLockedKeysHeight"))
        XCTAssertTrue(source.contains("emojiSearchEnglishOnly = emojiPanelSource == .english"))
        XCTAssertTrue(source.contains("setEmojiSearchKeyboard(toEnglish: emojiSearchEnglishOnly)"))
        XCTAssertTrue(source.contains("if let sourceLayout = emojiSearchSourceLayout"))
        XCTAssertTrue(source.contains("currentLayout = sourceLayout"))
        XCTAssertTrue(source.contains("mEnglishOnly = emojiPanelSource == .english"))
        XCTAssertTrue(source.contains("mEnglishOnly = toEnglish"))
        XCTAssertTrue(source.contains("candidateBar.setComposingStripReserved(true)"))
        XCTAssertFalse(source.contains("candidateBar.setComposingStripReserved(!toEnglish)"))
        XCTAssertTrue(source.contains("private var activeCandidateBarHeight: CGFloat"))
        XCTAssertTrue(source.contains("candidateBarHeight"))
        XCTAssertTrue(source.contains("private var emojiSearchHeaderHeight: CGFloat"))
        XCTAssertTrue(source.contains("return EmojiPanelView.searchHeaderHeight"))
        XCTAssertTrue(source.contains("private var emojiSearchHeaderView: UIView?"))
        XCTAssertTrue(source.contains("private var emojiSearchField: UISearchTextField?"))
        XCTAssertTrue(source.contains("field.heightAnchor.constraint(equalToConstant: EmojiPanelView.searchFieldHeight)"))
        XCTAssertTrue(source.contains("header.heightAnchor.constraint(equalToConstant: EmojiPanelView.searchHeaderHeight)"))
        XCTAssertTrue(source.contains("searchField.heightAnchor.constraint(equalToConstant: Self.searchFieldHeight)"))
        XCTAssertTrue(source.contains("private func resetSearchFieldHeight()"))
        XCTAssertTrue(source.contains("searchFieldHeightConstraint?.constant = Self.searchFieldHeight"))
        XCTAssertTrue(source.contains("searchFieldHeightConstraint?.isActive = true"))
        XCTAssertFalse(source.contains("searchFieldSearchBottomConstraint"))
        XCTAssertFalse(source.contains("func setSearchHeaderHeight(_ height: CGFloat)"))
        XCTAssertTrue(source.contains("private func shouldRouteKeyToEmojiSearchField(_ code: Int) -> Bool"))
        XCTAssertTrue(source.contains("if emojiSearchEnglishOnly { return true }"))
        XCTAssertTrue(source.contains("code == LimeKeyCode.delete.rawValue && mComposing.isEmpty"))
        XCTAssertTrue(source.contains("private func appendPickedCandidateToEmojiSearch(_ candidate: Mapping) -> Bool"))
        XCTAssertTrue(source.contains("!candidate.isComposingCodeRecord"))
        XCTAssertTrue(source.contains("appendEmojiSearchText(candidate.word)"))
        XCTAssertTrue(source.contains("private func handleEmojiSearchKey(code: Int) -> Bool"))
        XCTAssertTrue(source.contains("case 1...Int(UInt32.max):"))
        XCTAssertTrue(source.contains("hideEmojiPanel()"))
        XCTAssertTrue(source.contains("if isEmojiSearchMode {"))
        XCTAssertTrue(source.contains("searchEmojiPanel(query: emojiSearchField?.text ?? \"\")"))
        XCTAssertTrue(source.contains("showEmojiSearchCandidates([])"))
    }

    func testApplyHeightDoesNotOverrideKeyboardSizePreference() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"),
                                encoding: .utf8)

        XCTAssertTrue(source.contains("keyboardView?.keySizeScale      = keyboardSize"))
        XCTAssertTrue(source.contains("let keysHeight = keyboardView?.preferredHeight"))
        // #139: height is content-driven — the explicit constraint lives on
        // keyboardView; view height derives from the subview chain. An explicit
        // view.heightAnchor constant made iOS latch stale rotation frames.
        XCTAssertTrue(source.contains("kbView.heightAnchor.constraint(equalToConstant: kbTarget)"))
        XCTAssertFalse(source.contains("view.heightAnchor.constraint(equalToConstant: totalHeight)"))
        // #139: the height constant must never move inside a rotation
        // transaction; it is applied once after the coordinator settles.
        XCTAssertTrue(source.contains("rotationSettling = true"))
        XCTAssertTrue(source.contains("if rotationSettling"))
        XCTAssertTrue(source.contains("self.rotationSettling = false"))
        XCTAssertFalse(source.contains("layoutIsLandscape = size.width > size.height"))
        XCTAssertFalse(source.contains("layoutIsLandscape ??"))
        // #139 switch-in: the attach overshoot must fire at viewDidAppear
        // (mid-attach) targeting kbTarget + delta, and be restored by the
        // rendered-settle gate. Removing it re-breaks in-place keyboard
        // switches (host never told LIME's real frame).
        XCTAssertTrue(source.contains("attachOvershoot = true"))
        XCTAssertTrue(source.contains("if attachOvershoot { kbTarget += Self.attachOvershootDelta }"))
        XCTAssertTrue(source.contains("attachOvershoot = false"))
        XCTAssertFalse(source.contains("applyEffectiveKeySizeScaleForHeight()"))
        XCTAssertFalse(source.contains("private func effectiveKeySizeScaleForHeight()"))
        XCTAssertTrue(source.contains("publishKeyboardHeightToUIKit()"))
        guard let helperStart = source.range(of: "private func publishKeyboardHeightToUIKit()"),
              let helperEnd = source.range(of: "\n    }\n\n    // MARK: - Key Event Dispatch",
                                           range: helperStart.upperBound..<source.endIndex) else {
            return XCTFail("could not isolate publishKeyboardHeightToUIKit")
        }
        let helper = String(source[helperStart.upperBound..<helperEnd.lowerBound])
        XCTAssertTrue(helper.contains("view.setNeedsUpdateConstraints()"))
        XCTAssertTrue(source.contains("if didChangeHeight"))
        XCTAssertFalse(helper.contains("setNeedsLayout()"))
        XCTAssertFalse(helper.contains("layoutIfNeeded()"))
    }

    func testKeyboardPreferredHeightTracksLayoutRowsAndScale() {
        let fourRow = KeyboardView(layout: testLayout(id: "four_row", regularRows: 3))
        let fiveRow = KeyboardView(layout: testLayout(id: "five_row", regularRows: 4))
        let row = LayoutMetrics.KeyboardRow.rowHeight(
            isPadHardware: UIDevice.current.userInterfaceIdiom == .pad,
            isPad: LayoutLoader.hostIsPad,
            isLandscape: false)
        let bottom = LayoutMetrics.KeyboardRow.bottomRowHeight(
            isPadHardware: UIDevice.current.userInterfaceIdiom == .pad,
            isPad: LayoutLoader.hostIsPad,
            isLandscape: false)

        XCTAssertEqual(fourRow.preferredHeight, 3.0 * row + bottom, accuracy: 0.001)
        XCTAssertEqual(fiveRow.preferredHeight, 4.0 * row + bottom, accuracy: 0.001)
        XCTAssertEqual(fiveRow.preferredHeight - fourRow.preferredHeight, row, accuracy: 0.001)

        fiveRow.keySizeScale = 1.2
        XCTAssertEqual(fiveRow.preferredHeight, (4.0 * row + bottom) * 1.2, accuracy: 0.001)

        fiveRow.showArrowKey = 1
        XCTAssertEqual(fiveRow.preferredHeight, (5.0 * row + bottom) * 1.2, accuracy: 0.001)
    }

    func testEmojiCategoryBarKeepsScrollableContentWidth() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        XCTAssertTrue(source.contains("private let categoryScrollView = CandidateScrollView()"))
        XCTAssertTrue(source.contains("categoryScrollView.alwaysBounceHorizontal = true"))
        XCTAssertTrue(source.contains("categoryScrollView.isScrollEnabled = true"))
        XCTAssertTrue(source.contains("categoryScrollView.delaysContentTouches = false"))
        XCTAssertTrue(source.contains("categoryScrollView.canCancelContentTouches = true"))
        XCTAssertTrue(source.contains("categoryScrollView.backgroundColor = LayoutMetrics.TouchTrap.fill"))
        XCTAssertTrue(source.contains("categoryBar.backgroundColor = LayoutMetrics.TouchTrap.fill"))
        XCTAssertTrue(source.contains("private let categoryModeButton = UIButton(type: .system)"))
        XCTAssertTrue(source.contains("categoryScrollView.leadingAnchor.constraint(equalTo: categoryModeButton.trailingAnchor"))
        XCTAssertFalse(source.contains("categoryBar.addArrangedSubview(abc)"))
        XCTAssertTrue(source.contains("var preferredPanelHeight: CGFloat"))
        XCTAssertTrue(source.contains("isEmojiPanelVisible && !isEmojiSearchMode"))
        XCTAssertTrue(source.contains("max(keyboardHeight, emojiPanelView?.preferredPanelHeight ?? keyboardHeight)"))
        XCTAssertTrue(source.contains("button.backgroundColor = LayoutMetrics.TouchTrap.fill"))
        XCTAssertTrue(source.contains("UIColor.label.withAlphaComponent(0.14) : LayoutMetrics.TouchTrap.fill"))
        XCTAssertTrue(source.contains("private var categoryBarWidthConstraint"))
        XCTAssertTrue(source.contains("categoryBarWidthConstraint = categoryBar.widthAnchor.constraint(equalToConstant: 1)"))
        XCTAssertTrue(source.contains("private func updateCategoryBarContentWidth()"))
        XCTAssertTrue(source.contains("let targetWidth = contentWidth"))
        XCTAssertTrue(source.contains("categoryScrollView.contentSize = CGSize(width: targetWidth"))
        XCTAssertTrue(source.contains("categoryScrollView.contentInset.left = centerInset"))
        XCTAssertTrue(source.contains("let wasAtStart = abs(categoryScrollView.contentOffset.x + categoryScrollView.contentInset.left) < 0.5"))
        XCTAssertTrue(source.contains("categoryScrollView.setContentOffset(CGPoint(x: -centerInset, y: 0), animated: false)"))
        XCTAssertTrue(source.contains("private func resetCategoryScrollPosition()"))
        XCTAssertTrue(source.contains("private func resetEmojiScrollPosition()"))
        XCTAssertTrue(source.contains("private func normalModeHorizontalInset(pageWidth: CGFloat,"))
        XCTAssertFalse(source.contains("categoryIconSpacer"))
        XCTAssertFalse(source.contains("let centeredIconStart = max(0, (categoryScrollView.bounds.width - iconsWidth) / 2)"))
    }

    func testPopupKeyboardOutsideTapOverlayUsesTouchTrapFill() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let pattern = #"private func showPopupKeyboard[\s\S]*?\n    \}"#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        let match = try XCTUnwrap(regex.firstMatch(in: source, range: range))
        let method = String(source[Range(match.range, in: source)!])

        XCTAssertTrue(method.contains("overlay.backgroundColor = LayoutMetrics.TouchTrap.fill"))
    }

    func testPopupKeyboardTapHighlightFiresHapticBeforePreview() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let pattern = #"func popupKeyboardView\(_ popup: PopupKeyboardView, didHighlight keyDef: KeyDef\?\) \{[\s\S]*?\n    \}"#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        let match = try XCTUnwrap(regex.firstMatch(in: source, range: range))
        let method = String(source[Range(match.range, in: source)!])

        let hapticRange = try XCTUnwrap(method.range(of: "if keyDef != nil { fireHapticIfEnabled() }"))
        let previewRange = try XCTUnwrap(method.range(of: "showPopupKeyPreview(for: keyDef)"))
        XCTAssertLessThan(hapticRange.lowerBound, previewRange.lowerBound)
    }

    // docs/AUTO_CHINESE_PUNC.md cases c/d/g (T-iOS-1): the candidate-bar dismiss (✕)
    // button hides the auto Chinese-punctuation strip when it is already showing
    // (case d, via cancelComposing() which does NOT re-enter clearSuggestions), and
    // otherwise clears the composition through clearComposing(force: true) so
    // clearSuggestions() can surface the strip (case c = related dismiss, case g =
    // dismiss during active composing — iOS aligned to Android).
    func testCandidateBarDismissSurfacesPunctuationStrip() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let pattern = #"func candidateBarViewDidRequestDismiss[\s\S]*?\n    \}"#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        let match = try XCTUnwrap(regex.firstMatch(in: source, range: range))
        let method = String(source[Range(match.range, in: source)!])

        // case d: strip already showing → hide without rebuilding it
        XCTAssertTrue(method.contains("if hasChineseSymbolCandidatesShown {"))
        XCTAssertTrue(method.contains("cancelComposing()"))
        // cases c + g: otherwise clear composition and let clearSuggestions surface the strip
        XCTAssertTrue(method.contains("clearComposing(force: true)"))
        // must NOT bypass clearSuggestions for the non-strip dismiss (the old case-c/g bug)
        XCTAssertFalse(method.contains("cancelActiveComposingFromCandidateDismiss()"))
    }

    // docs/AUTO_CHINESE_PUNC.md §10.3 case (b) (T-iOS-2): after committing a word
    // with no related phrases, updateRelatedPhrase()'s empty-related branch must
    // restore hasCandidatesShown (which the commit path reset) to true BEFORE it
    // calls clearSuggestions(), so the auto Chinese-punctuation strip can surface.
    func testUpdateRelatedPhraseRestoresHasCandidatesShownForPunctuationStrip() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let pattern = #"func updateRelatedPhrase[\s\S]*?\n    \}"#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        let match = try XCTUnwrap(regex.firstMatch(in: source, range: range))
        let method = String(source[Range(match.range, in: source)!])

        // the empty-related branch exists
        XCTAssertTrue(method.contains("if related.isEmpty {"))
        // and it restores hasCandidatesShown before handing off to clearSuggestions
        let branchRange = try XCTUnwrap(method.range(of: "if related.isEmpty {"))
        let branch = String(method[branchRange.lowerBound...])
        let restoreRange = try XCTUnwrap(branch.range(of: "self.hasCandidatesShown = true"))
        let clearRange = try XCTUnwrap(branch.range(of: "self.clearSuggestions()"))
        XCTAssertLessThan(restoreRange.lowerBound, clearRange.lowerBound,
                          "case (b): hasCandidatesShown must be restored before clearSuggestions()")
    }

    func testRawCodeCommitRequestsRelatedPhrasesLikeAndroid() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        let selectionPattern = #"func pickCandidateManually[\s\S]*?\n    \}"#
        let selectionRegex = try NSRegularExpression(pattern: selectionPattern)
        let sourceRange = NSRange(source.startIndex..<source.endIndex, in: source)
        let selectionMatch = try XCTUnwrap(selectionRegex.firstMatch(in: source, range: sourceRange))
        let selection = String(source[Range(selectionMatch.range, in: source)!])
        XCTAssertFalse(selection.contains("wasComposingCodeCommit"))
        XCTAssertTrue(selection.contains("commitTyped()"))
        XCTAssertTrue(selection.contains("updateRelatedPhrase()"))

        let relatedPattern = #"func updateRelatedPhrase[\s\S]*?\n    \}"#
        let relatedRegex = try NSRegularExpression(pattern: relatedPattern)
        let relatedMatch = try XCTUnwrap(relatedRegex.firstMatch(in: source, range: sourceRange))
        let related = String(source[Range(relatedMatch.range, in: source)!])
        XCTAssertFalse(related.contains("!committed.isComposingCodeRecord"))
        XCTAssertTrue(related.contains("let words = wordsAfter(word, ss)"))
    }

    // docs/AUTO_CHINESE_PUNC.md §10.3 (T-iOS-3): clearSuggestions() is the single
    // strip builder. It must carry the full gate
    // (autoChineseSymbol && !mEnglishOnly && hasCandidatesShown && !hasChineseSymbolCandidatesShown)
    // and build the strip via chinesePunctuationMappings() — cases a/b/c/g all route here.
    func testClearSuggestionsHasAutoChinesePunctuationGate() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let pattern = #"func clearSuggestions[\s\S]*?\n    \}"#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        let match = try XCTUnwrap(regex.firstMatch(in: source, range: range))
        let method = String(source[Range(match.range, in: source)!])

        XCTAssertTrue(method.contains("autoChineseSymbol && !mEnglishOnly && hasCandidatesShown && !hasChineseSymbolCandidatesShown"))
        XCTAssertTrue(method.contains("chinesePunctuationMappings()"))
    }

    // docs/AUTO_CHINESE_PUNC.md §10.3 cases (e)/(f) (T-iOS-4): in handleBackspace(),
    // the Case-4 branch (hasChineseSymbolCandidatesShown) hides the punctuation strip
    // by emptying the bar and must NOT delete a character (case e). The browse-only
    // branch instead dismisses the related bar AND deletes one character (case f).
    func testHandleBackspaceHidesPunctuationStripWithoutDeletingAndDismissesBrowseList() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let pattern = #"func handleBackspace[\s\S]*?\n    \}"#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        let match = try XCTUnwrap(regex.firstMatch(in: source, range: range))
        let method = String(source[Range(match.range, in: source)!])

        // Case 4 (case e): strip showing → hide via empty bar. Bound the slice to the
        // NEXT else-if header so it covers only the Case-4 body (the following English
        // and browse branches legitimately call deleteBackward()).
        let case4Range = try XCTUnwrap(
            method.range(of: "else if hasCandidatesShown && hasChineseSymbolCandidatesShown {"))
        let case5Range = try XCTUnwrap(
            method.range(of: "else if mEnglishOnly && !tempEnglishWord.isEmpty {"))
        let browseRange = try XCTUnwrap(
            method.range(of: "else if isBrowseOnlySuggestionList {"))
        let case4Branch = String(method[case4Range.lowerBound..<case5Range.lowerBound])
        XCTAssertTrue(case4Branch.contains("candidateBar.setCandidates([])"))
        // case e: the strip-hide branch must NOT delete a character
        XCTAssertFalse(case4Branch.contains("deleteBackward()"))

        // case f: browse-only (related) branch dismisses the bar AND deletes one char
        let browseBranch = String(method[browseRange.lowerBound...])
        XCTAssertTrue(browseBranch.contains("dismissBrowseOnlySuggestionBar()"))
        XCTAssertTrue(browseBranch.contains("textDocumentProxy.deleteBackward()"))
    }

    // docs/AUTO_CHINESE_PUNC.md §2 / §4.4 / §10.4 (T-MODE): the strip is Chinese-mode
    // only. clearSuggestions()'s build gate must include !mEnglishOnly so the strip
    // never appears in English-prediction mode even when the pref is ON.
    func testPunctuationStripGatedToChineseMode() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let pattern = #"func clearSuggestions[\s\S]*?\n    \}"#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        let match = try XCTUnwrap(regex.firstMatch(in: source, range: range))
        let method = String(source[Range(match.range, in: source)!])

        XCTAssertTrue(method.contains("!mEnglishOnly"))
        XCTAssertTrue(method.contains("autoChineseSymbol && !mEnglishOnly"))
    }

    // docs/AUTO_CHINESE_PUNC.md §4.4 / §10.4 (T-BROWSE): the punctuation strip (and
    // related/English lists) are browse-only — Space/Enter must insert a literal
    // space/newline rather than commit the first entry. handleEnterOrSpace consults
    // isBrowseOnlySuggestionList to suppress the pick.
    func testBrowseOnlyListsDoNotCommitOnSpaceOrEnter() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let pattern = #"func handleEnterOrSpace[\s\S]*?\n    \}"#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        let match = try XCTUnwrap(regex.firstMatch(in: source, range: range))
        let method = String(source[Range(match.range, in: source)!])

        // it consults the browse-only gate and suppresses the pick for those lists
        XCTAssertTrue(method.contains("let isAssociatedList = isBrowseOnlySuggestionList"))
        XCTAssertTrue(method.contains("if isAssociatedList {\n            shouldPick = false"))
        // browse-only Space/Enter inserts a literal space/newline rather than committing
        XCTAssertTrue(method.contains("textDocumentProxy.insertText(isEnter ? \"\\n\" : \" \")"))
    }

    // docs/AUTO_CHINESE_PUNC.md §3 / T-SET: the iOS strip must emit the canonical
    // punctuation set — same symbols, same order as Android ChineseSymbol.chineseSymbols
    // — so both platforms show an identical strip. (Android side: the matching
    // LIMEServiceTest T-SET asserts getChineseSymoblList() returns this exact list.)
    func testChinesePunctuationStripMatchesCanonicalAndroidSet() throws {
        let sourceURL = projectFileURL("LimeKeyboard/KeyboardViewController.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let pattern = #"static func chinesePunctuationMappings[\s\S]*?\n    \}"#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        let match = try XCTUnwrap(regex.firstMatch(in: source, range: range))
        let method = String(source[Range(match.range, in: source)!])

        // Canonical ordered set (mirrors Android ChineseSymbol.chineseSymbols).
        let canonical = ["，", "。", "、", "？", "！", "：", "；",
                         "（", "）", "「", "」", "『", "』", "【", "】",
                         "／", "＼", "－", "＿", "＊", "＆", "︿",
                         "％", "＄", "＃", "＠", "～",
                         "｛", "｝", "［", "］", "＜", "＞", "＋", "｜", "‵", "＂"]
        // each canonical symbol present, and in this exact order
        var cursor = method.startIndex
        for s in canonical {
            guard let r = method.range(of: "\"\(s)\"", range: cursor..<method.endIndex) else {
                XCTFail("canonical symbol \(s) missing or out of order in the iOS strip")
                return
            }
            cursor = r.upperBound
        }
        // the old iOS-only symbols must be gone (strip unified to the Android set)
        for s in ["〔", "〕", "《", "》", "〈", "〉", "…", "·", "※"] {
            XCTAssertFalse(method.contains("\"\(s)\""), "removed iOS-only symbol \(s) still present")
        }
    }

    func testCandidateBarIdleToolVisibilityIsDelayedAndSuppressible() throws {
        let sourceURL = projectFileURL("LimeKeyboard/CandidateBarView.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        XCTAssertTrue(source.contains("idleToolsRevealDelay: TimeInterval = 0.12"))
        XCTAssertTrue(source.contains("idleToolsSuppressed"))
        XCTAssertTrue(source.contains("scheduleIdleToolsReveal()"))
        XCTAssertTrue(source.contains("return !hasCandidates && idleRevealReady && !idleToolsSuppressed && allowTool"))
        XCTAssertTrue(source.contains("shouldShowActiveChrome"))
        XCTAssertTrue(source.contains("return hasCandidates || (!showIdleTools && !idleRevealReady)"))
    }

    func testLegacyCandidateBarOptionsHideWhenCandidatesShowExpandChevron() throws {
        let sourceURL = projectFileURL("LimeKeyboard/CandidateBarView.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        XCTAssertTrue(source.contains("shouldShowOptionsButton("))
        XCTAssertTrue(source.contains("optionsButton.isHidden = !CandidateBarView.shouldShowOptionsButton("))
        XCTAssertTrue(source.contains("if legacyGlobeMode {\n            return !hasCandidates\n        }"))
        XCTAssertTrue(source.contains("optionsButton.isHidden = !candidates.isEmpty"))
        XCTAssertFalse(source.contains("if legacyGlobeMode {\n            optionsButton.isHidden = false\n        }"))
    }

    func testIMDetailShareButtonUsesConstrainedLayoutTrailingSlot() throws {
        let sourceURL = projectFileURL("LimeSettings/Views/IMDetailView.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let layoutSource = try String(
            contentsOf: projectFileURL("LimeSettings/LimeSettingsView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(source.contains(".constrainedDetailLayout(displayName) {"))
        XCTAssertFalse(source.contains("ToolbarItem(placement: .navigationBarTrailing)"))
        XCTAssertTrue(source.contains("showSharePicker = true"))
        XCTAssertTrue(source.contains("square.and.arrow.up"))
        XCTAssertTrue(source.contains(".font(.title2.weight(.semibold))"))
        XCTAssertTrue(source.contains(".frame(width: SettingsMetrics.detailToolbarButtonSize,"))
        XCTAssertTrue(source.contains("height: SettingsMetrics.detailToolbarButtonSize)"))
        XCTAssertTrue(layoutSource.contains("private let titleSectionHeight: CGFloat = SettingsMetrics.titleSectionHeight"))
        XCTAssertTrue(layoutSource.contains("HStack(alignment: .center, spacing: 12)"))
        XCTAssertTrue(layoutSource.contains(".frame(height: titleSectionHeight)"))
    }

    func testIMDetailViewShowsEditableLimeEndkeyField() throws {
        let sourceURL = projectFileURL("LimeSettings/Views/IMDetailView.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        XCTAssertTrue(source.contains("case endkey"))
        XCTAssertTrue(source.contains("case .endkey: return \"結束鍵\""))
        XCTAssertTrue(source.contains("case .endkey: return \"編輯結束鍵\""))
        XCTAssertTrue(source.contains("case .endkey: return \"limeendkey\""))
        XCTAssertTrue(source.contains("server.getImConfig(im.tableNick, \"limeendkey\")"))
        XCTAssertTrue(source.contains("beginMetadataEdit(.endkey)"))
        XCTAssertTrue(source.contains("editableMetadataRow(label: \"結束鍵\", value: displayEndkey)"))
    }

    func testLimeEndkeyPolicyMatchesAndroidTriggerRules() {
        XCTAssertTrue(LimeEndkeyPolicy.isCommitKey(
            primaryCode: Int(UnicodeScalar(",").value),
            endkey: ".,",
            englishOnly: false
        ))
        XCTAssertFalse(LimeEndkeyPolicy.isCommitKey(
            primaryCode: Int(UnicodeScalar(",").value),
            endkey: ".,",
            englishOnly: true
        ))
        XCTAssertFalse(LimeEndkeyPolicy.isCommitKey(
            primaryCode: Int(UnicodeScalar(",").value),
            endkey: "",
            englishOnly: false
        ))

        XCTAssertTrue(LimeEndkeyPolicy.isKeyInImkeys(
            primaryCode: Int(UnicodeScalar("A").value),
            imkeys: "abc"
        ))
        XCTAssertFalse(LimeEndkeyPolicy.isKeyInImkeys(
            primaryCode: Int(UnicodeScalar(",").value),
            imkeys: "abc"
        ))
    }

    // #96: general exact-match highlight rule. When the candidate after the composing echo
    // has the same code as the echo (the typed code), it is an exact match and must be
    // highlighted -- including an auto-inserted full-width punctuation candidate whose code
    // equals the typed ',' / '.'. This is NOT a punctuation-specific rule; it is driven only
    // by code equality. Locks the fix so future refactors do not re-introduce the drift.
    func testDefaultHighlightedCandidateHighlightsExactMatchAfterComposingEcho() {
        let composing = Mapping(id: 0, code: ".", word: ".", score: 0, baseScore: 0,
                                recordType: Mapping.RecordType.composingCode)
        let punctuation = Mapping(id: 1, code: ".", word: "。", score: 0, baseScore: 0,
                                  recordType: Mapping.RecordType.chinesePunctuation)

        XCTAssertEqual(CandidateSelectionPolicy.defaultHighlightedCandidateIndex([composing, punctuation]), 1)
    }

    // MARK: - Issue 235: what Space, Enter, a symbol key and the end key write

    /// Issue 235: the mark of the search server decides, also for the end key.
    func testMarkedTypedKeysAreTheDefaultForEveryKey() {
        var typed = Mapping(id: 0, code: "12345", word: "12345", score: 0, baseScore: 0,
                            recordType: Mapping.RecordType.composingCode)
        let partial = Mapping(id: 1, code: "1", word: "一", score: 0, baseScore: 0,
                              recordType: Mapping.RecordType.partialMatchToCode)
        XCTAssertEqual(CandidateSelectionPolicy.defaultHighlightedCandidateIndex([typed, partial]), 1)
        XCTAssertEqual(LimeEndkeyPolicy.commitCandidateIndex([typed, partial]), 1)
        typed.isDefaultChoice = true
        XCTAssertEqual(CandidateSelectionPolicy.defaultHighlightedCandidateIndex([typed, partial]), 0)
        XCTAssertEqual(LimeEndkeyPolicy.commitCandidateIndex([typed, partial]), 0)
    }

    /// The database of LIME 7 after its first start, with a table that LIME ships, and Apple's word list.
    private func shippedTable(_ table: String) throws -> (LimeDB, SearchServer) {
        try XCTSkipUnless(SuppliedDatabase.hasModel, "only for a build with the language model")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: try XCTUnwrap(SuppliedDatabase.url), to: folder.appendingPathComponent("lime.db"))
        let server = DBServer(_testDatabaseDirectory: folder)
        server.importZippedDb(sourceDbFile: RepositoryFiles.url("Database/" + table + ".zip"), tableName: table)
        XCTAssertTrue(try server.runFirstStart())
        let db = try XCTUnwrap(server._datasourceForTesting)
        XCTAssertGreaterThan(db.countRecords(table, nil, nil), 10_000)
        let searchServer = SearchServer(db: db)
        searchServer.initialCache()
        searchServer.setTableName(table)
        searchServer.learnPhrasePref = false
        KeyboardViewController.useAppleWords(UITextChecker(), in: searchServer)
        return (db, searchServer)
    }

    /// Types on a new keyboard and waits for the candidates after every key.
    @MainActor
    private func typeKeys(_ input: String, _ searchServer: SearchServer, smart: Bool, isPassword: Bool = false) -> (KeyboardViewController, TextProxy) {
        searchServer.smartChineseInput = smart
        searchServer.initialCache()
        let controller = KeyboardViewController()
        controller._testConfigureDeclaredEndkeyPath(
            imkeys: "abcdefghijklmnopqrstuvwxyz0123456789;/'-", limeendkey: "=", composing: "",
            candidateBar: CandidateBarView(frame: CGRect(x: 0, y: 0, width: 320, height: 44)),
            predictionOn: true, searchServer: searchServer)
        let field = TextProxy("")
        field.isSecureTextEntry = isPassword
        field.attach(to: controller)
        for key in input.utf8 {
            controller._testDriveKey(Int(key))
            let end = Date() + 60
            while Date() < end, controller._testCandidates.first?.word != controller._testComposing {
                RunLoop.current.run(until: Date() + 0.005)
            }
            XCTAssertEqual(controller._testCandidates.first?.word, controller._testComposing, input)
        }
        return (controller, field)
    }

    /// Input, and what is written with 智慧組詞 on and off. The keys after | stay in the input.
    @MainActor
    private func checkGuess(_ table: String, _ cases: [(String, on: String?, off: String?)], endKey: Bool = true) throws {
        let (_, searchServer) = try shippedTable(table)
        for (input, on, off) in cases {
            for (smart, expected) in [(true, on), (false, off)] {
                guard let expected else { continue }
                let parts = expected.split(separator: "|").map(String.init)
                let name = "\(table) \(input), smart=\(smart)"
                // In 注音 the first space can be a tone, which the LD/QP tests cover.
                for key in table == "phonetic" ? [LimeKeyCode.enter.rawValue] : [LimeKeyCode.space.rawValue, LimeKeyCode.enter.rawValue] {
                    let (controller, field) = typeKeys(input, searchServer, smart: smart)
                    controller._testDriveKey(key)
                    XCTAssertEqual(field.text, parts.joined(), "\(name), key \(key)")
                    XCTAssertEqual(controller._testComposing, parts.count > 1 ? parts[1] : "", "\(name), key \(key)")
                }
                let (symbol, symbolField) = typeKeys(input, searchServer, smart: smart)
                symbol._testDriveKey(63)   // '?'
                XCTAssertEqual(symbolField.text, parts[0] + "?", name)
                guard endKey else { continue }
                let (end, endField) = typeKeys(input, searchServer, smart: smart)
                end._testDriveKey(61)   // '='
                XCTAssertTrue(endField.text.hasPrefix(parts[0]), "\(name), the end key writes \(endField.text)")
            }
        }
    }

    /// The rows that were wrong before.
    @MainActor
    func testTypedKeysAreWrittenWhereTheGuessWasWrong() throws {
        try checkGuess("array10", [("12345", "12345", "12345"), ("0912345678", "0912345678", "0912345678"),
                                   ("2026", "2026", "乙|026"), ("38783", "測", "測")])
        try checkGuess("array", [("abcde", "abcde", "abcde"), ("hello", "hello", "hello"),
                                 ("server", "server", "server")])
        try checkGuess("cj", [("abcde", "abcde", "abcde"), ("server", "server", "server")])
        try checkGuess("scj", [("server", "server", "server")])
        try checkGuess("dayi", [("12345", "12345", "12345"), ("0912345678", "0912345678", "0912345678"), ("hello", "hello", "hello")])
        try checkGuess("ez", [("0912345678", "0912345678", "0912345678")])
        try checkGuess("phonetic", [("hello", "hello", "hello"), ("server", "server", "server")])
    }

    /// Whole codes, issues 50 and 96, and characters in a row. With 智慧組詞 off, only rows of the
    /// table count, as in LIME 6. In 快倉, 人 and 像 have the code o, and 好像 is the more common word.
    @MainActor
    private func checkChinese(endKey: Bool) throws {
        try checkGuess("array10", [("387833", "測", "測"), (",", "，", "，"), (".", "。", "。"), ("21548", "好人", "好|8"),
                                   ("0361986754", "中文字", nil)], endKey: endKey)
        try checkGuess("cj", [("onfvnd", "你好", nil), ("amyoo", "是人", "是|o"), ("irevfno", "台灣人", nil)], endKey: endKey)
        try checkGuess("scj", [("vdo", "好像", nil), ("jjnohegi", "輸入法", nil)], endKey: endKey)
        try checkGuess("array", [("lokjc", "我你", "我|kjc"), ("kq.jfup", "使用者", nil)], endKey: endKey)
        try checkGuess("dayi", [("lga", "好人", "好|a"), ("o1kxmg", "中文字", nil)], endKey: endKey)
        try checkGuess("ez", [("vbo", "好人", "好|o")], endKey: endKey)
        try checkGuess("phonetic", [("su3cl3", "你好", "你|cl3"), ("w96j0bp6", "台灣人", "台|j0bp6"), ("56j4", "植物", "直|j4")],
                       endKey: endKey)
    }

    @MainActor
    func testChineseStaysWhereTheGuessWasRight() throws { try checkChinese(endKey: false) }

    /// The related table has 台灣 136838 and 臺灣 24053 times, so 台灣人 comes first. With 臺 the user still gets 臺灣人.
    @MainActor
    func testTaiwanCanBeWrittenWithTheOtherCharacter() throws {
        let (_, searchServer) = try shippedTable("phonetic")
        let (controller, field) = typeKeys("w96j0bp6", searchServer, smart: true)
        let shown = controller._testCandidates.map(\.word)
        // The phrases come first, then the characters. Up to three emoji come before 臺.
        XCTAssertLessThanOrEqual(shown.firstIndex(of: "臺灣人") ?? .max, 2, "\(shown.prefix(12))")
        XCTAssertLessThanOrEqual(shown.filter { !$0.unicodeScalars.contains { $0.properties.isEmojiPresentation } }.firstIndex(of: "臺") ?? .max, 5, "\(shown.prefix(12))")
        for (word, rest) in [("臺", "j0bp6"), ("灣", "bp6"), ("人", "")] {
            let end = Date() + 5
            while Date() < end, !controller._testCandidates.contains(where: { $0.word == word }) {
                RunLoop.current.run(until: Date() + 0.005)
            }
            controller._testPick(try XCTUnwrap(controller._testCandidates.first { $0.word == word },
                                               "\(controller._testCandidates.prefix(12).map(\.word))"))
            XCTAssertEqual(controller._testComposing, rest)
        }
        XCTAssertEqual(field.text, "臺灣人")
    }

    /// Text that goes directly into the field, or a deleted text, ends the chain of the pairs. Two picks one after the other stay a pair.
    @MainActor
    func testTextBetweenTwoPicksEndsThePair() throws {
        let (_, searchServer) = try shippedTable("phonetic")
        let (controller, field) = typeKeys("su3", searchServer, smart: true)
        func pick(_ word: String, _ keys: String = "") throws {
            for key in keys.utf8 { controller._testDriveKey(Int(key)) }
            let end = Date() + 5
            while Date() < end, !controller._testCandidates.contains(where: { $0.word == word }) { RunLoop.current.run(until: Date() + 0.005) }
            controller._testPick(try XCTUnwrap(controller._testCandidates.first { $0.word == word }, word))
        }
        try pick("你")
        try pick("好", "cl3")
        XCTAssertEqual(searchServer._testScorelist, ["你", "好"])
        controller._testDriveKey(LimeKeyCode.space.rawValue)
        try pick("你", "su3")
        controller._testDriveKey(LimeKeyCode.enter.rawValue)
        try pick("好", "cl3")
        controller._testDriveKey(LimeKeyCode.delete.rawValue)
        try pick("你", "su3")
        controller._testFirePopupKey(KeyDef(code: 0, label: "8"))
        XCTAssertEqual(field.text, "你好 你\n你8")
        XCTAssertEqual(searchServer._testScorelist, ["你", "好", "", "你", "", "好", "", "你", ""])
    }

    /// No table changes, also not later, when the user types in a normal field again. The normal field shows that the check sees a change.
    @MainActor
    func testAPasswordIsNotLearned() throws {
        let (db, searchServer) = try shippedTable("phonetic")
        searchServer.learnPhrasePref = true
        let watcher = try DatabaseQueue(path: db.dbPath())
        // It changes with each write of another connection.
        func version() throws -> Int { try watcher.read { try XCTUnwrap(Int.fetchOne($0, sql: "PRAGMA data_version")) } }
        func finish() {
            let done = expectation(description: "finished")
            searchServer.postFinishInput { done.fulfill() }
            wait(for: [done], timeout: 120)
        }
        /// Separate characters for one input, then two inputs one after the other, then an emoji
        func type(isPassword: Bool) throws {
            let (controller, field) = typeKeys("w96j0bp6", searchServer, smart: true, isPassword: isPassword)
            func pick(_ word: String) throws {
                let end = Date() + 60
                while Date() < end, !controller._testCandidates.contains(where: { $0.word == word }) {
                    RunLoop.current.run(until: Date() + 0.005)
                }
                controller._testPick(try XCTUnwrap(controller._testCandidates.first { $0.word == word }, word))
            }
            for word in ["臺", "灣", "人"] { try pick(word) }
            for key in "su3".utf8 { controller._testDriveKey(Int(key)) }
            try pick("你")
            for key in "cl3".utf8 { controller._testDriveKey(Int(key)) }
            try pick("好")
            controller._testPick(Mapping(id: 0, code: "", word: "😀", score: 0, baseScore: 0, recordType: Mapping.RecordType.emoji))
            XCTAssertEqual(field.text, "臺灣人你好😀")
        }
        finish()
        let before = try version()
        try type(isPassword: true)
        finish()
        XCTAssertEqual(try version(), before)
        searchServer.isPrivate = false // As at the next pick in a normal field
        finish()
        XCTAssertEqual(try version(), before, "nothing waited")
        try type(isPassword: false)
        finish()
        XCTAssertNotEqual(try version(), before)
    }

    /// Holding the bar starts the editing mode. Then × removes a learned phrase, and no tap writes a word.
    @MainActor
    func testTheEditingModeRemovesALearnedPhrase() throws {
        let (_, searchServer) = try shippedTable("phonetic"), learned = expectation(description: "你好天")
        searchServer.remember([("su3", "你"), ("cl3", "好"), ("wu0", "天")].map { LimePhrases.Unit(key: $0.0, character: $0.1) }) {
            XCTAssertTrue($0)
            learned.fulfill()
        }
        wait(for: [learned], timeout: 10)
        searchServer.learnPhrasePref = true
        let (controller, field) = typeKeys("su3cl3wu0", searchServer, smart: true), bar = controller._testCandidateBar
        XCTAssertTrue(controller._testCandidates.contains { $0.word == "你好天" })
        bar.delegate = controller // Only the real view sets it.
        let held = try XCTUnwrap(controller._testCandidates.first { $0.word == "你好天" })
        controller.candidateBarView(bar, didHold: held)
        XCTAssertTrue(bar.isEditing)
        let shown = Date() + 5 // The answer about the held candidate comes from another thread.
        while Date() < shown, !buttons(in: bar).contains(where: \.hasRemoveBadge) { RunLoop.current.run(until: Date() + 0.005) }
        XCTAssertEqual(buttons(in: bar).filter(\.hasRemoveBadge).map { $0.title(for: .normal) }, ["你好天"], "only the held one")
        try XCTUnwrap(buttons(in: bar).first(where: \.hasRemoveBadge)).sendActions(for: .touchUpInside)
        let end = Date() + 5
        while Date() < end, controller._testCandidates.contains(where: { $0.word == "你好天" }) || controller._testCandidates.count < 2 {
            RunLoop.current.run(until: Date() + 0.005)
        }
        XCTAssertFalse(controller._testCandidates.contains { $0.word == "你好天" })
        XCTAssertGreaterThan(controller._testCandidates.count, 1)
        XCTAssertTrue(bar.isEditing, "完成 ends the mode")
        XCTAssertFalse(buttons(in: bar).contains(where: \.hasRemoveBadge))
        XCTAssertEqual(field.text, "su3cl3wu0", "a removal writes nothing")
        // Another candidate works as usual, and the mode ends.
        try XCTUnwrap(buttons(in: bar).first { $0.title(for: .normal) == "你" }).sendActions(for: .touchUpInside)
        XCTAssertFalse(bar.isEditing)
        XCTAssertNotEqual(field.text, "su3cl3wu0")
    }

    /// 記住新詞 is there for a held phrase only if the model does not have it, and then it has this phrase.
    @MainActor
    func testTheHeldPhraseOffersToAddItOnlyIfTheModelDoesNotHaveIt() throws {
        let (_, searchServer) = try shippedTable("phonetic"), learned = expectation(description: "你好天")
        searchServer.remember([("su3", "你"), ("cl3", "好"), ("wu0", "天")].map { LimePhrases.Unit(key: $0.0, character: $0.1) }) {
            XCTAssertTrue($0)
            learned.fulfill()
        }
        wait(for: [learned], timeout: 10)
        searchServer.learnPhrasePref = true
        for (keys, word, isOffered) in [("su3cl3", "你好", false), ("su3cl3wu0", "你好天", true)] {
            let (controller, _) = typeKeys(keys, searchServer, smart: true), bar = controller._testCandidateBar
            bar.delegate = controller
            controller.candidateBarView(bar, didHold: try XCTUnwrap(controller._testCandidates.first { $0.word == word }))
            let answered = expectation(description: word) // It comes after the answer about the model.
            searchServer.codes(of: word) { _, _ in answered.fulfill() }
            wait(for: [answered], timeout: 10)
            // A supplied phrase has the tile and no badge, and a tap on it does nothing.
            XCTAssertEqual(buttons(in: bar).filter(\.isHeldTile).map { $0.title(for: .normal) }, [word])
            let badged = Date() + (isOffered ? 5 : 0)
            while Date() < badged, !buttons(in: bar).contains(where: \.hasRemoveBadge) { RunLoop.current.run(until: Date() + 0.005) }
            XCTAssertEqual(buttons(in: bar).contains(where: \.hasRemoveBadge), isOffered, word)
            if !isOffered {
                try XCTUnwrap(buttons(in: bar).first(where: \.isHeldTile)).sendActions(for: .touchUpInside)
                XCTAssertTrue(bar.isEditing)
            }
            // The row of the buttons is beside a narrow bar if it has a parent view.
            let around = bar.superview ?? bar
            func shown(_ title: String) -> UIButton? {
                allViews(in: around).compactMap { $0 as? UIButton }.first { $0.title(for: .normal) == title && !$0.isHidden }
            }
            XCTAssertEqual(shown("＋ 記住新詞") != nil, isOffered, word)
            XCTAssertNotNil(shown("編輯字碼"), word)
            XCTAssertNotNil(shown("完成"), word)
            guard isOffered else { continue }
            shown("＋ 記住新詞")?.sendActions(for: .touchUpInside)
            let end = Date() + 5
            // Reading the view loads it, and that puts a new candidate bar in place of this one.
            while Date() < end, !controller.isViewLoaded {
                RunLoop.current.run(until: Date() + 0.005)
            }
            let editor = try XCTUnwrap(allViews(in: controller.view).compactMap { $0 as? PhraseEditorView }.first)
            XCTAssertEqual(editor.shown.map(\.character).joined(), word)
        }
    }

    @MainActor
    private func allViews(in view: UIView) -> [UIView] { [view] + view.subviews.flatMap { allViews(in: $0) } }

    /// Candidates with a × wobble, but not with 減少動態效果.
    @MainActor
    func testTheWobbleRespectsReducedMotion() {
        let view = UIView()
        CandidateBarView.wobble(view, true, reduceMotion: false)
        XCTAssertNotNil(view.layer.animation(forKey: "lime_wobble"))
        CandidateBarView.wobble(view, true, reduceMotion: true)
        XCTAssertNil(view.layer.animation(forKey: "lime_wobble"))
    }

    @MainActor
    private func buttons(in view: UIView) -> [CandidateButton] { view.subviews.flatMap { [$0 as? CandidateButton].compactMap { $0 } + buttons(in: $0) } }

    /// − removes characters from the front, ＋ adds older ones, and a tap corrects one character.
    @MainActor
    func testTheEditorOfAPhrase() {
        let units = [("d9", "開"), ("cp3", "很"), ("ej/", "工"), ("d9", "開"), ("n94", "賽")].map { LimePhrases.Unit(key: $0.0, character: $0.1) }
        let editor = PhraseEditorView(units: units, count: 4, isCommitted: true)
        var saved: ([String], String)?
        editor.onSave = { saved = ($0.map(\.character), $1) }
        editor.charactersLike = { unit, done in done(unit.character == "工" ? [unit, .init(key: "ej/", character: "公")] : [unit]) }
        editor.start()
        editor.change(by: -1)
        XCTAssertEqual(editor.shown.map(\.character), ["工", "開", "賽"])
        editor.select(0)
        XCTAssertEqual(editor.save.title(for: .normal), "記住")
        editor.replace(with: .init(key: "ej/", character: "公"))
        XCTAssertEqual(editor.save.title(for: .normal), "改成並記住")
        editor.save.sendActions(for: .touchUpInside)
        XCTAssertEqual(saved?.0, ["公", "開", "賽"])
        XCTAssertEqual(saved?.1, "工開賽")
        editor.change(by: 1)
        editor.change(by: 1)
        editor.change(by: 1)
        XCTAssertEqual(editor.shown.map(\.character), ["開", "很", "公", "開", "賽"], "not more than the user typed")
        editor.replace(with: .init(key: "", character: "龘"))
        XCTAssertFalse(editor.save.isEnabled, "no code")
    }

    @MainActor
    func testEndKeyWritesWhatSpaceWrites() throws { try checkChinese(endKey: true) }

    /// A number or a word stays whole if a comma or a full stop follows.
    @MainActor
    func testCommaAfterNumberOrWordKeepsTheTypedKeys() throws {
        try checkGuess("array10", [("12345,", "12345,", "12345,")])
        try checkGuess("array", [("hello,", "hello,", "hello,"), ("server.", "server.", "server.")])
        try checkGuess("cj", [("hello,", "hello,", "hello,"), ("server,", "server,", "server,")])
        try checkGuess("ez", [("12345,", "12345,", "12345,")])
    }

    /// With 智慧組詞 off, a comma or a full stop does not change the guess for two characters.
    @MainActor
    func testCommaAfterTwoCharactersKeepsTheFirst() throws {
        try checkGuess("cj", [("amyoo,", nil, "是|o,"), ("amyoo.", nil, "是|o.")], endKey: false)
        try checkGuess("dayi", [("kxa2,", nil, "文|a2,")], endKey: false)
    }

    /// Three characters that no source knows look like a number or a word. With 智慧組詞 off, this
    /// is each such input without a row of the table. LIME writes the keys there, except in 注音.
    @MainActor
    func testThreeCharactersWithoutPhrasesStayTyped() throws {
        try checkGuess("ez", [("9d..7/", "9d..7/", "9d..7/")])
        try checkGuess("cj", [("ojlkbqjka", "使用者", "ojlkbqjka")])
    }

    /// With 智慧組詞 off, the setting for similar codes limits the rows that are not of the typed code, as in LIME 6.
    @MainActor
    func testSimilarCodesLimitTheRowsWithoutPhrases() throws {
        let (_, searchServer) = try shippedTable("cj")
        searchServer.smartChineseInput = false
        for most in [0, 2] {
            searchServer.similiarList = most
            searchServer.applyPrefsToDatabase()
            searchServer.initialCache()
            var list: [Mapping] = []
            for end in 1...4 { list = searchServer.getMappingByCode(String("amyo".prefix(end))) }
            XCTAssertEqual(list.filter(\.isPartialMatchToCodeRecord).count, most)
        }
        // Without a row of the typed code, the rows of the longest start that has rows stay.
        searchServer.similiarList = 0
        searchServer.applyPrefsToDatabase()
        let (controller, field) = typeKeys("amyoo", searchServer, smart: false)
        controller._testDriveKey(LimeKeyCode.space.rawValue)
        XCTAssertEqual(field.text, "是o")
        XCTAssertEqual(controller._testComposing, "o")
    }

    /// The typed case is written.
    func testCapitalLettersAreWrittenAsTyped() throws {
        for (table, input, expected) in [("cj", "Server", "Server"), ("cj", "SERVER", "SERVER"), ("cj", "ONFVND", "你好")] {
            let (_, searchServer) = try shippedTable(table)
            var list: [Mapping] = []
            for end in 1...input.count { list = searchServer.getMappingByCode(String(input.prefix(end))) }
            XCTAssertEqual(list[CandidateSelectionPolicy.defaultHighlightedCandidateIndex(list)].word, expected)
        }
    }

    /// In 注音 the first space can be a tone, so it is part of the input and is written after the word.
    @MainActor
    func testEnglishInPhoneticKeepsTheTypedSpace() throws {
        let (db, searchServer) = try shippedTable("phonetic")
        for (layout, smartValues) in [("phonetic", [true, false]), ("eten", [true, false]), ("hsu", [false]), ("eten26", [false])] {
            db.phoneticKeyboardType = layout
            for smart in smartValues {
                let (controller, field) = typeKeys("hello ", searchServer, smart: smart)
                controller._testDriveKey(LimeKeyCode.space.rawValue)
                XCTAssertEqual(field.text, "hello ", "\(layout), smart=\(smart)")
                XCTAssertEqual(controller._testComposing, "", layout)
            }
        }
    }

    /// Space comes before the search for the last key has ended. The typed keys are then the whole input.
    @MainActor
    func testTypedKeysOfAnOlderListAreTheWholeInput() throws {
        let (_, searchServer) = try shippedTable("array10")
        let (controller, field) = typeKeys("091234567", searchServer, smart: false)
        controller._testDriveKey(56)   // '8'
        controller._testDriveKey(LimeKeyCode.space.rawValue)
        XCTAssertEqual(field.text, "0912345678")
        XCTAssertEqual(controller._testComposing, "")
    }

    /// With the words in lime.db, Apple only checks the spelling.
    func testWithOwnWordsAppleGivesNoCompletions() {
        let searchServer = SearchServer(db: SpyLimeDB())
        KeyboardViewController.useAppleWords(UITextChecker(), in: searchServer, hasOwnWords: true)
        XCTAssertNil(searchServer.englishCompletionProvider)
        XCTAssertEqual(searchServer.englishWordProvider?("hello"), true)
    }

    /// Without an English dictionary Apple's check finds no fault in anything.
    func testNoEnglishDictionaryMeansNoEnglishWord() {
        let searchServer = SearchServer(db: SpyLimeDB())
        KeyboardViewController.useAppleWords(UITextChecker(), in: searchServer)
        XCTAssertEqual(searchServer.englishWordProvider?("hello"), true)
        XCTAssertEqual(searchServer.englishWordProvider?("hellp"), false)
        KeyboardViewController.useAppleWords(UITextChecker(), in: searchServer, languages: ["fr_FR"])
        XCTAssertEqual(searchServer.englishWordProvider?("hello"), false)
    }

    /// With 倚天 26 keys, lime-core has no result for hello.
    func testTheEndKeyWritesAnEnglishWordWithoutAnyResult() {
        let searchServer = SearchServer(db: SpyLimeDB())
        searchServer.setTableName("phonetic")
        searchServer.englishWordProvider = { $0 == "hello" }
        let list = searchServer.getMappingByCode("hello")
        XCTAssertEqual(list.map(\.word), ["hello"])
        XCTAssertEqual(LimeEndkeyPolicy.commitCandidateIndex(list), 0)
        XCTAssertEqual(LimeEndkeyPolicy.commitCandidateIndex(searchServer.getMappingByCode("hellp")), -1)
    }

    /// A phrase that the user picked before stays first. The related table does not know this one.
    @MainActor
    func testLearnedPhraseStaysFirst() throws {
        let (db, searchServer) = try shippedTable("array10")
        searchServer.learnPhrasePref = true
        XCTAssertNil(db.isRelatedPhraseExist("㔿", "十石"))
        XCTAssertGreaterThan(db.addRecord("array10", ["code": "12345", "word": "㔿十石", "score": 1]), 0)
        let (controller, _) = typeKeys("12345", searchServer, smart: true)
        controller._testPick(try XCTUnwrap(controller._testCandidates.first { $0.word == "㔿十石" }, "the weak phrase is not on offer"))
        let learned = expectation(description: "the learning has ended")
        searchServer.postFinishInput { learned.fulfill() }
        wait(for: [learned], timeout: 10)
        for smart in [true, false] {
            let (next, field) = typeKeys("12345", searchServer, smart: smart)
            next._testDriveKey(LimeKeyCode.space.rawValue)
            XCTAssertEqual(field.text, "㔿十石", "smart=\(smart)")
        }
    }

    /// 選字排序 is its own setting: with 智慧組詞 off, a pick moves its row only with it on.
    @MainActor
    func testAPickMovesARowOnlyWithSort() throws {
        let (_, searchServer) = try shippedTable("ez")
        func words() -> [String] {
            searchServer.initialCache()
            return searchServer.getMappingByCode("oy").dropFirst().map(\.word)
        }
        searchServer.sortSuggestions = true
        searchServer.applyPrefsToDatabase()
        let (controller, _) = typeKeys("oy", searchServer, smart: false)
        controller._testPick(try XCTUnwrap(controller._testCandidates.first { $0.word == "令" }))
        let learned = expectation(description: "the learning has ended")
        searchServer.postFinishInput { learned.fulfill() }
        wait(for: [learned], timeout: 20)
        XCTAssertEqual(words().first, "令")
        searchServer.sortSuggestions = false
        searchServer.applyPrefsToDatabase()
        XCTAssertEqual(Array(words().prefix(2)), ["仆", "令"])
    }

    /// 輕鬆 has its own keys. With 倚天 41 for 注音, v and b gave 濟, not 好.
    @MainActor
    func testEzWritesTheSameWithEveryPhoneticKeyboard() throws {
        let (_, searchServer) = try shippedTable("ez")
        let keys = "abcdefghijklmnopqrstuvwxyz0123456789;,./'-[\\".map(String.init)
        func words() -> [[String]] {
            keys.map { searchServer.getMappingByCode($0).dropFirst().map(\.word) }
        }
        searchServer.setPhoneticKeyboardType("standard")
        let standard = words()
        XCTAssertEqual(standard[0].first, "日")
        let types = ["standard", "et_41", "eten26", "eten26_symbol", "hsu", "hsu_symbol"]
        for type in types {
            searchServer.setPhoneticKeyboardType(type)
            XCTAssertEqual(words(), standard, type)
        }
        // A pick changes the order of the lists, so the picks come last.
        for type in types {
            searchServer.setPhoneticKeyboardType(type)
            for (input, word) in [("vb", "好"), ("oy", "你"), ("ab", "明"), ("jm", "直")] {
                let (controller, field) = typeKeys(input, searchServer, smart: false)
                controller._testDriveKey(LimeKeyCode.space.rawValue)
                XCTAssertEqual(field.text, word, "\(input) with \(type)")
            }
        }
    }

    // The exact-match rule is code-equality driven, not record-type driven: a candidate
    // whose code differs from the composing echo's code is NOT an exact match and the
    // composing echo stays highlighted.
    func testDefaultHighlightedCandidateKeepsComposingEchoWhenCodeDiffers() {
        let composing = Mapping(id: 0, code: "ab", word: "ab", score: 0, baseScore: 0,
                                recordType: Mapping.RecordType.composingCode)
        let nonExact = Mapping(id: 1, code: "abc", word: "字", score: 0, baseScore: 0,
                               recordType: Mapping.RecordType.chinesePunctuation)

        XCTAssertEqual(CandidateSelectionPolicy.defaultHighlightedCandidateIndex([composing, nonExact]), 0)
    }

    // A second candidate whose code is NOT an exact match to the typed code (and is not an
    // exact/partial code record) must not be promoted; the composing echo stays highlighted.
    func testDefaultHighlightedCandidateDoesNotPromoteArbitrarySecondCandidate() {
        let composing = Mapping(id: 0, code: ".", word: ".", score: 0, baseScore: 0,
                                recordType: Mapping.RecordType.composingCode)
        let arbitrary = Mapping(id: 1, code: "..extra", word: "not-default", score: 0, baseScore: 0,
                                recordType: Mapping.RecordType.exactMatchToWord)

        XCTAssertEqual(CandidateSelectionPolicy.defaultHighlightedCandidateIndex([composing, arbitrary]), 0)
    }

    func testDefaultHighlightedCandidateDoesNotSelectRelatedOrEnglishLists() {
        let related = Mapping(id: 0, code: "", word: "明天", score: 0, baseScore: 0,
                              recordType: Mapping.RecordType.relatedPhrase)
        let english = Mapping(id: 1, code: "", word: "tomorrow", score: 0, baseScore: 0,
                              recordType: Mapping.RecordType.englishSuggestion)

        XCTAssertEqual(CandidateSelectionPolicy.defaultHighlightedCandidateIndex([related]), -1)
        XCTAssertEqual(CandidateSelectionPolicy.defaultHighlightedCandidateIndex([english]), -1)
    }

    func testEndkeyCommitCandidateResolutionIsSeparateFromDefaultHighlighting() {
        let composing = Mapping(id: 0, code: ".", word: ".", score: 0, baseScore: 0,
                                recordType: Mapping.RecordType.composingCode)
        let punctuation = Mapping(id: 1, code: ".", word: "。", score: 0, baseScore: 0,
                                  recordType: Mapping.RecordType.chinesePunctuation)

        // For an exact-match candidate after the composing echo, the visible highlight and
        // the endkey commit target now agree on index 1. The two policies stay distinct
        // (e.g. they diverge for related/English browse-only lists), but they coincide here.
        XCTAssertEqual(CandidateSelectionPolicy.defaultHighlightedCandidateIndex([composing, punctuation]), 1)
        XCTAssertEqual(LimeEndkeyPolicy.commitCandidateIndex([composing, punctuation]), 1)
    }

    func testKeyboardControllerRoutesLimeEndkeyBeforeNormalCharacterHandling() throws {
        let source = try String(
            contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(source.contains("if handleLimeEndkeyCommit(code)"))
        XCTAssertTrue(source.contains("cachedImConfig(\"limeendkey\")"))
        XCTAssertTrue(source.contains("commitComposingWithAppendedEndkey(primaryCode)"))
        XCTAssertTrue(source.contains("commitFreshEndkeyOrRaw(primaryCode)"))
        XCTAssertTrue(source.contains("LimeEndkeyPolicy.commitCandidateIndex(candidates)"))
        XCTAssertTrue(source.contains("currentSearchID &+= 1"))
    }

    func testLDCommitAndBackspaceUseConsumedLengthAndCloseSession() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"),
                                encoding: .utf8)
        XCTAssertTrue(source.contains("if mComposing.count > codeLen && !forceClearAfterCommit"))
        XCTAssertTrue(source.contains("private func clearComposing(force: Bool) {\n        endInterruptedLD()"))
        XCTAssertTrue(source.contains("searchServer?.addLDPhrase(nil, ending: true)"))
    }

    func testNormalCandidateSelectionDoesNotUseLimeEndkeyPolicy() throws {
        let source = try String(
            contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(source.contains("let idx = CandidateSelectionPolicy.defaultHighlightedCandidateIndex(full)"))
        XCTAssertTrue(source.contains("let selectedIdx = CandidateSelectionPolicy.defaultHighlightedCandidateIndex(list)"))
        XCTAssertFalse(source.contains("let idx = LimeEndkeyPolicy.defaultCommitCandidateIndex(full)"))
        XCTAssertFalse(source.contains("let selectedIdx = LimeEndkeyPolicy.defaultCommitCandidateIndex(list)"))
    }

    // MARK: - #196 follow-up: declared punctuation-root end key parity with Android
    //
    // On the declared-root path (a table that lists the punctuation literally in imkeys and as a
    // Lime end key), when the appended combined code (e.g. "v," after "v") has no committable
    // candidate, iOS must — like Android — consume the key once (no double-insert via the
    // handleCharacter() fall-through), refresh the candidate strip, and synchronously drop the stale
    // pre-append selection. The behavioral tests below drive the real onKey() handler through a
    // #if DEBUG same-file seam to prove each of those.

    /// Behavioral end-to-end: drive the real onKey() handler for the declared-root/no-candidate
    /// case and assert the composing buffer holds exactly one appended root ("v,"), not "v,,".
    /// Pre-fix, commitComposingWithAppendedEndkey returned false, onKey fell through to
    /// handleCharacter(44), and the comma was appended a second time; the fix consumes the key once
    /// and refreshes the strip. This exercises the actual input path, not just the source shape.
    @MainActor
    func testDeclaredPunctuationRootDrivesSingleAppendAndClearsStrip() {
        let controller = KeyboardViewController()
        let bar = CandidateBarView(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        controller._testConfigureDeclaredEndkeyPath(
            imkeys: "abcdefghijklmnopqrstuvwxyz,",
            limeendkey: ",",
            composing: "v",
            candidateBar: bar)

        controller._testDriveKey(44)   // ','

        XCTAssertEqual(controller._testComposing, "v,",
            "declared root must be appended exactly once; \"v,,\" means onKey fell through to "
                + "handleCharacter and double-inserted the punctuation (Android #198 parity)")
        XCTAssertEqual(controller._testCandidateCount, 0,
            "the unresolved combined code must leave no stale candidates in the strip (Android #206 parity)")
        XCTAssertFalse(controller._testHasCandidatesShown,
            "the pre-append candidate strip must not remain shown after an unresolved declared root")
    }

    // Note: the stale-selection drop is proven by the mPredictionOn=true test below. A
    // mPredictionOn=false variant is intentionally omitted: with no searchServer,
    // updateCandidates() short-circuits to a synchronous clearSuggestions() that already nils
    // selectedCandidate / empties mCandidateList, so such a test would pass with or without the
    // explicit reset (not RED-proving). The real Chinese-IME path is mPredictionOn=true.

    /// Behavioral, real async path: with mPredictionOn=true and a searchServer, updateCandidates()
    /// dispatches an async DB query and only reconciles state on completion — so the stale selection
    /// must be dropped SYNCHRONOUSLY in commitComposingWithAppendedEndkey, or a soft Space/Enter/arrow
    /// (gated on hasCandidatesShown) could commit it during the async window. Asserted synchronously,
    /// immediately after the key, before the async completion posts back to the main thread.
    @MainActor
    func testDeclaredPunctuationRootClearsStaleSelectionSynchronouslyUnderPrediction() {
        let controller = KeyboardViewController()
        let bar = CandidateBarView(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        let spyDB = SpyLimeDB()   // getMappingByCode returns nil → empty result for "v,"
        let searchServer = SearchServer(db: spyDB)
        controller._testConfigureDeclaredEndkeyPath(
            imkeys: "abcdefghijklmnopqrstuvwxyz,",
            limeendkey: ",",
            composing: "v",
            candidateBar: bar,
            preloadStaleWord: "好",
            predictionOn: true,
            searchServer: searchServer)

        controller._testDriveKey(44)   // ','

        // Synchronous assertions: the async DB completion has not run yet, so these prove the reset
        // happened synchronously rather than being deferred to clearSuggestions() on async completion.
        XCTAssertEqual(controller._testComposing, "v,")
        XCTAssertNil(controller._testSelectedCandidateWord,
            "under prediction the stale selection must be dropped synchronously, not left committable "
                + "during updateCandidates()'s async DB query")
        XCTAssertEqual(controller._testCandidateCount, 0)
        XCTAssertFalse(controller._testHasCandidatesShown,
            "hasCandidatesShown gates soft Space/Enter/arrow selection; it must be false synchronously")
    }

    /// Review 2: a key that is no root of the table ends the input. A highlighted candidate is the last
    /// pick of the phrase. Without one the open phrase is dropped, and the next pick does not join it.
    @MainActor
    func testKeyThatIsNoRootEndsPhrase() {
        func row(_ code: String, _ word: String) -> Mapping {
            var row = Mapping(id: 1, code: code, word: word, score: 0, baseScore: 0, recordType: Mapping.RecordType.exactMatchToCode)
            row.found = LimeLd.Found(_testText: word, code: code)
            return row
        }
        // In abcd a key is left after the last pick.
        for (composing, highlighted, expected) in [
            ("abc", nil, []), ("abc", row("c", "金"), ["明金"]), ("abcd", row("c", "金"), ["明金"]),
        ] as [(String, Mapping?, [String])] {
            let controller = KeyboardViewController()
            let searchServer = SearchServer(db: SpyLimeDB())
            searchServer.setTableName("cj")
            controller._testConfigureDeclaredEndkeyPath(
                imkeys: "abcdefghijklmnopqrstuvwxyz", limeendkey: "", composing: composing,
                candidateBar: CandidateBarView(frame: CGRect(x: 0, y: 0, width: 320, height: 44)),
                searchServer: searchServer)
            let field = TextProxy(composing)
            field.attach(to: controller)
            controller._testPick(row("ab", "明"))
            XCTAssertEqual(controller._testComposing, String(composing.dropFirst(2)))
            XCTAssertEqual(field.text, "明" + composing.dropFirst(2))
            if let highlighted { controller._testHighlight(highlighted) }

            controller._testDriveKey(49)   // '1'

            XCTAssertEqual(controller._testComposing, "")
            // Third review E: the key d that the pick left does not stay in the text.
            if highlighted != nil { XCTAssertEqual(field.text, "明金1", composing) }
            controller._testDriveKey(97)   // 'a'
            XCTAssertEqual(controller._testComposing, "a")
            controller._testPick(row("a", "日"))
            XCTAssertEqual(searchServer._testLdPhraseListArray.map { $0.map(\.word).joined() }, expected, composing)
        }
    }

    /// After a committed word, a pick of the first character must show the candidates of the keys that it leaves.
    func testFrontPickAfterCommitSearchesTheRest() {
        func row(_ code: String, _ word: String, exact: Bool = true) -> Mapping {
            var row = Mapping(id: 1, code: code, word: word, score: 0, baseScore: 1,
                              recordType: exact ? Mapping.RecordType.exactMatchToCode : Mapping.RecordType.partialMatchToCode)
            row.found = LimeLd.Found(_testText: word, code: code)
            return row
        }
        let spy = SpyLimeDB()
        spy.searchLdResponses = ["a": [row("a", "日")], "ab": [row("ab", "明")],
                                         "abc": [row("ab", "明", exact: false)], "c": [row("c", "金")]]
        spy.relatedMappings = [Mapping(id: 2, code: "", word: "天", score: 1, baseScore: 1,
                                       recordType: Mapping.RecordType.relatedPhrase)]
        let searchServer = SearchServer(db: spy)
        searchServer.setTableName("cj")
        let controller = KeyboardViewController()
        controller._testConfigureDeclaredEndkeyPath(
            imkeys: "abcdefghijklmnopqrstuvwxyz", limeendkey: "", composing: "ab",
            candidateBar: CandidateBarView(frame: CGRect(x: 0, y: 0, width: 320, height: 44)),
            predictionOn: true, searchServer: searchServer)
        TextProxy("ab").attach(to: controller)
        func expectSelected(_ word: String, _ message: String) {
            let end = Date() + 5
            while controller._testSelectedCandidateWord != word, Date() < end { RunLoop.current.run(until: Date() + 0.02) }
            XCTAssertEqual(controller._testSelectedCandidateWord, word, message)
        }

        controller._testPick(row("ab", "明"))
        expectSelected("天", "a complete commit shows the related words")
        for key in "abc".utf8 { controller._testDriveKey(Int(key)) }
        expectSelected("明", "the new keys replace the related words")
        controller._testPick(row("ab", "明", exact: false))
        XCTAssertEqual(controller._testComposing, "c")
        expectSelected("金", "the rest has its own candidates")

        // A slow search for related words ends after the next key and must not replace its candidates.
        searchServer.initialCache()
        spy.relatedDelay = 0.3
        controller._testPick(row("c", "金"))
        controller._testDriveKey(97)   // 'a'
        expectSelected("日", "the new key has its candidates")
        RunLoop.current.run(until: Date() + 0.6)
        XCTAssertEqual(controller._testSelectedCandidateWord, "日", "the related words came too late")
    }

    /// The grid starts with 210 words and gets the others while the user scrolls. No number of words is its end.
    func testTheGridShowsTwoThousandWords() throws {
        let words = (0..<2000).map { String(UnicodeScalar(0x4E00 + $0)!) }
        let spy = SpyLimeDB()
        spy.searchLdResponses = ["a": words.map {
            var row = Mapping(id: 1, code: "a", word: $0, score: 0, baseScore: 1, recordType: Mapping.RecordType.exactMatchToCode)
            row.found = LimeLd.Found(_testText: $0, code: "a")
            return row
        }]
        let searchServer = SearchServer(db: spy)
        searchServer.setTableName("cj")
        let controller = KeyboardViewController(), bar = CandidateBarView(frame: CGRect(x: 0, y: 0, width: 390, height: 44))
        controller._testConfigureDeclaredEndkeyPath(imkeys: "abc", limeendkey: "", composing: "", candidateBar: bar, predictionOn: true, searchServer: searchServer)
        TextProxy("").attach(to: controller)
        let grid = controller._testMakeGrid(CGSize(width: 390, height: 260))
        func wait(_ message: String, _ isDone: () -> Bool) {
            let end = Date() + 10
            while !isDone(), Date() < end { RunLoop.current.run(until: Date() + 0.02) }
            XCTAssertTrue(isDone(), message)
        }
        func shown() -> [String] { controller._testGridWords.filter { $0 != "a" } }

        controller._testDriveKey(97)
        wait("the bar") { controller._testCandidates.contains(where: \.isHasMoreMarkRecord) }
        controller.candidateBarViewDidRequestMore(bar)
        wait("the grid") { !shown().isEmpty }
        XCTAssertEqual(shown(), Array(words.prefix(210)))
        while shown().count < 2000 {
            let before = shown().count, y = grid.contentSize.height - grid.bounds.height
            XCTAssertGreaterThan(y, 0)
            grid.contentOffset.y = y
            wait("more than \(before) words") { shown().count > before }
            guard shown().count > before else { return }
        }
        XCTAssertEqual(shown(), words)
        let cells = grid.subviews.flatMap(\.subviews).compactMap { $0 as? UIButton }
        XCTAssertEqual(Set(cells.map(\.tag)).count, cells.count, "each candidate has one cell")
        XCTAssertEqual(cells.max { $0.tag < $1.tag }?.currentTitle, words.last)
        XCTAssertLessThanOrEqual(cells.map(\.frame.maxY).max() ?? 0, grid.contentSize.height + 1)
        let rows = Dictionary(grouping: cells, by: \.frame.minY).values.map { $0.sorted { $0.frame.minX < $1.frame.minX } }
        for row in rows { for (left, right) in zip(row, row.dropFirst()) { XCTAssertLessThanOrEqual(left.frame.maxX, right.frame.minX + 0.5) } }
    }

    /// A slow search must not show its candidates after the input has ended. Space or Enter would insert the first one.
    func testSlowSearchShowsNothingAfterTheInputEnds() {
        func row(_ code: String, _ word: String) -> Mapping {
            Mapping(id: 1, code: code, word: word, score: 0, baseScore: 1, recordType: Mapping.RecordType.exactMatchToCode)
        }
        for (composing, end) in [("", "Back on the only key"), ("ab", "a key that is no root after a front pick")] {
            let spy = SpyLimeDB()
            spy.searchLdResponses = ["a": [row("a", "日")], "b": [row("b", "月")]]
            spy.onSearchLd = { Thread.sleep(forTimeInterval: 0.3) }
            let searchServer = SearchServer(db: spy)
            searchServer.setTableName("cj")
            let controller = KeyboardViewController()
            controller._testConfigureDeclaredEndkeyPath(
                imkeys: "abcdefghijklmnopqrstuvwxyz", limeendkey: "", composing: composing,
                candidateBar: CandidateBarView(frame: CGRect(x: 0, y: 0, width: 320, height: 44)),
                predictionOn: true, searchServer: searchServer)
            let field = TextProxy(composing)
            field.attach(to: controller)
            if composing.isEmpty {
                controller._testDriveKey(97)   // 'a'
                controller._testDriveKey(LimeKeyCode.delete.rawValue)
                XCTAssertEqual(field.text, "")
            } else {
                controller._testHighlight(row("a", "日"))
                controller._testDriveKey(49)   // '1'
                XCTAssertEqual(field.text, "日1")
            }
            XCTAssertEqual(controller._testComposing, "", end)
            RunLoop.current.run(until: Date() + 1)
            XCTAssertNil(controller._testSelectedCandidateWord, end)
            XCTAssertFalse(controller._testHasCandidatesShown, end)
        }
    }

    func testSettingsGroupedSurfacesMatchSetupTabColors() throws {
        let settingsSource = try String(
            contentsOf: projectFileURL("LimeSettings/LimeSettingsView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(settingsSource.contains("func setupMatchedGroupedSurface() -> some View"))
        XCTAssertTrue(settingsSource.contains(".scrollContentBackground(.hidden)"))
        XCTAssertTrue(settingsSource.contains(".background(Color(.systemBackground))"))
        XCTAssertTrue(settingsSource.contains(".listRowBackground(Color(.secondarySystemBackground))"))

        for relativePath in [
            "LimeSettings/Views/IMListView.swift",
            "LimeSettings/Views/IMDetailView.swift",
            "LimeSettings/Views/IMInstallView.swift",
            "LimeSettings/Views/KeyboardPickerView.swift",
            "LimeSettings/Views/PreferencesTabView.swift",
            "LimeSettings/Views/ReverseLookupSettingsView.swift"
        ] {
            let source = try String(contentsOf: projectFileURL(relativePath), encoding: .utf8)
            XCTAssertTrue(source.contains(".setupMatchedGroupedSurface()"), relativePath)
        }
    }

    func testSettingsAndKeyboardThemeLiteralsUseCentralRoles() throws {
        let settingsTheme = try String(
            contentsOf: projectFileURL("LimeSettings/SettingsTheme.swift"),
            encoding: .utf8
        )
        let settingsMetrics = try String(
            contentsOf: projectFileURL("LimeSettings/SettingsMetrics.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(settingsTheme.contains("enum SettingsTheme"))
        XCTAssertTrue(settingsTheme.contains("static let destructive"))
        XCTAssertTrue(settingsTheme.contains("static let overlayScrim"))
        XCTAssertTrue(settingsMetrics.contains("enum SettingsMetrics"))
        XCTAssertTrue(settingsMetrics.contains("static let contentMaxWidth"))
        XCTAssertTrue(settingsMetrics.contains("static let modalPadding"))

        let settingsFiles = [
            "LimeSettings/LimeSettingsView.swift",
            "LimeSettings/Views/DBManagerView.swift",
            "LimeSettings/Views/IMDetailView.swift",
            "LimeSettings/Views/IMInstallView.swift",
            "LimeSettings/Views/IMListView.swift",
            "LimeSettings/Controllers/IMStoreView.swift",
            "LimeSettings/Views/SetupTabView.swift"
        ]
        for relativePath in settingsFiles {
            let source = try String(contentsOf: projectFileURL(relativePath), encoding: .utf8)
            XCTAssertFalse(source.contains("Color.black.opacity("), relativePath)
            XCTAssertFalse(source.contains(".foregroundColor(.red)"), relativePath)
            XCTAssertFalse(source.contains(".foregroundColor(.green)"), relativePath)
            XCTAssertFalse(source.contains(".foregroundColor(.orange)"), relativePath)
            XCTAssertFalse(source.contains(".foregroundStyle(.white)"), relativePath)
            XCTAssertFalse(source.contains(".background(Color.blue"), relativePath)
        }

        for relativePath in [
            "LimeKeyboard/KeyboardViewController.swift",
            "LimeKeyboard/KeyboardView.swift",
            "LimeKeyboard/PopupKeyboardView.swift"
        ] {
            let source = try String(contentsOf: projectFileURL(relativePath), encoding: .utf8)
            XCTAssertFalse(source.contains("UIColor.black.cgColor"), relativePath)
            XCTAssertTrue(source.contains("LayoutMetrics.Shadow.color"), relativePath)
        }
    }

    private func emojiMapping(_ word: String) -> Mapping {
        Mapping(id: 0, code: "", word: word,
                score: 0, baseScore: 0,
                recordType: Mapping.RecordType.emoji)
    }

    func testLayoutResolverKeepsEnglishRuntimeOnEnglishLayoutAfterIMRefresh() {
        let layout = KeyboardViewController.layoutIdForCurrentInputField(
            keyboardType: .default,
            isEnglishOnly: true,
            hasActivatedIMs: true,
            englishLayout: "lime_english_number",
            resolvedActiveLayoutId: "lime_cj")

        XCTAssertEqual(layout, "lime_english_number")
    }

    func testLayoutResolverUsesActiveIMOnlyForChineseRuntimeWithActivatedIMs() {
        let layout = KeyboardViewController.layoutIdForCurrentInputField(
            keyboardType: .default,
            isEnglishOnly: false,
            hasActivatedIMs: true,
            englishLayout: "lime_english",
            resolvedActiveLayoutId: "lime_cj")

        XCTAssertEqual(layout, "lime_cj")
    }

    func testLayoutResolverUsesEnglishLayoutWhenActivatedIMsAreEmpty() {
        let layout = KeyboardViewController.layoutIdForCurrentInputField(
            keyboardType: .default,
            isEnglishOnly: false,
            hasActivatedIMs: false,
            englishLayout: "lime_english",
            resolvedActiveLayoutId: "lime_cj")

        XCTAssertEqual(layout, "lime_english")
    }

    func testLayoutResolverPreservesNumericAndPhoneFieldOverrides() {
        XCTAssertEqual(KeyboardViewController.layoutIdForCurrentInputField(
            keyboardType: .phonePad,
            isEnglishOnly: false,
            hasActivatedIMs: true,
            englishLayout: "lime_english",
            resolvedActiveLayoutId: "lime_cj"), "phone_number")
        XCTAssertEqual(KeyboardViewController.layoutIdForCurrentInputField(
            keyboardType: .numberPad,
            isEnglishOnly: false,
            hasActivatedIMs: true,
            englishLayout: "lime_english",
            resolvedActiveLayoutId: "lime_cj"), "phone_number")
        XCTAssertEqual(KeyboardViewController.layoutIdForCurrentInputField(
            keyboardType: .decimalPad,
            isEnglishOnly: false,
            hasActivatedIMs: true,
            englishLayout: "lime_english",
            resolvedActiveLayoutId: "lime_cj"), "phone_number")
        XCTAssertEqual(KeyboardViewController.layoutIdForCurrentInputField(
            keyboardType: .asciiCapableNumberPad,
            isEnglishOnly: false,
            hasActivatedIMs: true,
            englishLayout: "lime_english",
            resolvedActiveLayoutId: "lime_cj"), "symbols1")
    }

    func testDatabaseSetupReconcilesInputModeAndLayoutAfterAsyncIMRefresh() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"),
                                encoding: .utf8)

        XCTAssertTrue(source.contains("private func updateInputModeForCurrentField()"))
        XCTAssertTrue(source.contains("private func applyLayoutForCurrentInputField()"))
        XCTAssertTrue(source.contains("self.updateInputModeForCurrentField()\n            self.applyLayoutForCurrentInputField()"),
                      "setupDatabase should re-apply current input mode/layout after activatedIMs refresh")
        XCTAssertTrue(source.contains("first activation after Settings/cloud install"))
    }

    func testKeyboardHeartbeatUsesOutboxAndLocalMirrorOnly() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"),
                                encoding: .utf8)

        XCTAssertFalse(source.contains("sharedDefaults?.set(true, forKey: \"keyboard_extension_loaded\")"))
        XCTAssertFalse(source.contains("sharedDefaults?.set(currentHasFullAccess, forKey: \"keyboard_has_full_access\")"))
        XCTAssertFalse(source.contains("sharedDefaults?.set(now, forKey: \"keyboard_last_seen_at\")"))
        XCTAssertFalse(source.contains("sharedDefaults?.set(message, forKey: \"keyboard_db_last_error\")"))
        XCTAssertFalse(source.contains("sharedDefaults?.removeObject(forKey: \"keyboard_db_last_error\")"))
        XCTAssertTrue(source.contains("localDefaults.set(true, forKey: \"keyboard_extension_loaded\")"))
        XCTAssertTrue(source.contains("localDefaults.set(currentHasFullAccess, forKey: \"keyboard_has_full_access\")"))
        XCTAssertTrue(source.contains("localDefaults.set(now, forKey: \"keyboard_last_seen_at\")"))
        XCTAssertTrue(source.contains("UserDefaults.standard.set(message, forKey: \"keyboard_db_last_error\")"))
        XCTAssertTrue(source.contains("KeyboardHeartbeat("))
        XCTAssertTrue(source.contains("atomicWrite(data, to: SyncPaths.heartbeat(baseURL))"))
        XCTAssertTrue(source.contains("postSyncSignal(currentHasFullAccess ? .faOn : .faOff)"))
        XCTAssertTrue(source.contains("databaseSetupAttempts = 3"))
        XCTAssertTrue(source.contains("prepareKeyboardRuntimeDatabaseWithRetry"))
    }

    func testKeyboardLegacyGenerationSignalsAreRemoved() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"),
                                encoding: .utf8)

        XCTAssertFalse(source.contains("DBServer.databaseGenerationKey"))
        XCTAssertFalse(source.contains("LIMEPreferenceManager.keyboardRuntimeGenerationKey"))
        XCTAssertFalse(source.contains("lastKnownDatabaseGeneration"))
        XCTAssertFalse(source.contains("lastKnownKeyboardRuntimeGeneration"))
        XCTAssertFalse(source.contains("databaseWasReplaced"))
        XCTAssertFalse(source.contains("keyboardRuntimeChanged"))
        XCTAssertFalse(source.contains("setupDatabase(forceReopen:"))
        XCTAssertFalse(source.contains("prepareKeyboardRuntimeDatabase(forceReopen:"))
    }

    func testFAProbeI0BlocksAreRemoved() throws {
        let removedProbeMarker = "FA-PROBE" + "-I0"
        for relativePath in [
            "LimeKeyboard/KeyboardViewController.swift",
            "LimeSettings/Views/SetupTabView.swift"
        ] {
            let source = try String(contentsOf: projectFileURL(relativePath),
                                    encoding: .utf8)
            XCTAssertFalse(source.contains(removedProbeMarker), relativePath)
            XCTAssertFalse(source.contains("runFAProbe"), relativePath)
            XCTAssertFalse(source.contains("faProbeSetup"), relativePath)
            XCTAssertFalse(source.contains("probe_fixture.limedb"), relativePath)
        }
    }

    func testSetupRelayUsesOnlyRootProbeField() throws {
        let setupSource = try String(contentsOf: projectFileURL("LimeSettings/Views/SetupTabView.swift"),
                                     encoding: .utf8)
        let rootSource = try String(contentsOf: projectFileURL("LimeSettings/LimeSettingsView.swift"),
                                    encoding: .utf8)
        let syncSource = try String(contentsOf: projectFileURL("Shared/Database/SyncContract.swift"),
                                    encoding: .utf8)

        XCTAssertFalse(setupSource.contains("@FocusState private var probeFocused"))
        XCTAssertFalse(setupSource.contains("TextField(\"\", text: $probeText)"))
        XCTAssertFalse(setupSource.contains("probeFocused = true"))
        XCTAssertTrue(setupSource.contains("NotificationCenter.default.post(name: .limeTriggerRelay"))
        XCTAssertTrue(rootSource.contains("RelayProbeField(text: $rootRelayText, isFocused: $rootRelayFocused)"))
        XCTAssertTrue(rootSource.contains("NotificationCenter.default.publisher(for: .limeTriggerRelay)"))
        XCTAssertTrue(syncSource.contains("static let limeRelayResolvedNotActive"))
    }

    func testLimeToastStateShowsTrimmedNonEmptyMessage() {
        var state = LimeToastState()

        XCTAssertTrue(state.show("  大易  "))

        XCTAssertEqual(state.message, "大易")
        XCTAssertTrue(state.isShowing)
    }

    func testLimeToastStateRejectsEmptyMessageWithoutReplacingExistingToast() {
        var state = LimeToastState()
        XCTAssertTrue(state.show("大易"))

        XCTAssertFalse(state.show("   "))

        XCTAssertEqual(state.message, "大易")
        XCTAssertTrue(state.isShowing)
    }

    func testLimeToastStateHideClearsMessage() {
        var state = LimeToastState()
        XCTAssertTrue(state.show("反查結果"))

        state.hide()

        XCTAssertNil(state.message)
        XCTAssertFalse(state.isShowing)
    }

    private func loadKeyboardLayoutFixture(_ layoutID: String) throws -> KeyboardLayoutFixture {
        let url = projectFileURL("LimeKeyboard/Layouts/\(layoutID).json")
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(KeyboardLayoutFixture.self, from: data)
    }

    private func assertLetterKeyCodes(in layoutID: String, shouldBeUppercase: Bool) throws {
        let layout = try loadKeyboardLayoutFixture(layoutID)
        let letterKeys = layout.rows.flatMap(\.keys).filter {
            (65...90).contains($0.code) || (97...122).contains($0.code)
        }

        XCTAssertFalse(letterKeys.isEmpty, "\(layoutID): should contain Latin letter keys")
        for key in letterKeys {
            if shouldBeUppercase {
                XCTAssertTrue((65...90).contains(key.code),
                              "\(layoutID): \(key.label) should emit uppercase code")
                XCTAssertEqual(key.label.uppercased(), key.label,
                               "\(layoutID): \(key.label) should show uppercase label")
            } else {
                XCTAssertTrue((97...122).contains(key.code),
                              "\(layoutID): \(key.label) should emit lowercase code")
                XCTAssertEqual(key.label.lowercased(), key.label,
                               "\(layoutID): \(key.label) should show lowercase label")
            }
        }
    }

    private func isPunctuationOrSymbolCode(_ code: Int) -> Bool {
        (33...47).contains(code)
            || (58...64).contains(code)
            || (91...96).contains(code)
            || (123...126).contains(code)
    }

    private func containsChineseRootSublabel(_ sublabel: String) -> Bool {
        sublabel.unicodeScalars.contains { scalar in
            let value = Int(scalar.value)
            return (0x02CA...0x02CB).contains(value)
                || value == 0x02C7
                || value == 0x02D9
                || (0x3100...0x312F).contains(value)
                || (0x31A0...0x31BF).contains(value)
                || (0x4E00...0x9FFF).contains(value)
        }
    }

    // MARK: - feat#124 English "123" long-press → phone_simple

    private func phoneSimpleSymbolKey(_ longPress: Int) -> KeyDef {
        KeyDef(code: -2, label: "123", longPressCode: longPress)
    }

    func testPhoneSimpleKeyCodeMirrorsAndroid() {
        XCTAssertEqual(LimeKeyCode.switchToPhoneSimple.rawValue, -106)
    }

    func testIPhoneEnglishSymbolKeyKeeps123AndLongPressesToPhoneSimple() throws {
        for id in ["lime_english", "lime_english_shift",
                   "lime_english_number", "lime_english_number_shift"] {
            let key = try XCTUnwrap(
                loadKeyboardLayoutFixture(id).rows.flatMap { $0.keys }.first { $0.code == -2 },
                "\(id) should have a -2 symbol key")
            XCTAssertEqual(key.label, "@string/label_symbol_key", "\(id): keep the 123 face")
            XCTAssertEqual(key.longPressCode, -106, "\(id): -2 must long-press to phone_simple")
        }
    }

    func testPhoneSimpleOwnSymbolKeyHasNoPhoneSimpleLongPress() throws {
        let key = try XCTUnwrap(
            loadKeyboardLayoutFixture("phone_simple").rows.flatMap { $0.keys }.first { $0.code == -2 })
        XCTAssertNotEqual(key.longPressCode, -106,
                          "phone_simple's own 123 key must not re-trigger phone_simple")
    }

    func testGenericLongPressFiresForEnglishSymbolKeyOnIPhone() {
        XCTAssertTrue(KeyboardView.shouldUseGenericLongPress(
            keyDef: phoneSimpleSymbolKey(-106), isPad: false,
            layoutId: "lime_english", legacyGlobeMode: false))
    }

    func testGenericLongPressIgnoresKeysWithoutLongPressCode() {
        XCTAssertFalse(KeyboardView.shouldUseGenericLongPress(
            keyDef: phoneSimpleSymbolKey(0), isPad: false,
            layoutId: "lime_english", legacyGlobeMode: false))
    }

    func testGenericLongPressIgnoresGlobeAndDualRowKeys() {
        // globe/done carries longPressCode -100; iPad dual-row keys carry a glyph code.
        // Neither is the phone_simple code (-106), so neither gets the generic hint/gesture.
        XCTAssertFalse(KeyboardView.shouldUseGenericLongPress(
            keyDef: KeyDef(code: -200, longPressCode: -100), isPad: false,
            layoutId: "lime_english", legacyGlobeMode: false))
        XCTAssertFalse(KeyboardView.shouldUseGenericLongPress(
            keyDef: KeyDef(code: 97, longPressCode: 65), isPad: true,
            layoutId: "lime_english_ipad", legacyGlobeMode: false))
    }

    func testKeyboardViewWiresGenericLongPressAndHint() throws {
        let src = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardView.swift"), encoding: .utf8)
        XCTAssertTrue(src.contains("func shouldUseGenericLongPress"))
        XCTAssertTrue(src.contains("shouldStartDeferredLongPressTimer"))
        XCTAssertTrue(src.contains("didLongPressKey"))
    }

    func testControllerLoadsPhoneSimpleAndRoutesLongPress() throws {
        let src = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"), encoding: .utf8)
        XCTAssertTrue(src.contains("case LimeKeyCode.switchToPhoneSimple.rawValue"))
        XCTAssertTrue(src.contains("func switchToPhoneSimple"))
        XCTAssertTrue(src.contains("LayoutLoader.load(\"phone_simple\")"))
        XCTAssertTrue(src.contains("didLongPressKey keyDef"))
    }

    func testPhoneSimpleLayoutReturnsToEnglishViaAbc() throws {
        let codes = try loadKeyboardLayoutFixture("phone_simple").rows.flatMap { $0.keys.map(\.code) }
        XCTAssertTrue(codes.contains(LimeKeyCode.switchToEnglish.rawValue), "phone_simple needs ABC (-9)")
        XCTAssertTrue(codes.contains(LimeKeyCode.switchToSymbol.rawValue), "phone_simple needs 123 (-2)")
    }

    // MARK: - isKeyInImkeys unification characterization

    @MainActor
    func testAcceptsIntoComposingCharacterizesCangjiePhoneAcceptance() {
        let controller = KeyboardViewController()
        controller.currentImKeys = "qwertyuiopasdfghjklzxcvbnm"
        func accepts(_ code: Int) -> Bool {
            controller.acceptsIntoComposing(code: code,
                                            hasSymbol: false,
                                            hasNumber: false,
                                            isPhonetic: false)
        }

        XCTAssertTrue(accepts(97))  // a
        XCTAssertTrue(accepts(65))  // A
        XCTAssertTrue(accepts(44))  // ,
        XCTAssertTrue(accepts(46))  // .
        XCTAssertFalse(accepts(59)) // ;
        XCTAssertFalse(accepts(47)) // /
    }

    func testComposingImKeysPreferPublishedMetadataForImportedTables() {
        XCTAssertEqual(
            KeyboardViewController.composingImKeys(
                activeIM: "freenewcj",
                publishedImKeys: "qwertyuiopasdfghjkl;'zxcvbnm",
                fallbackImKeys: "qwertyuiopasdfghjklzxcvbnm"),
            "qwertyuiopasdfghjkl;'zxcvbnm")
    }

    func testComposingImKeysKeepPhoneticKeyboardTypeFallback() {
        XCTAssertEqual(
            KeyboardViewController.composingImKeys(
                activeIM: "phonetic",
                publishedImKeys: ",-./0123456789;abcdefghijklmnopqrstuvwxyz'",
                fallbackImKeys: "1234567890"),
            "1234567890")
    }

    func testPublishedKeynameUsesImJsonMetadataForImportedTables() {
        XCTAssertEqual(
            KeyboardViewController.publishedKeyname(
                ";'",
                activeIM: "freenewcj",
                imkeys: "qwertyuiopasdfghjkl;'zxcvbnm",
                imkeynames: "手|田|水|口|廿|卜|山|戈|人|心|日|尸|木|火|土|竹|十|大|中|分|撇|重|難|金|女|月|弓|一"),
            "分撇")
    }

    func testPublishedKeynameSkipsPhoneticSoKeyboardTypeMappingWins() {
        XCTAssertNil(
            KeyboardViewController.publishedKeyname(
                "1",
                activeIM: "phonetic",
                imkeys: "1234567890",
                imkeynames: "ㄅ|ㄉ|ˇ|ˋ|ㄓ|ˊ|˙|ㄚ|ㄞ|ㄢ"))
    }

    @MainActor
    func testAcceptsIntoComposingUsesImportedSymbolRootsFromImkeys() {
        let controller = KeyboardViewController()
        controller.currentImKeys = "qwertyuiopasdfghjkl;'zxcvbnm"
        func accepts(_ code: Int) -> Bool {
            controller.acceptsIntoComposing(code: code,
                                            hasSymbol: false,
                                            hasNumber: false,
                                            isPhonetic: false)
        }

        XCTAssertTrue(accepts(59)) // ;
        XCTAssertTrue(accepts(39)) // '
    }

    @MainActor
    func testAcceptsIntoComposingCharacterizesDayiPhoneAcceptance() {
        let controller = KeyboardViewController()
        controller.currentImKeys = "1234567890qwertyuiopasdfghjkl;zxcvbnm,./"
        func accepts(_ code: Int) -> Bool {
            controller.acceptsIntoComposing(code: code,
                                            hasSymbol: true,
                                            hasNumber: true,
                                            isPhonetic: false)
        }

        for code in [97, 65, 48, 57, 44, 46, 59, 47] {
            XCTAssertTrue(accepts(code), "code \(code)")
        }
        XCTAssertFalse(accepts(64)) // @
    }

    @MainActor
    func testAcceptsIntoComposingCharacterizesArray10PhoneAcceptance() {
        let controller = KeyboardViewController()
        controller.currentImKeys = "1234567890"
        func accepts(_ code: Int) -> Bool {
            controller.acceptsIntoComposing(code: code,
                                            hasSymbol: false,
                                            hasNumber: true,
                                            isPhonetic: false)
        }

        for code in [48, 57, 44, 46] {
            XCTAssertTrue(accepts(code), "code \(code)")
        }
        XCTAssertFalse(accepts(97)) // a
        XCTAssertFalse(accepts(59)) // ;
    }

    func testArray30SymbolDigitsOnlyContinueWOrHgNumberComposition() {
        for composing in ["w", "w1", "w123", "hg", "hg1"] {
            XCTAssertTrue(KeyboardViewController.isArraySymbolDigit(
                activeIM: "array", composing: composing, code: 48))
            XCTAssertTrue(KeyboardViewController.isArraySymbolDigit(
                activeIM: "array", composing: composing, code: 57))
        }

        XCTAssertFalse(KeyboardViewController.isArraySymbolDigit(
            activeIM: "array", composing: "", code: 49))
        XCTAssertFalse(KeyboardViewController.isArraySymbolDigit(
            activeIM: "array", composing: "wa", code: 49))
        XCTAssertFalse(KeyboardViewController.isArraySymbolDigit(
            activeIM: "array", composing: "h", code: 49))
        XCTAssertFalse(KeyboardViewController.isArraySymbolDigit(
            activeIM: "array", composing: "hga", code: 49))
        XCTAssertFalse(KeyboardViewController.isArraySymbolDigit(
            activeIM: "array10", composing: "w", code: 49))
        XCTAssertFalse(KeyboardViewController.isArraySymbolDigit(
            activeIM: "array", composing: "w", code: 97))
    }

    @MainActor
    func testAcceptsIntoComposingCharacterizesIPadCangjieAcceptance() {
        let controller = KeyboardViewController()
        controller.currentImKeys = "qwertyuiopasdfghjklzxcvbnm"
        func accepts(_ code: Int) -> Bool {
            controller.acceptsIntoComposing(code: code,
                                            hasSymbol: false,
                                            hasNumber: false,
                                            isPhonetic: false)
        }

        XCTAssertTrue(accepts(97))   // a
        XCTAssertTrue(accepts(122))  // z
        XCTAssertTrue(accepts(65))   // A
        XCTAssertFalse(accepts(48))  // 0
        XCTAssertTrue(accepts(44))   // ,
        XCTAssertTrue(accepts(46))   // .
        XCTAssertFalse(accepts(59))  // ;
    }

    // MARK: - feat#140 cj4 semicolon key

    func testCj4SemicolonTransformAddsPhoneKeyAndRewritesIPadDualKey() throws {
        let phoneLayout = LayoutLoader.applyingCj4Semicolon(to: try loadKeyLayoutFixture("lime_cj"))
        let cangjieHomeRowCodes = [97, 115, 100, 102, 103, 104, 106, 107, 108]
        let phoneHomeRow = try XCTUnwrap(phoneLayout.rows.first {
            Array($0.keys.prefix(cangjieHomeRowCodes.count).map(\.code)) == cangjieHomeRowCodes
        })

        XCTAssertEqual(phoneHomeRow.keys.map(\.code), cangjieHomeRowCodes + [59])
        XCTAssertEqual(phoneHomeRow.keys.last?.label, "'")
        XCTAssertEqual(phoneHomeRow.keys.last?.sublabel, ";")
        XCTAssertEqual(phoneHomeRow.keys.last?.longPressCode, 39)
        XCTAssertEqual(phoneHomeRow.keys.last?.widthPercent, 10)

        let iPadLayout = LayoutLoader.applyingCj4Semicolon(to: try loadKeyLayoutFixture("lime_cj_ipad"))
        let iPadKeys = iPadLayout.rows.flatMap(\.keys)
        let rewritten = try XCTUnwrap(iPadKeys.first {
            $0.code == 59 && $0.longPressCode == 39 && $0.widthPercent == 7
        })

        XCTAssertFalse(iPadKeys.contains { $0.code == 65306 })
        XCTAssertEqual(rewritten.label, "'")
        XCTAssertEqual(rewritten.sublabel, ";")
        XCTAssertEqual(rewritten.longPressCode, 39)
        XCTAssertEqual(rewritten.widthPercent, 7)
    }

    func testCangjieSemicolonLayoutIdsLoadThroughCurrentLayoutsAcrossVariants() throws {
        func semicolonLayout(id: String, sourceId: String) throws -> LimeKeyLayout {
            XCTAssertEqual(LayoutLoader.cangjieSemicolonSourceLayoutId(for: id), sourceId)
            return LayoutLoader.applyingCjSemicolon(
                to: try loadKeyLayoutFixture(sourceId),
                preservingId: id)
        }

        try assertPhoneCangjieSemicolon(
            try semicolonLayout(id: "lime_cj_semi", sourceId: "lime_cj"),
            expectedId: "lime_cj_semi")
        try assertPhoneCangjieSemicolon(
            try semicolonLayout(id: "lime_cj_semi_shift", sourceId: "lime_cj_shift"),
            expectedId: "lime_cj_semi_shift")
        try assertPhoneCangjieSemicolon(
            try semicolonLayout(id: "lime_cj_number_semi", sourceId: "lime_cj_number"),
            expectedId: "lime_cj_number_semi")
        try assertPhoneCangjieSemicolon(
            try semicolonLayout(id: "lime_cj_number_semi_shift", sourceId: "lime_cj_number_shift"),
            expectedId: "lime_cj_number_semi_shift")

        try assertIPadCangjieSemicolon(
            try semicolonLayout(id: "lime_cj_semi_ipad", sourceId: "lime_cj_ipad"),
            expectedId: "lime_cj_semi_ipad")
        try assertIPadCangjieSemicolon(
            try semicolonLayout(id: "lime_cj_semi_ipad_narrow", sourceId: "lime_cj_ipad_narrow"),
            expectedId: "lime_cj_semi_ipad_narrow")
        try assertIPadCangjieSemicolon(
            try semicolonLayout(id: "lime_cj_number_semi_ipad_shift", sourceId: "lime_cj_number_ipad_shift"),
            expectedId: "lime_cj_number_semi_ipad_shift")
    }

    private func assertPhoneCangjieSemicolon(_ layout: LimeKeyLayout,
                                             expectedId: String,
                                             file: StaticString = #filePath,
                                             line: UInt = #line) throws {
        let cangjieHomeRowCodes = expectedId.contains("_shift")
            ? [65, 83, 68, 70, 71, 72, 74, 75, 76]
            : [97, 115, 100, 102, 103, 104, 106, 107, 108]
        let phoneHomeRow = try XCTUnwrap(layout.rows.first {
            Array($0.keys.prefix(cangjieHomeRowCodes.count).map(\.code)) == cangjieHomeRowCodes
        }, file: file, line: line)

        XCTAssertEqual(layout.id, expectedId, file: file, line: line)
        XCTAssertEqual(phoneHomeRow.keys.map(\.code), cangjieHomeRowCodes + [59], file: file, line: line)
        XCTAssertEqual(phoneHomeRow.keys.last?.label, "'", file: file, line: line)
        XCTAssertEqual(phoneHomeRow.keys.last?.sublabel, ";", file: file, line: line)
        XCTAssertEqual(phoneHomeRow.keys.last?.longPressCode, 39, file: file, line: line)
        XCTAssertEqual(phoneHomeRow.keys.last?.widthPercent, 10, file: file, line: line)
    }

    private func assertIPadCangjieSemicolon(_ layout: LimeKeyLayout,
                                            expectedId: String,
                                            file: StaticString = #filePath,
                                            line: UInt = #line) throws {
        let keys = layout.rows.flatMap(\.keys)
        let rewritten = try XCTUnwrap(keys.first {
            $0.code == 59 && $0.longPressCode == 39
        }, file: file, line: line)

        XCTAssertEqual(layout.id, expectedId, file: file, line: line)
        XCTAssertFalse(keys.contains { $0.code == 65306 || $0.code == 65307 }, file: file, line: line)
        XCTAssertEqual(rewritten.label, "'", file: file, line: line)
        XCTAssertEqual(rewritten.sublabel, ";", file: file, line: line)
    }

    // fix#177: users who already have a custom IM row must resolve to a usable
    // layout on the next IM switch, without re-importing their table. Only the
    // three known-bad historical values are repaired.
    func testLegacyCustomKeyboardBadDefaultsAreRepairedToLimenum() {
        for bad in ["", "lime", "lime_abc"] {
            XCTAssertEqual(KeyboardViewController.repairedCustomKeyboardCode(bad), "limenum",
                           "known-bad custom keyboard \"\(bad)\" must be repaired")
        }
        XCTAssertEqual(KeyboardViewController.repairedCustomKeyboardCode(nil), "limenum",
                       "a missing custom keyboard value must be repaired")
    }

    // The repair must never override a keyboard the user deliberately picked.
    func testUserSelectedCustomKeyboardIsPreserved() {
        for selected in ["limenumsym", "cjnum", "computernum", "phone_simple", "arraynum"] {
            XCTAssertEqual(KeyboardViewController.repairedCustomKeyboardCode(selected), selected,
                           "user-selected keyboard \"\(selected)\" must be preserved")
        }
    }

    // The repaired code must resolve through the keyboard catalog to a layout that
    // is actually bundled. When #177 landed, "lime" named a layout iOS did not ship —
    // that was the original root cause. #191 ported the lime base faces, so "lime" now
    // loads; the repair stays because a legacy fallthrough value was never a deliberate
    // choice and Android's custom default is limenum.
    func testRepairedCustomKeyboardResolvesToABundledLayout() throws {
        XCTAssertNotNil(try? loadKeyLayoutFixture("lime_number"),
                        "limenum's imkb layout lime_number must be bundled")
        XCTAssertNotNil(try? loadKeyLayoutFixture("lime"),
                        "#191: the lime base layout ships now (LIME 預設鍵盤 / 許氏英文 number-row-off)")
    }

    // A Chinese IM may degrade to a generic Chinese composition keyboard, but must
    // never silently become the preference-driven English runtime keyboard.
    func testChineseLayoutCandidatesNeverIncludeEnglishRuntimeLayout() {
        XCTAssertEqual(
            KeyboardViewController.chineseLayoutCandidates(preferred: "lime_custom_missing"),
            ["lime_custom_missing", "lime_number"])
        XCTAssertEqual(
            KeyboardViewController.chineseLayoutCandidates(preferred: "lime_number"),
            ["lime_number"])
        XCTAssertFalse(
            KeyboardViewController.chineseLayoutCandidates(preferred: "lime_custom_missing")
                .contains("lime_abc"))
    }

    func testCangjieSemicolonKeyboardCodesForceSymbolMapping() {
        XCTAssertTrue(KeyboardViewController.hasSymbolMappingForKeyboard(false, keyboardId: "cj_semi"))
        XCTAssertTrue(KeyboardViewController.hasSymbolMappingForKeyboard(false, keyboardId: "cj_num_semi"))
        XCTAssertTrue(KeyboardViewController.hasSymbolMappingForKeyboard(false, keyboardId: "lime_cj_semi"))
        XCTAssertFalse(KeyboardViewController.hasSymbolMappingForKeyboard(false, keyboardId: "cjnum"))
        XCTAssertTrue(KeyboardViewController.hasSymbolMappingForKeyboard(true, keyboardId: "cjnum"))
    }

    // A fullwidth-punctuation cell (slim advance) must still get a Han-sized
    // tap target: one em (font point size) + both side pads. Regression guard
    // for the auto-Chinese-punc strip touch-area bug (docs/AUTO_CHINESE_PUNC.md,
    // docs/CANDI_LAYOUT.md §1).
    func testCandidateCellWidthFlooredAtOneEmPlusSidePads() {
        XCTAssertEqual(
            CandidateBarView.minCandidateCellWidth(fontPointSize: 26, hPad: 10),
            46, accuracy: 0.001,
            "26pt em + 2×10pt pad — narrow punctuation must tap as wide as a Han char")
        // Floor scales with font size (font_size pref) and idiom hPad.
        XCTAssertEqual(
            CandidateBarView.minCandidateCellWidth(fontPointSize: 28, hPad: 14),
            56, accuracy: 0.001)
    }

    func testCandidateBarReusesButtonsAndRefreshesTitlesAndHighlight() {
        let bar = CandidateBarView(frame: CGRect(x: 0, y: 0, width: 390, height: 48))
        let first = [
            Mapping(id: 0, code: "ab", word: "ab", score: 0, baseScore: 0,
                    recordType: Mapping.RecordType.composingCode),
            Mapping(id: 1, code: "ab", word: "明", score: 0, baseScore: 0),
            Mapping(id: 2, code: "li", word: "力", score: 0, baseScore: 0),
        ]
        bar.setCandidates(first, selectedIndex: 0)
        let originalButtons = candidateButtons(in: bar)

        XCTAssertEqual(originalButtons.map { $0.title(for: .normal) }, ["ab", "明", "力"])
        XCTAssertFalse(originalButtons[0].pillView.backgroundColor?.isEqual(UIColor.clear) ?? true)

        let shorter = [
            Mapping(id: 3, code: "xy", word: "xy", score: 0, baseScore: 0,
                    recordType: Mapping.RecordType.composingCode),
            Mapping(id: 4, code: "xy", word: "新", score: 0, baseScore: 0),
        ]
        bar.setCandidates(shorter, selectedIndex: 1)
        let shorterButtons = candidateButtons(in: bar)

        XCTAssertEqual(shorterButtons.count, 2)
        XCTAssertTrue(shorterButtons[0] === originalButtons[0])
        XCTAssertTrue(shorterButtons[1] === originalButtons[1])
        XCTAssertNil(originalButtons[2].superview)
        XCTAssertEqual(shorterButtons.map { $0.title(for: .normal) }, ["xy", "新"])
        XCTAssertEqual(shorterButtons.map(\.tag), [0, 1])
        XCTAssertTrue(shorterButtons[0].pillView.backgroundColor?.isEqual(UIColor.clear) ?? false)
        XCTAssertFalse(shorterButtons[1].pillView.backgroundColor?.isEqual(UIColor.clear) ?? true)

        let longer = shorter + [
            Mapping(id: 5, code: "za", word: "再", score: 0, baseScore: 0),
            Mapping(id: 6, code: "jian", word: "見", score: 0, baseScore: 0),
        ]
        bar.setCandidates(longer, selectedIndex: 2)
        let longerButtons = candidateButtons(in: bar)

        XCTAssertEqual(longerButtons.count, 4)
        XCTAssertTrue(longerButtons[0] === shorterButtons[0])
        XCTAssertTrue(longerButtons[1] === shorterButtons[1])
        XCTAssertEqual(longerButtons.map { $0.title(for: .normal) }, ["xy", "新", "再", "見"])
        XCTAssertEqual(longerButtons.map(\.tag), [0, 1, 2, 3])
        XCTAssertTrue(longerButtons[1].pillView.backgroundColor?.isEqual(UIColor.clear) ?? false)
        XCTAssertFalse(longerButtons[2].pillView.backgroundColor?.isEqual(UIColor.clear) ?? true)
    }

    // #157: hamburger reverse-lookup selection must be immediate and persistent. Every keyboard
    // consumer (runtime commit, menu label, picker) reads hotReverseLookup(for:), which must let a
    // hot-store value win over a stale cold App Group value, and seed once from cold when hot absent.
    func testHotReverseLookupWinsOverStaleColdAndSeedsOnceWhenAbsent() {
        let controller = KeyboardViewController()
        let im = "rl157test"                       // distinctive nick so no real IM key collides
        let key = "\(im)_im_reverselookup"
        let hot = UserDefaults.standard
        let cold = UserDefaults(suiteName: LIMEPreferenceManager.suiteName)
        defer { hot.removeObject(forKey: key); cold?.removeObject(forKey: key) }

        // Hot value present → wins over an older cold value (the #157 "not immediate" case).
        cold?.set("cangjie", forKey: key)
        hot.set("dayi", forKey: key)
        XCTAssertEqual(controller.hotReverseLookup(for: im), "dayi")

        // Hot absent → seed once from cold, then cold is never consulted again for this key.
        hot.removeObject(forKey: key)
        cold?.set("array30", forKey: key)
        XCTAssertEqual(controller.hotReverseLookup(for: im), "array30")   // seeded from cold
        cold?.set("phonetic", forKey: key)                               // later cold change
        XCTAssertEqual(controller.hotReverseLookup(for: im), "array30")   // hot still wins
    }

    /// The settings page shows 智慧組詞 as on until the user touches the switch. The keyboard must do the same.
    func testKeyboardReadsMissingSmartInputAsTheSettingsPage() throws {
        let stored = try XCTUnwrap(UserDefaults(suiteName: LIMEPreferenceManager.suiteName))
        let key = "smart_chinese_input", saved = stored.object(forKey: key)
        defer { stored.set(saved, forKey: key) }
        let searchServer = SearchServer(db: SpyLimeDB())
        let controller = KeyboardViewController()
        controller._testConfigureDeclaredEndkeyPath(imkeys: "", limeendkey: "", composing: "",
                                                    candidateBar: CandidateBarView(), searchServer: searchServer)
        for (value, expected) in [(nil, true), (false, false), (true, true)] as [(Bool?, Bool)] {
            stored.removeObject(forKey: key)
            if let value { stored.set(value, forKey: key) }
            controller._testLoadSettings()
            XCTAssertEqual(searchServer.smartChineseInput, expected, "stored: \(String(describing: value))")
            XCTAssertEqual(LIMEPreferenceManager(defaults: stored).smartChineseInput, expected)
        }
    }

    func testETEN41LayoutPickerAndPhoneticTypeUseSameRemap() {
        for value in ["phoneticet41", "et_41"] {
            let type = KeyboardViewController.phoneticPreferenceType(value)
            XCTAssertEqual(type, "et_41")
            XCTAssertEqual(KeyboardViewController.phoneticVisibleLayoutId(
                for: type, persistedLayoutId: "lime_number"), "lime_et_41")
        }
        for value in ["hsu", "et26", "standard", "eten26_symbol"] {
            XCTAssertEqual(KeyboardViewController.phoneticPreferenceType(value), value)
        }
    }

    // #156: Phonetic et41 must resolve directly to the ETEN 41-key layout. #191: English
    // ETEN26/HSU variants must retain their persisted lime/limenum layout; only the explicit
    // symbol variants (and legacy et26 spelling) use dedicated symbol-face layouts.
    func testPhoneticVisibleLayoutSeparatesEnglishAndSymbolVariants() {
        XCTAssertEqual(
            KeyboardViewController.phoneticVisibleLayoutId(
                for: "et_41", persistedLayoutId: "lime_phonetic"),
            "lime_et_41")
        XCTAssertEqual(
            KeyboardViewController.phoneticVisibleLayoutId(
                for: "eten", persistedLayoutId: "lime_phonetic"),
            "lime_et_41")
        XCTAssertEqual(
            KeyboardViewController.phoneticVisibleLayoutId(
                for: "eten26", persistedLayoutId: "lime_number"),
            "lime_number")
        XCTAssertEqual(
            KeyboardViewController.phoneticVisibleLayoutId(
                for: "eten26_symbol", persistedLayoutId: "lime_number"),
            "lime_et26")
        XCTAssertEqual(
            KeyboardViewController.phoneticVisibleLayoutId(
                for: "et26", persistedLayoutId: "lime_number"),
            "lime_et26")
        XCTAssertEqual(
            KeyboardViewController.phoneticVisibleLayoutId(
                for: "hsu", persistedLayoutId: "lime_number"),
            "lime_number")
        XCTAssertEqual(
            KeyboardViewController.phoneticVisibleLayoutId(
                for: "hsu_symbol", persistedLayoutId: "lime_number"),
            "lime_hsu")
        XCTAssertEqual(
            KeyboardViewController.phoneticVisibleLayoutId(
                for: "standard", persistedLayoutId: "lime_phonetic"),
            "lime_phonetic")
    }

    private func testLayout(id: String, regularRows: Int) -> LimeKeyLayout {
        let regular = KeyRow(keys: [KeyDef(code: 97, label: "a", widthPercent: 100)])
        let bottom = KeyRow(keys: [KeyDef(code: LimeKeyCode.space.rawValue, label: "space", widthPercent: 100)],
                            isBottomRow: true)
        return LimeKeyLayout(id: id, rows: Array(repeating: regular, count: regularRows) + [bottom])
    }

    private func candidateButtons(in view: UIView) -> [CandidateButton] {
        var result: [CandidateButton] = []
        func walk(_ node: UIView) {
            if let button = node as? CandidateButton {
                result.append(button)
            }
            node.subviews.forEach(walk)
        }
        walk(view)
        return result
    }

    private func loadKeyLayoutFixture(_ layoutID: String) throws -> LimeKeyLayout {
        let fixture = try loadKeyboardLayoutFixture(layoutID)
        let rows = fixture.rows.map { row in
            KeyRow(keys: row.keys.map { key in
                KeyDef(code: key.code,
                       label: key.label,
                       sublabel: key.sublabel,
                       widthPercent: CGFloat(key.widthPercent),
                       longPressCode: key.longPressCode ?? 0)
            }, isBottomRow: row.isBottomRow)
        }
        return LimeKeyLayout(id: layoutID, rows: rows)
    }

}

/// A text field for a keyboard controller that has no host app.
private final class TextProxy: NSObject, UITextDocumentProxy {
    var text: String
    init(_ text: String) { self.text = text }

    /// Gives this one controller a subclass whose proxy is this object, as key-value observing does.
    func attach(to controller: KeyboardViewController) {
        let name = "KeyboardViewController_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let selector = #selector(getter: UIInputViewController.textDocumentProxy)
        guard let subclass = objc_allocateClassPair(object_getClass(controller)!, name, 0),
              let getter = class_getInstanceMethod(UIInputViewController.self, selector) else {
            return XCTFail("no subclass")
        }
        let proxy: @convention(block) (AnyObject) -> AnyObject = { _ in self }
        class_addMethod(subclass, selector, imp_implementationWithBlock(proxy), method_getTypeEncoding(getter))
        objc_registerClassPair(subclass)
        object_setClass(controller, subclass)
    }

    var documentContextBeforeInput: String? { text }
    var documentContextAfterInput: String? { "" }
    var selectedText: String? { nil }
    var documentInputMode: UITextInputMode? { nil }
    let documentIdentifier = UUID()
    var isSecureTextEntry = false
    var hasText: Bool { !text.isEmpty }
    func adjustTextPosition(byCharacterOffset offset: Int) {}
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
    func unmarkText() {}
    func insertText(_ text: String) { self.text += text }
    func deleteBackward() { text = String(text.dropLast()) }
}
