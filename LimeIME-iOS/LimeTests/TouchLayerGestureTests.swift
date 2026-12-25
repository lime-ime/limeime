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
import CoreGraphics
import UIKit

final class TouchLayerGestureTests: XCTestCase {

    func testPopupDetectorResolvesDirectHitAndTopEdgeTolerance() {
        let first = KeyDef(code: 224, label: "à")
        let second = KeyDef(code: 225, label: "á")
        let targets = [
            PopupKeyHitTarget(keyDef: first, frame: CGRect(x: 0, y: 0, width: 40, height: 44)),
            PopupKeyHitTarget(keyDef: second, frame: CGRect(x: 44, y: 0, width: 40, height: 44)),
        ]
        let detector = PopupKeyDetector(targets: targets, slideAllowance: 10)

        XCTAssertEqual(detector.key(at: CGPoint(x: 64, y: 22)), second)
        XCTAssertEqual(detector.key(at: CGPoint(x: 64, y: -13)), second)
        XCTAssertNil(detector.key(at: CGPoint(x: 64, y: -16)))
    }

    func testSwipeClassifierReturnsLeftRightOrNone() {
        let bounds = CGSize(width: 320, height: 216)
        let threshold: CGFloat = 500

        XCTAssertEqual(KeyboardSwipeClassifier.classify(delta: CGSize(width: -190, height: 12),
                                                        velocity: CGVector(dx: -900, dy: 80),
                                                        endingVelocity: CGVector(dx: -300, dy: 20),
                                                        bounds: bounds,
                                                        velocityThreshold: threshold),
                       .left)
        XCTAssertEqual(KeyboardSwipeClassifier.classify(delta: CGSize(width: 190, height: -10),
                                                        velocity: CGVector(dx: 900, dy: -40),
                                                        endingVelocity: CGVector(dx: 300, dy: -20),
                                                        bounds: bounds,
                                                        velocityThreshold: threshold),
                       .right)
        XCTAssertEqual(KeyboardSwipeClassifier.classify(delta: CGSize(width: 190, height: 210),
                                                        velocity: CGVector(dx: 900, dy: 950),
                                                        endingVelocity: CGVector(dx: 300, dy: 200),
                                                        bounds: bounds,
                                                        velocityThreshold: threshold),
                       .none)
    }

    func testSwipeEligibilityRejectsRepeatableAndModifierKeys() {
        let letter = KeyDef(code: 97, label: "a")
        let delete = KeyDef(code: LimeKeyCode.delete.rawValue,
                            icon: "delete.left",
                            isRepeatable: true,
                            isModifier: true)
        let shift = KeyDef(code: LimeKeyCode.shift.rawValue,
                           icon: "shift",
                           isModifier: true)

        XCTAssertTrue(KeyboardView.canClassifySwipe(behaviorIsPlain: true, keyDef: letter))
        XCTAssertFalse(KeyboardView.canClassifySwipe(behaviorIsPlain: false, keyDef: letter))
        XCTAssertFalse(KeyboardView.canClassifySwipe(behaviorIsPlain: true, keyDef: delete))
        XCTAssertFalse(KeyboardView.canClassifySwipe(behaviorIsPlain: true, keyDef: shift))
    }

    func testPopupPointConvertsFromLayerSpaceToKeyboardSpace() {
        let keyboard = KeyboardView(layout: LimeKeyLayout(id: "popup_conversion_test", rows: []))
        keyboard.frame = CGRect(x: 0, y: 0, width: 320, height: 216)
        let layer = UIView(frame: CGRect(x: 48, y: 72, width: 160, height: 44))
        keyboard.addSubview(layer)

        XCTAssertEqual(keyboard.popupKeyboardPoint(fromLayerPoint: CGPoint(x: 12, y: 8), in: layer),
                       CGPoint(x: 60, y: 80))
    }

    func testPopupBaseSizeUsesRenderedModalKeySize() {
        let layout = LimeKeyLayout(id: "popup_width_test", rows: [
            KeyRow(keys: [
                KeyDef(code: 97, label: "a", widthPercent: 10),
                KeyDef(code: 98, label: "b", widthPercent: 10),
                KeyDef(code: LimeKeyCode.space.rawValue, label: "space", widthPercent: 30),
                KeyDef(code: LimeKeyCode.delete.rawValue, widthPercent: 15,
                       icon: "delete.left", isRepeatable: true, isModifier: true),
            ])
        ])
        let keyboard = KeyboardView(layout: layout)
        keyboard.frame = CGRect(x: 0, y: 0, width: 320, height: 64)
        keyboard.layoutIfNeeded()

        let layer = keyTouchLayers(in: keyboard)[0]
        let keys = layer.accessibilityElements as? [UIButton]
        let normalKeySize = keyboard.normalKeySize
        XCTAssertEqual(normalKeySize, keys?.first?.bounds.size ?? .zero)
        XCTAssertNotEqual(normalKeySize.width, keys?[2].bounds.width)

        let popup = PopupKeyboardView(
            layout: LimeKeyLayout(id: "popup", rows: [KeyRow(keys: [KeyDef(code: 224, label: "à")])]),
            baseKeySize: normalKeySize)
        XCTAssertEqual(popup.subviews.first?.bounds.size ?? .zero, normalKeySize)
    }

    func testRepeatCancelsWhenRepeatableKeyAndLetterAreDown() {
        let delete = makeKey(label: "delete", code: LimeKeyCode.delete.rawValue,
                             isRepeatable: true, isModifier: true)
        let letter = makeKey(label: "a", code: 97, isRepeatable: false, isModifier: false)
        let shift = makeKey(label: "shift", code: LimeKeyCode.shift.rawValue,
                            isRepeatable: false, isModifier: true)

        XCTAssertTrue(TouchTracker.shouldCancelRepeat(trackers: [
            TouchTracker(downKey: delete),
            TouchTracker(downKey: letter),
        ]))
        XCTAssertFalse(TouchTracker.shouldCancelRepeat(trackers: [
            TouchTracker(downKey: delete),
            TouchTracker(downKey: shift),
        ]))
    }

    func testSpaceTrackerDoesNotSwitchToNeighbor() {
        let space = KeyModel(frame: CGRect(x: 0, y: 0, width: 80, height: 40),
                             codes: [LimeKeyCode.space.rawValue],
                             primaryLabel: "space",
                             secondaryLabel: "",
                             isRepeatable: false,
                             isModifier: false,
                             hasPopup: false,
                             isDualRow: false,
                             isSpace: true)
        let letter = makeKey(label: "a", code: 97, isRepeatable: false, isModifier: false)
        let shiftedLetter = KeyModel(frame: letter.frame.offsetBy(dx: 88, dy: 0),
                                     codes: letter.codes,
                                     primaryLabel: letter.primaryLabel,
                                     secondaryLabel: letter.secondaryLabel,
                                     isRepeatable: false,
                                     isModifier: false,
                                     hasPopup: false,
                                     isDualRow: false,
                                     isSpace: false)
        let detector = KeyDetector(keys: [space, shiftedLetter], proximityThreshold: 80)
        var tracker = TouchTracker(downKey: space)

        XCTAssertNil(tracker.move(to: shiftedLetter.frame.center, detector: detector, hysteresis: 8))
        XCTAssertEqual(tracker.currentKey, space)
    }

    func testPlainKeyPressesCommitOnBeganAndFlintUndoesPreviousCommit() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardView.swift"),
                                encoding: .utf8)

        let commitRange = try XCTUnwrap(source.range(
            of: #"private func shouldCommitPlainKeyOnBegan\(_ keyDef: KeyDef\) -> Bool \{\s*ownerTouchBehavior\(for: keyDef\) == \.plain\s*\}"#,
            options: .regularExpression))
        let commitSource = String(source[commitRange])
        XCTAssertFalse(commitSource.contains("isRepeatable"))
        XCTAssertFalse(commitSource.contains("isModifier"))

        let endRange = try XCTUnwrap(source.range(
            of: #"private func endPlainKeyTouch\(button: KeyButton, keyDef: KeyDef\) \{[\s\S]*?releasePlainKeyTouch\(button: button, keyDef: keyDef\)\s*\}"#,
            options: .regularExpression))
        XCTAssertFalse(String(source[endRange]).contains("didPress"))

        let moveRange = try XCTUnwrap(source.range(
            of: #"plainTouchTargets\[touchID\] = newTarget[\s\S]*?beginPlainKeyTouch\(button: newTarget\.button, keyDef: newTarget\.keyDef\)"#,
            options: .regularExpression))
        let moveSource = String(source[moveRange])
        let undoRange = try XCTUnwrap(moveSource.range(of: "delegate?.keyboardView(self, didPress: flintUndoKeyDef())"))
        let beginRange = try XCTUnwrap(moveSource.range(of: "beginPlainKeyTouch(button: newTarget.button, keyDef: newTarget.keyDef)"))
        XCTAssertLessThan(undoRange.lowerBound, beginRange.lowerBound)
    }

    func testPlainFlintLandingOnPopupKeyTransitionsToSharedPopupOpenPath() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardView.swift"),
                                encoding: .utf8)

        let preMoveRange = try XCTUnwrap(source.range(
            of: #"guard var tracker = touchTrackers\[touchID\] else \{ continue \}[\s\S]*?_ = tracker\.move\(to: point,"#,
            options: .regularExpression))
        let preMoveSource = String(source[preMoveRange])

        let popupLandingRange = try XCTUnwrap(preMoveSource.range(
            of: #"if let landing = context\.detector\.keyAt\(point, movingFrom: tracker\.currentKey, hysteresis: context\.hysteresis\),\s*landing\.hasPopup,\s*landing != tracker\.currentKey,\s*let popupTarget = plainTouchTarget\(for: landing, in: context\) \{[\s\S]*?beginFlintPopup\(touchID: touchID, point: point, layer: layer,[\s\S]*?previousTarget: plainTouchTargets\[touchID\], popupTarget: popupTarget\)[\s\S]*?continue\s*\}"#,
            options: .regularExpression))
        XCTAssertTrue(String(preMoveSource[popupLandingRange]).contains("landing.hasPopup"))

        XCTAssertTrue(source.contains("private func openPopup(touchID: ObjectIdentifier, state: inout OwnerTouchState)"))
        XCTAssertEqual(source.components(separatedBy: "openPopup(touchID: touchID, state: &state)").count - 1, 2)
    }

    func testKeyTouchLayerOwnsHitTesting() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardView.swift"),
                                encoding: .utf8)

        XCTAssertTrue(source.contains("override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView?"))
        XCTAssertTrue(source.contains("return self"))
        XCTAssertTrue(source.contains("override func draw(_ rect: CGRect) {}"))
    }

    func testIndentedRowTouchLayerSpansFullKeyboardWidthSoEdgeTapsResolve() throws {
        // #gap: an indented (<100%) row's touch surface must still span the FULL keyboard width,
        // so a near-miss on the outer edge/corner of its first/last key lands inside the layer and
        // proximity resolves it to the edge key — instead of dropping in dead margin whitespace
        // ("edge corner of key triggers nothing"). The keys themselves stay visually centered.
        let layout = LimeKeyLayout(id: "indented_row_test", rows: [
            KeyRow(keys: [KeyDef(code: 97, label: "a", widthPercent: 100)]),   // full-width row
            KeyRow(keys: [KeyDef(code: 98, label: "b", widthPercent: 50)]),    // indented row (50%)
        ])
        let keyboard = KeyboardView(layout: layout)
        keyboard.frame = CGRect(x: 0, y: 0, width: 320, height: 128)
        keyboard.layoutIfNeeded()

        let layers = keyTouchLayers(in: keyboard)
        XCTAssertEqual(layers.count, 2)
        for layer in layers {
            XCTAssertEqual(layer.bounds.width, keyboard.bounds.width, accuracy: 0.5,
                           "every row's touch layer must span the full keyboard width (no dead side margin)")
        }

        // The indented row's key still renders centered — narrower than the full-width layer and
        // inset from the left edge — so only the touch surface grew, not the visual layout.
        let indentedLayer = layers[1]
        let key = try XCTUnwrap(indentedLayer.subviews.first { $0 is UIButton && $0.bounds.width > 0 })
        XCTAssertLessThan(key.bounds.width, indentedLayer.bounds.width)
        XCTAssertGreaterThan(key.frame.minX, 1.0, "indented key stays centered, not flush to the layer edge")
    }

    func testKeyTouchLayerAccessibilityElementsExposeVisibleKeysAndActivateThroughOwner() throws {
        let layout = LimeKeyLayout(id: "accessibility_test", rows: [
            KeyRow(keys: [
                KeyDef(code: 97, label: "a", widthPercent: 20),
                KeyDef(code: LimeKeyCode.space.rawValue, label: "space", widthPercent: 40),
                KeyDef(code: LimeKeyCode.delete.rawValue, widthPercent: 20,
                       icon: "delete.left", isRepeatable: true, isModifier: true),
                KeyDef(code: LimeKeyCode.shift.rawValue, widthPercent: 20,
                       icon: "shift", isModifier: true),
            ])
        ])
        let keyboard = KeyboardView(layout: layout)
        let delegate = RecordingKeyboardDelegate()
        keyboard.delegate = delegate
        keyboard.frame = CGRect(x: 0, y: 0, width: 320, height: 64)
        keyboard.layoutIfNeeded()

        let layer = try XCTUnwrap(keyTouchLayers(in: keyboard).first)
        let elements = try XCTUnwrap(layer.accessibilityElements as? [UIButton])
        XCTAssertEqual(elements.map(\.accessibilityLabel), ["a", "space", "delete", "shift"])
        XCTAssertTrue(elements.allSatisfy { $0.accessibilityTraits == .keyboardKey })

        for label in ["space", "delete", "shift"] {
            let button = try XCTUnwrap(elements.first { $0.accessibilityLabel == label })
            XCTAssertTrue(button.accessibilityActivate())
        }
        XCTAssertEqual(delegate.pressedCodes, [
            LimeKeyCode.space.rawValue,
            LimeKeyCode.delete.rawValue,
            LimeKeyCode.shift.rawValue,
        ])

        let splitKeyboard = KeyboardView(layout: layout)
        splitKeyboard.splitMode = true
        splitKeyboard.frame = CGRect(x: 0, y: 0, width: 640, height: 64)
        splitKeyboard.layoutIfNeeded()
        // SPLIT_ONE_HAND_KB: the 40% space bar crosses the split border, so it is cut
        // and cloned onto the right half (Android parity) — one space per half.
        XCTAssertEqual(accessibilityLabels(in: splitKeyboard), ["a", "space", "space", "delete", "shift"])
    }

    func testSlideTypesTheSecondCharacterOfAKeyWithAPopup() throws {
        LayoutLoader.hostIsPad = true
        defer { LayoutLoader.hostIsPad = false }

        for id in ["lime_english_ipad", "lime_english_ipad_narrow", "lime_number_ipad", "lime_cj_ipad_narrow"] {
            let keyboard = try KeyboardUnderTouch(layout: layoutFixture(id))
            let period = try XCTUnwrap(keyboard.keys.first { $0.keyDef.code == 46 }, id)
            XCTAssertEqual(period.keyDef.longPressCode, 62, id)
            XCTAssertFalse(period.keyDef.popupKeyboard.isEmpty, id)

            XCTAssertEqual(keyboard.codes(slidingDown: 40, on: period), [62], "\(id): a slide types >")
            XCTAssertEqual(keyboard.codes(slidingDown: 0, on: period), [46], "\(id): a tap types .")
            XCTAssertEqual(keyboard.codes(slidingDown: 5, on: period), [46], "\(id): a tap that moves a little types .")
            XCTAssertEqual(keyboard.codes(slidingDown: 40, thenBackTo: 0, on: period), [46],
                           "\(id): a finger that comes back types .")
            XCTAssertEqual(keyboard.delegate.openedPopups, [], "\(id): neither a slide nor a tap opens the popup")

            XCTAssertEqual(keyboard.codes(slidingDown: 0, holding: 0.6, on: period), [], "\(id): a long press types nothing")
            XCTAssertEqual(keyboard.delegate.openedPopups, [46], "\(id): a long press opens the popup")
        }

        // The iPhone has no slide characters.
        LayoutLoader.hostIsPad = false
        let phone = try KeyboardUnderTouch(layout: layoutFixture("lime_english"))
        let period = try XCTUnwrap(phone.keys.first { $0.keyDef.code == 46 })
        XCTAssertEqual(phone.codes(slidingDown: 40, on: period), [46])
    }

    func testEverySecondCharacterOfTheIPadCanBeTypedWithASlide() throws {
        LayoutLoader.hostIsPad = true
        defer { LayoutLoader.hostIsPad = false }

        let folder = projectFileURL("LimeKeyboard/Layouts")
        let ids = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.contains("_ipad") && $0.hasSuffix(".json") }
            .map { String($0.dropLast(".json".count)) }
            .sorted()
        XCTAssertGreaterThan(ids.count, 60)

        var checked = 0
        var wrong: [String] = []
        for id in ids {
            let keyboard = try KeyboardUnderTouch(layout: layoutFixture(id))
            for key in keyboard.keys where key.keyDef.longPressCode > 0 {
                checked += 1
                let slide = keyboard.codes(slidingDown: 40, on: key)
                let tap = keyboard.codes(slidingDown: 0, on: key)
                if slide != [key.keyDef.longPressCode] || tap != [key.keyDef.code] {
                    wrong.append("\(id) \(key.keyDef.code): slide \(slide), tap \(tap)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 500)
        XCTAssertEqual(wrong, [])
    }

    private struct LayoutFixture: Decodable {
        struct Row: Decodable { let keys: [Key] }
        struct Key: Decodable {
            let code: Int
            let label: String
            let widthPercent: Double
            let icon: String
            let isRepeatable: Bool
            let isModifier: Bool
            let popupKeyboard: String
            let popupCharacters: String?
            let longPressCode: Int?
        }
        let rows: [Row]
    }

    private func layoutFixture(_ id: String) throws -> LimeKeyLayout {
        let data = try Data(contentsOf: projectFileURL("LimeKeyboard/Layouts/\(id).json"))
        let rows = try JSONDecoder().decode(LayoutFixture.self, from: data).rows
        return LimeKeyLayout(id: id, rows: rows.map { row in
            KeyRow(keys: row.keys.map {
                KeyDef(code: $0.code, label: $0.label, widthPercent: CGFloat($0.widthPercent), icon: $0.icon,
                       isRepeatable: $0.isRepeatable, isModifier: $0.isModifier,
                       longPressCode: $0.longPressCode ?? 0, popupKeyboard: $0.popupKeyboard,
                       popupCharacters: $0.popupCharacters ?? "")
            })
        })
    }

    private func projectFileURL(_ relativePath: String) -> URL {
        // Prefer the copy bundled into the test target — on Xcode Cloud the source
        // checkout is absent at test runtime, so #filePath resolves to a missing path.
        if let bundled = Bundle(for: type(of: self)).resourceURL?.appendingPathComponent(relativePath),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(relativePath)
    }

    private func makeKey(label: String,
                         code: Int,
                         isRepeatable: Bool,
                         isModifier: Bool) -> KeyModel {
        KeyModel(frame: CGRect(x: 0, y: 0, width: 40, height: 40),
                 codes: [code],
                 primaryLabel: label,
                 secondaryLabel: "",
                 isRepeatable: isRepeatable,
                 isModifier: isModifier,
                 hasPopup: false,
                 isDualRow: false,
                 isSpace: false)
    }

    private func keyTouchLayers(in view: UIView) -> [UIView] {
        view.subviews.flatMap { subview -> [UIView] in
            let current = String(describing: type(of: subview)) == "KeyTouchLayer" ? [subview] : []
            return current + keyTouchLayers(in: subview)
        }
    }

    private func accessibilityLabels(in keyboard: KeyboardView) -> [String?] {
        keyTouchLayers(in: keyboard).flatMap {
            ($0.accessibilityElements as? [UIButton])?.map(\.accessibilityLabel) ?? []
        }
    }
}

private extension CGRect {
    var center: CGPoint {
        CGPoint(x: midX, y: midY)
    }
}

private final class RecordingKeyboardDelegate: KeyboardViewDelegate {
    var pressedCodes: [Int] = []
    var openedPopups: [Int] = []

    func keyboardView(_ view: KeyboardView, didPress keyDef: KeyDef) {
        pressedCodes.append(keyDef.code)
    }

    func keyboardView(_ view: KeyboardView, didRelease keyDef: KeyDef) {}
    func keyboardView(_ view: KeyboardView, didUpdateShiftHoldActive active: Bool) {}
    func keyboardView(_ view: KeyboardView, didLongPress keyDef: KeyDef) {}
    func keyboardView(_ view: KeyboardView, didLongPressKey keyDef: KeyDef) {}
    func keyboardView(_ view: KeyboardView, didLongPressPopupKey keyDef: KeyDef, sourceRect: CGRect) {
        openedPopups.append(keyDef.code)
    }
    func keyboardView(_ view: KeyboardView, didReleasePopupKey keyDef: KeyDef, commit: Bool) {}
    func keyboardView(_ view: KeyboardView, showPreviewFor keyDef: KeyDef, keyRect: CGRect) {}
    func keyboardViewDismissPreview(_ view: KeyboardView) {}
    func keyboardView(_ view: KeyboardView, didMoveCaretBy steps: Int) {}
    func keyboardViewHasOpenPopup(_ view: KeyboardView) -> Bool { false }
    func keyboardView(_ view: KeyboardView, popupKeyAtKeyboardPoint point: CGPoint) -> KeyDef? { nil }
    func keyboardView(_ view: KeyboardView, highlightPopupKey keyDef: KeyDef?) {}
    func keyboardView(_ view: KeyboardView, didSelectPopupKey keyDef: KeyDef) {}
    func keyboardViewDidCancelPopupSlide(_ view: KeyboardView) {}
    func keyboardViewDidSwipeLeft(_ view: KeyboardView) {}
    func keyboardViewDidSwipeRight(_ view: KeyboardView) {}
}

/// A finger on the real key view: the touches go through the same functions as those of UIKit.
private final class KeyboardUnderTouch {
    struct Key {
        let keyDef: KeyDef
        let layer: UIView
        let center: CGPoint
    }

    private final class Finger: UITouch {
        var point = CGPoint.zero
        override func location(in view: UIView?) -> CGPoint { point }
    }

    let delegate = RecordingKeyboardDelegate()
    private(set) var keys: [Key] = []
    private let view: KeyboardView

    init(layout: LimeKeyLayout) throws {
        view = KeyboardView(layout: layout)
        view.delegate = delegate
        view.frame = CGRect(x: 0, y: 0, width: 1024, height: 64 * layout.rows.count)
        view.layoutIfNeeded()

        let layers = Self.touchLayers(in: view)
        XCTAssertEqual(layers.count, layout.rows.count, layout.id)
        for (layer, row) in zip(layers, layout.rows) {
            layer.layoutIfNeeded()
            // An empty space in a row is a plain button.
            let buttons = layer.subviews.filter { String(describing: type(of: $0)) == "KeyButton" }
                .sorted { $0.frame.minX < $1.frame.minX }
            let visible = row.keys.filter { !($0.code == 0 && $0.label.isEmpty && $0.icon.isEmpty) }
            XCTAssertEqual(buttons.count, visible.count, layout.id)
            for (button, keyDef) in zip(buttons, visible) {
                keys.append(Key(keyDef: keyDef, layer: layer, center: CGPoint(x: button.frame.midX, y: button.frame.midY)))
            }
        }
    }

    /// What one touch types. The finger can stay before it leaves.
    func codes(slidingDown distance: CGFloat, thenBackTo end: CGFloat? = nil, holding seconds: TimeInterval = 0,
               on key: Key) -> [Int] {
        delegate.pressedCodes = []
        let finger = Finger()
        finger.point = key.center
        key.layer.touchesBegan([finger], with: nil)
        var stops = [distance / 2, distance]
        if let end { stops.append(end) }
        for stop in stops where stop > 0 || end != nil {
            finger.point.y = key.center.y + stop
            key.layer.touchesMoved([finger], with: nil)
        }
        if seconds > 0 { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        key.layer.touchesEnded([finger], with: nil)
        return delegate.pressedCodes
    }

    private static func touchLayers(in view: UIView) -> [UIView] {
        view.subviews.flatMap { subview -> [UIView] in
            (String(describing: type(of: subview)) == "KeyTouchLayer" ? [subview] : []) + touchLayers(in: subview)
        }
    }
}
