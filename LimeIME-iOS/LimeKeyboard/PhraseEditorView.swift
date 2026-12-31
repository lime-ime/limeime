/*
 *
 *  *
 *  **    Copyright 2026, The LimeIME Open Source Project
 *  **
 *  **    Project Url: http://github.com/lime-ime/limeime/
 *  **                 http://android.toload.net/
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

import UIKit

/// 記住新詞, over the keys: the characters of the phrase, − and ＋ for its length, and the other characters with the same keys for a correction.
/// It writes nothing itself.
final class PhraseEditorView: UIView {
    typealias Unit = LimePhrases.Unit

    /// The units that the user wants to keep, and the characters of the text before the change
    var onSave: (([Unit], String) -> Void)?
    var onCancel: (() -> Void)?
    /// Gives the characters with the same keys, on the main thread and maybe later.
    var charactersLike: ((Unit, @escaping ([Unit]) -> Void) -> Void)?

    static let lengths = 2...8
    private let all: [Unit]
    private(set) var units: [Unit]
    private var count: Int
    /// The user corrects this character of `shown`.
    private(set) var selected = 0
    private let phrase = UIStackView(), others = UIStackView(), scroll = UIScrollView()
    private let shorter = UIButton(type: .system), longer = UIButton(type: .system)
    let save = UIButton(type: .system)
    private let message = UILabel()
    private let isCommitted: Bool

    var shown: [Unit] { Array(units.suffix(count)) }

    /// - Parameters:
    ///   - units: the last characters that the user typed, the newest one last
    ///   - count: so many of them are in the phrase at the start
    ///   - isCommitted: the text is already in the application, so a correction changes it there too
    init(units: [Unit], count: Int, isCommitted: Bool) {
        (all, self.units, self.isCommitted) = (units, units, isCommitted)
        self.count = min(max(count, Self.lengths.lowerBound), units.count, Self.lengths.upperBound)
        super.init(frame: .zero)
        accessibilityIdentifier = "lime_phrase_editor"
        backgroundColor = .systemBackground
        layer.cornerRadius = LayoutMetrics.InlineMenu.cornerRadius
        clipsToBounds = true
        phrase.spacing = 6
        others.spacing = 4
        scroll.showsHorizontalScrollIndicator = false
        scroll.addSubview(others)
        message.font = .systemFont(ofSize: 14)
        message.textColor = .secondaryLabel
        message.numberOfLines = 2
        for (button, title, label) in [(shorter, "−", "減少一字"), (longer, "＋", "增加一字")] {
            button.setTitle(title, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 26)
            button.accessibilityLabel = label
        }
        shorter.addAction(UIAction { [weak self] _ in self?.change(by: -1) }, for: .touchUpInside)
        longer.addAction(UIAction { [weak self] _ in self?.change(by: 1) }, for: .touchUpInside)
        save.titleLabel?.font = .boldSystemFont(ofSize: 18)
        save.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onSave?(self.shown, self.all.suffix(self.count).map(\.character).joined())
        }, for: .touchUpInside)
        let cancel = UIButton(type: .system)
        cancel.setTitle("取消", for: .normal)
        cancel.titleLabel?.font = .systemFont(ofSize: 18)
        cancel.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)

        let top = UIStackView(arrangedSubviews: [phrase, UIView(), shorter, longer]), bottom = UIStackView(arrangedSubviews: [cancel, save])
        top.spacing = 12
        bottom.distribution = .fillEqually
        let rows = UIStackView(arrangedSubviews: [top, scroll, message, bottom])
        rows.axis = .vertical
        rows.spacing = 6
        for view in [rows, others] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(rows)
        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: topAnchor, constant: 8), rows.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            rows.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), rows.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            top.heightAnchor.constraint(equalToConstant: 48), scroll.heightAnchor.constraint(equalToConstant: 48), bottom.heightAnchor.constraint(equalToConstant: 48),
            others.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor), others.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            others.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            others.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            others.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        update()
    }

    required init?(coder: NSCoder) { fatalError("only in code") }

    /// − removes characters from the front, and ＋ adds older ones.
    func change(by step: Int) {
        let new = count + step
        guard Self.lengths.contains(new), new <= units.count else { return }
        count = new
        selected = min(max(selected + step, 0), new - 1)
        update()
    }

    func select(_ place: Int) {
        guard shown.indices.contains(place) else { return }
        selected = place
        update()
    }

    /// The user corrects the selected character.
    func replace(with unit: Unit) {
        units[units.count - count + selected] = unit
        update()
    }

    private func update() {
        func button(_ unit: Unit, isOn: Bool, _ action: @escaping () -> Void) -> UIButton {
            let button = UIButton(type: .system)
            button.setTitle(unit.character, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 24)
            button.setTitleColor(.label, for: .normal)
            button.backgroundColor = isOn ? .systemFill : .clear
            button.layer.cornerRadius = 6
            button.accessibilityTraits = isOn ? [.button, .selected] : .button
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
            button.addAction(UIAction { _ in action() }, for: .touchUpInside)
            return button
        }
        phrase.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, unit) in shown.enumerated() { phrase.addArrangedSubview(button(unit, isOn: i == selected) { [weak self] in self?.select(i) }) }
        shorter.isEnabled = count > Self.lengths.lowerBound
        longer.isEnabled = count < min(units.count, Self.lengths.upperBound)
        let isChanged = shown.map(\.character) != all.suffix(count).map(\.character)
        save.setTitle(isCommitted && isChanged ? "改成並記住" : "記住", for: .normal)
        // Other characters need no code, for example 3C in 3C店.
        let missing = shown.first { $0.key.isEmpty && LimePhrases.hasChinese($0.character) }?.character
        save.isEnabled = missing == nil
        message.text = missing.map { "「\($0)」在目前的輸入法沒有字碼，無法記住" }
        message.isHidden = missing == nil

        others.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let wanted = shown[selected]
        charactersLike?(wanted) { [weak self] list in
            guard let self, self.shown[self.selected] == wanted else { return }
            self.others.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for unit in list { self.others.addArrangedSubview(button(unit, isOn: unit == wanted) { [weak self] in self?.replace(with: unit) }) }
        }
    }

    /// After `charactersLike` is set
    func start() { update() }
}

/// 編輯字碼, over the keys: the codes of one word in the present table. The user types a new code with the keys of this panel. It writes
/// nothing itself.
final class CodeEditorView: UIView {
    /// The old code and the new one. No old code adds, and no new code removes.
    var onChange: ((String?, String?) -> Void)?
    var onClose: (() -> Void)?

    private enum Step: Equatable {
        case list
        case typing(old: String?)
        case asking(code: String)
    }

    private let word: String, codes: [String], keys: [(key: String, name: String, cap: String)], canChange: Bool
    private var step = Step.list
    private(set) var typed = ""
    private let rows = UIStackView(), scroll = UIScrollView()

    init(word: String, codes: [String], keys: [(key: String, name: String, cap: String)], canChange: Bool) {
        (self.word, self.codes, self.keys, self.canChange) = (word, codes, keys, canChange)
        super.init(frame: .zero)
        accessibilityIdentifier = "lime_code_editor"
        backgroundColor = .systemBackground // It covers all of the keys, so it has square corners.
        clipsToBounds = true
        rows.axis = .vertical
        rows.spacing = 6
        for view in [scroll, rows] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(scroll)
        scroll.addSubview(rows)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 8), scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            rows.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor), rows.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            rows.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            rows.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
        update()
    }

    required init?(coder: NSCoder) { fatalError("only in code") }

    /// The names of the code, and the keys of the user for it if they differ. 許氏 and 倚天 26 have the names only.
    private func shown(_ code: String) -> String {
        let byCode = Dictionary(keys.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let names = code.map { byCode[String($0)]?.name ?? String($0) }.joined()
        let caps = code.map { byCode[String($0)]?.cap ?? String($0) }.joined()
        return caps.isEmpty || caps == names ? names : "\(names)（\(caps)）"
    }

    private func button(_ title: String, isOn: Bool = true, _ action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 18)
        button.isEnabled = isOn
        button.heightAnchor.constraint(equalToConstant: 40).isActive = true
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func label(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 17)
        label.numberOfLines = 0
        return label
    }

    private func row(_ views: [UIView], isEven: Bool = false) -> UIStackView {
        let row = UIStackView(arrangedSubviews: views)
        row.spacing = 12
        if isEven { row.distribution = .fillEqually }
        return row
    }

    private func go(_ next: Step) {
        step = next
        if case let .typing(old) = next { typed = old ?? "" }
        update()
    }

    private func setTyped(_ text: String) {
        typed = text
        update()
    }

    private func update() {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch step {
        case .list:
            rows.addArrangedSubview(row([label("編輯字碼「\(word)」"), UIView(), button("關閉") { [weak self] in self?.onClose?() }]))
            if !canChange { rows.addArrangedSubview(label("開啟完整取用以編輯字碼")) }
            for code in codes {
                rows.addArrangedSubview(row([label(shown(code)), UIView(),
                                             button("修改", isOn: canChange) { [weak self] in self?.go(.typing(old: code)) },
                                             button("移除", isOn: canChange) { [weak self] in self?.go(.asking(code: code)) }]))
            }
            rows.addArrangedSubview(button("＋ 新增字碼", isOn: canChange) { [weak self] in self?.go(.typing(old: nil)) })
        case let .asking(code):
            rows.addArrangedSubview(label("移除字碼「\(shown(code))」？\n「\(word)」不再以此字碼出現。"))
            rows.addArrangedSubview(row([button("取消") { [weak self] in self?.go(.list) },
                                         button("移除") { [weak self] in self?.onChange?(code, nil) }], isEven: true))
        case let .typing(old):
            rows.addArrangedSubview(label("\(word)　字碼：\(shown(typed))"))
            let isNew = !typed.trimmingCharacters(in: .whitespaces).isEmpty && !codes.contains(typed)
            rows.addArrangedSubview(row([button("取消") { [weak self] in self?.go(.list) },
                                         button("⌫", isOn: !typed.isEmpty) { [weak self] in self.map { $0.setTyped(String($0.typed.dropLast())) } },
                                         button("儲存", isOn: isNew) { [weak self] in self.map { $0.onChange?(old, $0.typed) } }], isEven: true))
            for start in stride(from: 0, to: keys.count, by: 9) {
                var cells: [UIView] = keys[start..<min(start + 9, keys.count)].map { key in
                    let isOneLine = key.cap.isEmpty || key.cap == key.name
                    let cell = button(isOneLine ? key.name : "\(key.name)\n\(key.cap)") { [weak self] in self.map { $0.setTyped($0.typed + key.key) } }
                    if !isOneLine {
                        cell.titleLabel?.numberOfLines = 2
                        cell.titleLabel?.textAlignment = .center
                        cell.titleLabel?.font = .systemFont(ofSize: 14)
                    }
                    cell.accessibilityIdentifier = "lime_code_key_\(key.key)"
                    cell.titleLabel?.adjustsFontSizeToFitWidth = true
                    cell.backgroundColor = .secondarySystemFill
                    cell.layer.cornerRadius = 6
                    return cell
                }
                while cells.count < 9 { cells.append(UIView()) }
                let line = row(cells, isEven: true)
                line.spacing = 4
                rows.addArrangedSubview(line)
            }
        }
    }
}
