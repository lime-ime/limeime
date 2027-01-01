import AppKit
import CandidateUI
import LimeMacCore
import LimeIME
import SwiftUI

private typealias Picker = LimePicker

extension PreferenceKey {
    static let colorMode = "colorMode"
    static let fontName = "fontName"
    static let fontSize = "fontSize"

    static func color(_ color: CandidateColor) -> String { "candidateColor\(color.rawValue)" }
}

extension Preferences {
    /// Each input method has its own appearance, as in DIME 2.
    static func candidateStyle(from defaults: UserDefaults = .standard,
                               for method: InputMethod? = nil) -> CandidateStyle {
        let method = method ?? options(from: defaults).method
        func own(_ name: String) -> Any? { defaults.object(forKey: key(name, method)) }
        var style = CandidateStyle()
        style.mode = (own(PreferenceKey.colorMode) as? Int).flatMap(CandidateColorMode.init(rawValue:)) ?? .system
        for color in CandidateColor.allCases {
            if let value = own(PreferenceKey.color(color)) as? Int { style.custom[color] = value }
        }
        style.fontName = own(PreferenceKey.fontName) as? String ?? ""
        if let size = own(PreferenceKey.fontSize) as? Double, size > 0 { style.fontSize = size }
        return style
    }

    static func setFont(_ font: NSFont, for method: InputMethod, in defaults: UserDefaults = .standard) {
        // The system font has a private name that cannot be asked for again.
        let name = font.fontName.hasPrefix(".") ? "" : font.fontName
        defaults.set(name, forKey: key(PreferenceKey.fontName, method))
        defaults.set(Double(font.pointSize), forKey: key(PreferenceKey.fontSize, method))
    }

    /// 還原預設值: the rows of 外觀設定 of one method.
    static func resetAppearance(of method: InputMethod, in defaults: UserDefaults = .standard) {
        // Written, not removed: without its own value a method reads the one that all methods shared before.
        defaults.set(true, forKey: key(PreferenceKey.horizontal, method))
        let names = [PreferenceKey.colorMode, PreferenceKey.fontName, PreferenceKey.fontSize]
            + CandidateColor.allCases.map(PreferenceKey.color)
        names.forEach { defaults.removeObject(forKey: key($0, method)) }
    }
}

/// The font panel of macOS for 字型設定.
final class FontChooser: NSObject, NSFontChanging {
    static let shared = FontChooser()
    var method = InputMethod.phonetic
    var defaults = UserDefaults.standard

    /// A font or colour panel that stays open would go on to change the method that was shown when it opened.
    /// The dialogs of DIME 2 are modal, so this cannot happen there.
    static func closePanels() {
        if NSFontPanel.sharedFontPanelExists { NSFontPanel.shared.orderOut(nil) }
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.orderOut(nil) }
    }

    private var current: NSFont {
        CandidateView.font(for: Preferences.candidateStyle(from: defaults, for: method))
    }

    func show(for method: InputMethod) {
        self.method = method
        let manager = NSFontManager.shared
        manager.target = self
        manager.action = #selector(changeFont(_:))
        manager.setSelectedFont(current, isMultiple: false)
        NSApp.activate(ignoringOtherApps: true)
        manager.orderFrontFontPanel(nil)
    }

    @objc func changeFont(_ sender: NSFontManager?) {
        guard let sender else { return }
        Preferences.setFont(sender.convert(current), for: method, in: defaults)
    }

    func validModesForFontPanel(_ fontPanel: NSFontPanel) -> NSFontPanel.ModeMask { [.collection, .face, .size] }
}

struct CandidatePreview: NSViewRepresentable {
    let style: CandidateStyle
    let horizontal: Bool

    /// The room of the preview in the settings window.
    static let width: CGFloat = 300
    static let gap: CGFloat = 20

    /// DIME 2 shows fewer candidates in a horizontal preview when six have no room. No word is shortened.
    static func views(style: CandidateStyle, horizontal: Bool) -> (list: CandidateView, notice: NSView) {
        // DIME 2 shows its notice 中文 beside the list.
        let notice = Palette.noticeView("中文", style: style)
        func list(_ count: Int) -> CandidateView {
            CandidateView(page: .sample(horizontal: horizontal, count: count),
                          maxWidth: .greatestFiniteMagnitude, style: style)
        }
        var count = 6
        var result = list(count)
        while horizontal && count > 1 && result.frame.width + gap + notice.frame.width > width {
            count -= 1
            result = list(count)
        }
        return (result, notice)
    }

    func makeNSView(context: Context) -> NSStackView {
        let stack = NSStackView()
        stack.spacing = Self.gap
        stack.alignment = .centerY
        return stack
    }

    func updateNSView(_ stack: NSStackView, context: Context) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let views = Self.views(style: style, horizontal: horizontal)
        for view in [views.list, views.notice] {
            let size = view.frame.size
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalToConstant: size.width).isActive = true
            view.heightAnchor.constraint(equalToConstant: size.height).isActive = true
            stack.addArrangedSubview(view)
        }
    }
}

/// The rows of 外觀設定 below 橫向排列候選字, in the order of DIME 2.
struct AppearanceRows: View {
    let method: InputMethod
    let defaults: UserDefaults
    /// Raised at each change of a setting, also one from the font panel.
    @State private var changes = 0
    @State private var gridShown = true

    init(method: InputMethod, defaults: UserDefaults = .standard) {
        self.method = method
        self.defaults = defaults
    }

    private func color(_ color: CandidateColor, _ style: CandidateStyle) -> Binding<Color> {
        Binding(get: {
            Color(nsColor: CandidateView.color(style.custom[color]))
        }, set: { value in
            guard let rgb = NSColor(value).usingColorSpace(.sRGB) else { return }
            let parts = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
            defaults.set(parts.reduce(0) { $0 << 8 | Int(($1 * 255).rounded()) },
                         forKey: Preferences.key(PreferenceKey.color(color), method))
        })
    }

    var body: some View {
        _ = changes
        let style = Preferences.candidateStyle(from: defaults, for: method)
        let font = CandidateView.font(for: style)
        let mode = Binding(get: { style.mode }, set: {
            defaults.set($0.rawValue, forKey: Preferences.key(PreferenceKey.colorMode, method))
            gridShown = true
        })
        return Group {
            LabeledContent("預覽") {
                CandidatePreview(style: style, horizontal: Preferences.options(from: defaults, for: method).horizontal)
                    .fixedSize()
            }
            LabeledContent {
                Button("變更字型") { FontChooser.shared.show(for: method) }.buttonStyle(LimeCapsuleButtonStyle())
            } label: {
                Text("字型設定 — \(style.fontName.isEmpty ? "系統字型" : font.displayName ?? style.fontName), \(Int(style.fontSize.rounded()))pt")
                Text("候選字視窗顯示字型")
            }
            Picker(selection: mode) {
                ForEach(CandidateColorMode.allCases, id: \.self) { Text($0.title).tag($0) }
            } label: {
                Text("色彩模式")
                Text("設定候選字視窗色彩主題")
            }
            if style.mode == .custom {
                DisclosureGroup("色彩", isExpanded: $gridShown) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .trailing), count: 3)) {
                        ForEach(CandidateColor.allCases, id: \.self) {
                            ColorPicker($0.title, selection: color($0, style), supportsOpacity: false)
                        }
                    }
                }
            }
            LabeledContent {
                Button("還原預設值") { Preferences.resetAppearance(of: method, in: defaults) }.buttonStyle(LimeCapsuleButtonStyle())
            } label: {
                Text("還原預設值")
                Text("將所有外觀設定還原為預設值")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)) { _ in changes += 1 }
    }
}
