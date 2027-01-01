#if os(macOS)
import AppKit
import SwiftUI

// The look of the iPad app on the Mac: fonts, cards, rows, switches, buttons and the tab bar.
// The views of the iPad are compiled as they are. The names below take the place of the SwiftUI ones in this module.

// MARK: - The text sizes of the iPad

extension Font {
    static var largeTitle: Font { .system(size: 34) }
    static var title: Font { .system(size: 28) }
    static var title2: Font { .system(size: 22) }
    static var title3: Font { .system(size: 20) }
    static var headline: Font { .system(size: 17, weight: .semibold) }
    static var body: Font { .system(size: 17) }
    static var callout: Font { .system(size: 16) }
    static var subheadline: Font { .system(size: 15) }
    static var footnote: Font { .system(size: 13) }
    static var caption: Font { .system(size: 12) }
    static var caption2: Font { .system(size: 11) }
}

private enum Metrics {
    static let cardRadius: CGFloat = 22
    static let rowHeight: CGFloat = 52
    static let rowPadding: CGFloat = 20
    static let sectionSpacing: CGFloat = 26
}

extension Color {
    static var limeCard: Color { Color(nsColor: .secondarySystemBackground) }
}

// MARK: - The rows of a card

/// The first view is the title, the others are the grey lines below it.
public struct LimeTitleDetail<Content: View>: View {
    private let content: Content
    public init(@ViewBuilder _ content: () -> Content) { self.content = content() }

    private struct Root: _VariadicView_MultiViewRoot {
        func body(children: _VariadicView.Children) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(children) { child in
                    if child.id == children.first?.id {
                        child
                    } else {
                        child.font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    public var body: some View { _VariadicView.Tree(Root()) { content } }
}

/// One row for each view, with a line between two rows.
private struct Rows: _VariadicView_MultiViewRoot {
    var leading = Metrics.rowPadding

    func body(children: _VariadicView.Children) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(children) { child in
                if child.id != children.first?.id {
                    Divider().padding(.leading, leading).padding(.trailing, Metrics.rowPadding)
                }
                child
                    .padding(.leading, leading).padding(.trailing, Metrics.rowPadding)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: Metrics.rowHeight, alignment: .leading)
            }
        }
    }
}

/// An inset grouped section of the iPad.
public struct LimeSection<Header: View, Content: View>: View {
    private let header: Header
    private let content: Content

    public init(header: Header, @ViewBuilder content: () -> Content) {
        self.header = header
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, Metrics.rowPadding)
            _VariadicView.Tree(Rows()) { content }
                .buttonStyle(LimeRowButtonStyle())
                .background(Color.limeCard, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension LimeSection where Header == EmptyView {
    public init(@ViewBuilder content: () -> Content) { self.init(header: EmptyView(), content: content) }
}

extension LimeSection where Header == Text {
    public init(_ title: String, @ViewBuilder content: () -> Content) { self.init(header: Text(title), content: content) }
}

/// A `Form` or `List` of the iPad: white, with the sections below one another.
public struct LimeFormStyle: FormStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        ScrollView {
            VStack(spacing: Metrics.sectionSpacing) { configuration.content }
                .padding(.top, 8)
                .padding(.bottom, 96)
        }
    }
}

/// The disclosure group of an inset grouped list: the chevron at the right, the rows indented.
struct LimeDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation { configuration.isExpanded.toggle() }
            } label: {
                HStack {
                    configuration.label
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 15, weight: .semibold))
                        .rotationEffect(.degrees(configuration.isExpanded ? 0 : -90))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(minHeight: Metrics.rowHeight - 16)
            if configuration.isExpanded {
                Divider().padding(.top, 8)
                _VariadicView.Tree(Rows(leading: Metrics.rowPadding)) { configuration.content }
                    .padding(.trailing, -Metrics.rowPadding)
                    .padding(.bottom, -8)
            }
        }
    }
}

/// `LabeledContent`: the title at the left, the value in grey at the right.
struct LimeLabeledStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            LimeTitleDetail { configuration.label }
            Spacer()
            configuration.content.foregroundStyle(.secondary)
        }
    }
}

// MARK: - Buttons

/// A button that is a row of a card: green, or red when it destroys.
struct LimeRowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? SettingsTheme.destructive : SettingsTheme.accent)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
    }
}

/// The capsule of the iPad. `fills` is `.borderedProminent`; without it the fill is tonal.
public struct LimeCapsuleButtonStyle: ButtonStyle {
    private let tint: Color
    private let fills: Bool
    private let wide: Bool
    @Environment(\.isEnabled) private var isEnabled

    public init(fills: Bool = false, wide: Bool = false, destructive: Bool = false) {
        tint = destructive ? SettingsTheme.destructive : SettingsTheme.accent
        self.fills = fills
        self.wide = wide
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(!isEnabled ? Color.secondary : fills ? .white : tint)
            .padding(.horizontal, wide ? 12 : 18)
            .padding(.vertical, wide ? 14 : 6)
            .frame(maxWidth: wide ? .infinity : nil)
            .background(!isEnabled ? Color.secondary.opacity(0.14) : fills ? tint : SettingsTheme.tonalFill(tint),
                        in: Capsule())
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// 「上頁」 and 「下頁」: green words.
struct LimeTextButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? SettingsTheme.accent : Color.secondary.opacity(0.5))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

// MARK: - Switch

public struct LimeSwitchStyle: ToggleStyle {
    var bare = false
    @Environment(\.isEnabled) private var isEnabled

    public func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            if !bare {
                LimeTitleDetail { configuration.label }
                Spacer(minLength: 0)
            }
            Button { configuration.isOn.toggle() } label: {
                Capsule()
                    .fill(configuration.isOn ? SettingsTheme.accent : Color.secondary.opacity(0.35))
                    .frame(width: 58, height: 28)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Capsule().fill(.white).frame(width: 36, height: 24).padding(2)
                            .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
                    }
                    .animation(.easeInOut(duration: 0.15), value: configuration.isOn)
            }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1 : 0.4)
            // VoiceOver reads it as a switch.
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
            }
        }
    }
}

// MARK: - Picker, navigation link

/// A menu picker of the iPad: the title at the left, the value in green at the right.
public struct LimePicker<Selection: Hashable, Label: View, Content: View>: View {
    private let selection: Binding<Selection>
    private let label: Label
    private let content: Content

    public init(selection: Binding<Selection>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.selection = selection
        self.content = content()
        self.label = label()
    }

    public var body: some View {
        HStack {
            LimeTitleDetail { label }
            Spacer(minLength: 12)
            SwiftUI.Picker(selection: selection) { content } label: { label }
                .pickerStyle(.menu)
                .labelsHidden()
                .buttonStyle(.borderless)
                .tint(SettingsTheme.accent)
                .fixedSize()
        }
    }
}

extension LimePicker where Label == Text {
    public init(_ title: String, selection: Binding<Selection>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content) { Text(title) }
    }
}

/// A segmented control of the iPad.
struct LimeSegments<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, title in
                Button { selection = value } label: {
                    Text(title)
                        .font(.system(size: 13, weight: selection == value ? .semibold : .regular))
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(selection == value ? Color(nsColor: .textBackgroundColor) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.secondary.opacity(0.12), in: Capsule())
    }
}

/// A row that opens a page: the whole row takes the click, and a chevron is at the right.
struct NavigationLink<Label: View, Destination: View>: View {
    private let link: SwiftUI.NavigationLink<HStack<TupleView<(Label, Spacer, LimeChevron)>>, Destination>

    init(destination: Destination, @ViewBuilder label: () -> Label) {
        let label = label()
        link = SwiftUI.NavigationLink(destination: destination) { HStack { label; Spacer(); LimeChevron() } }
    }

    var body: some View { link.buttonStyle(LimePlainRowStyle()) }
}

extension NavigationLink where Destination == Never {
    init<P: Hashable>(value: P?, @ViewBuilder label: () -> Label) {
        let label = label()
        link = SwiftUI.NavigationLink(value: value) { HStack { label; Spacer(); LimeChevron() } }
    }
}

struct LimeChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.tertiary)
    }
}

struct LimePlainRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(LimeRowLabelStyle())
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// The green icon of a row that opens a page.
struct LimeRowLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 14) {
            configuration.icon.font(.system(size: 20)).foregroundStyle(SettingsTheme.accent).frame(width: 28)
            configuration.title
        }
    }
}

// MARK: - Pages and sheets

/// The round buttons of the iPad navigation bar.
struct LimeCircleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary.opacity(0.5))
            .frame(width: 40, height: 40)
            .background(Color(nsColor: .textBackgroundColor), in: Circle())
            .overlay(Circle().stroke(Color.secondary.opacity(0.2)))
            .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
            .contentShape(Circle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// The page of the records and of the related words: a navigation bar of the iPad and the full width.
struct LimeBarPage: ViewModifier {
    let title: String
    let canAdd: Bool
    let add: () -> Void
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            ZStack {
                Text(title).font(.system(size: 17, weight: .semibold))
                HStack {
                    Button { dismiss() } label: { Image(systemName: "chevron.left") }
                        .accessibilityIdentifier("detail_back_button")
                    Spacer()
                    Button(action: add) { Image(systemName: "plus") }
                        .disabled(!canAdd)
                }
                .buttonStyle(LimeCircleButtonStyle())
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 12)
            content
        }
        .padding(.bottom, 16) // keeps the page bar clear of the window's rounded bottom
        .navigationBarBackButtonHidden()
    }
}

/// A sheet of the iPad: the title in the middle, 取消 at the left, 儲存 at the right if the sheet has one.
struct LimeSheet<Content: View>: View {
    let title: String
    let cancel: () -> Void
    var confirm: (title: String, disabled: Bool, action: () -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(title).font(.system(size: 17, weight: .semibold))
                HStack {
                    Button("取消", action: cancel).keyboardShortcut(.cancelAction)
                    Spacer()
                    if let confirm {
                        Button(confirm.title, action: confirm.action)
                            .keyboardShortcut(.defaultAction)
                            .disabled(confirm.disabled)
                    }
                }
                .buttonStyle(LimeCapsuleButtonStyle())
            }
            .padding(16)
            content.padding(.horizontal, 20)
        }
        .frame(width: 480, height: 420)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

/// The sidebar of the iPad in landscape.
struct LimeSidebar: View {
    @Binding var tab: Int
    private let items = [("設定", "gearshape"), ("輸入法", "list.bullet"),
                         ("喜好設定", "slider.horizontal.3"), ("資料庫", "archivebox")]

    private static func shade(_ light: UInt32, _ dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: dark, alpha: 1)
                : NSColor(srgbRed: CGFloat(light >> 16) / 255, green: CGFloat(light >> 8 & 0xFF) / 255,
                          blue: CGFloat(light & 0xFF) / 255, alpha: 1)
        })
    }

    var body: some View {
        VStack(spacing: 2) {
            ForEach(items.indices, id: \.self) { index in
                Button { tab = index } label: {
                    HStack(spacing: 10) {
                        Image(systemName: items[index].1)
                            .font(.system(size: 18))
                            .foregroundStyle(SettingsTheme.accent)
                            .frame(width: 26)
                        Text(items[index].0)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(tab == index ? Self.shade(0xD2D5D8, 0.24) : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                .accessibilityAddTraits(tab == index ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        // Below the buttons of the window.
        .padding(.top, 52)
        .frame(width: 230)
        .background(Self.shade(0xE6E9EC, 0.12))
    }
}

/// `TabView` keeps the state of each page. Only its own tabs are hidden, for the sidebar.
struct HiddenTabs: NSViewRepresentable {
    final class Finder: NSView {
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); hide() }
        override func layout() { super.layout(); hide() }
        func hide() {
            DispatchQueue.main.async { [weak self] in
                guard let root = self?.window?.contentView else { return }
                var views = [root]
                while let view = views.popLast() {
                    if let tabs = view as? NSTabView, tabs.tabViewType != .noTabsNoBorder {
                        tabs.tabViewType = .noTabsNoBorder
                    }
                    views += view.subviews
                }
            }
        }
    }
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) { view.hide() }
}
#endif
