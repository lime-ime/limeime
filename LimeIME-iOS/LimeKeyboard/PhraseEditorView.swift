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
