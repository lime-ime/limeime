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

// SetupTabView.swift
// LimeIME-iOS
//
// App Setup tab — keyboard activation guide, status detection, about.
// Spec §4.  Gboard-inspired layout: logo → status → step list → CTA → about.

import SwiftUI
#if os(iOS)
import UIKit
import SafariServices
#endif

#if os(iOS)
// MARK: - FormSectionGroupBoxStyle

/// Makes a GroupBox look identical to a SwiftUI Form Section (grouped style):
/// white secondarySystemGroupedBackground fill, 10-pt corner radius, standard row padding.
struct FormSectionGroupBoxStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 0) {
            configuration.content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SettingsMetrics.groupedSectionHorizontalPadding)
        .background(Color(UIColor.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.groupedSectionCornerRadius))
    }
}

// MARK: - ToggleSwitchIcon

/// Green ON-state toggle that matches the iOS Settings keyboard-enable toggle.
private struct ToggleSwitchIcon: View {
    var body: some View {
        ZStack(alignment: .trailing) {
            Capsule()
                .fill(SettingsTheme.switchTrack)
                .frame(width: SettingsMetrics.switchTrackWidth,
                       height: SettingsMetrics.switchTrackHeight)
            Circle()
                .fill(SettingsTheme.switchThumb)
                .shadow(color: SettingsTheme.switchShadow,
                        radius: SettingsMetrics.switchShadowRadius,
                        x: 0,
                        y: SettingsMetrics.switchShadowY)
                .frame(width: SettingsMetrics.switchThumbSize,
                       height: SettingsMetrics.switchThumbSize)
                .padding(.trailing, SettingsMetrics.switchThumbTrailingPadding)
        }
    }
}

// MARK: - SetupStepRow

private struct SetupStepRow<Icon: View>: View {
    let text: String
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: SettingsMetrics.setupStepSpacing) {
            icon
                .frame(width: SettingsMetrics.setupStepIconWidth, alignment: .center)
            Text(text)
                .font(.body)
            Spacer()
        }
    }
}

// MARK: - KeyboardSettingsPreviewRow

private struct KeyboardSettingsPreviewRow: View {
    let text: String
    var showsKeyboardIcon = false

    var body: some View {
        HStack(spacing: SettingsMetrics.setupStepSpacing) {
            if showsKeyboardIcon {
                Image(systemName: "keyboard")
                    .font(.body.weight(.medium))
                    .foregroundColor(.white)
                    .frame(width: SettingsMetrics.setupStepIconWidth,
                           height: SettingsMetrics.setupStepIconWidth)
                    .background(Color(uiColor: .systemGray3))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            }

            Text(text)
                .font(.body)

            Spacer()

            ToggleSwitchIcon()
        }
        .padding(.vertical, SettingsMetrics.rowVerticalPadding)
        .padding(.horizontal, SettingsMetrics.groupedSectionHorizontalPadding)
    }
}
#endif

// MARK: - LinkChip

/// One equal-width chip in the About footer: an icon over a brand-accent label.
/// `inApp` chips (使用手冊 / 版權說明) open the page IN-PLACE via an in-app Safari
/// sheet so the user stays in the app; external chips (原始碼) leave for Safari
/// and carry a small up-right arrow to signal that. Spec §4.1.
private struct LinkChip: View {
    let title: String
    let systemImage: String
    let destination: URL
    var inApp: Bool = false

    @State private var showInAppPage = false

    var body: some View {
        Group {
#if os(macOS)
            // 版權說明 opens in a window of LIME, the other two in the browser.
            if title == "版權說明" {
                Button { MacSettings.showLicense() } label: { chipLabel(showArrow: false) }.buttonStyle(.plain)
            } else {
                Link(destination: destination) { chipLabel(showArrow: true) }.buttonStyle(.plain)
            }
#else
            if inApp {
                // fullScreenCover (not .sheet) so the in-app browser fills the
                // screen on iPad too — a .sheet shows as a small centered card
                // there. SFSafariViewController carries its own Done button.
                Button { showInAppPage = true } label: { chipLabel(showArrow: false) }
                    .fullScreenCover(isPresented: $showInAppPage) {
                        SafariView(url: destination).ignoresSafeArea()
                    }
            } else {
                Link(destination: destination) { chipLabel(showArrow: true) }
            }
#endif
        }
        .tint(SettingsTheme.accent)
    }

    @ViewBuilder
    private func chipLabel(showArrow: Bool) -> some View {
        VStack(spacing: SettingsMetrics.aboutChipInnerSpacing) {
            Image(systemName: systemImage)
                .font(.title3)
            HStack(spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                if showArrow {
                    Image(systemName: "arrow.up.right")
                        .font(.caption2)
                        .opacity(0.6)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SettingsMetrics.aboutChipVerticalPadding)
        .padding(.horizontal, SettingsMetrics.aboutChipHorizontalPadding)
#if os(macOS)
        .background(Color.secondary.opacity(0.1),
                    in: RoundedRectangle(cornerRadius: SettingsMetrics.aboutChipCornerRadius))
        .contentShape(Rectangle())
        .foregroundStyle(SettingsTheme.accent)
#else
        .background(Color(.quaternarySystemFill),
                    in: RoundedRectangle(cornerRadius: SettingsMetrics.aboutChipCornerRadius))
#endif
    }
}

#if os(iOS)
// MARK: - LicenseLink

/// The sources of the related words, of lime-core or of the language model. The text is in the app, because it must be readable without internet.
private struct LicenseLink: View {
    @State private var isOpen = false
    let title: String
    /// A file that is not in this build is left out, for example the list of contributors in a build for tests.
    let files: [String]

    private var text: String {
        files.compactMap { Bundle.main.url(forResource: $0, withExtension: "txt") }
            .compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
    }

    var body: some View {
        Button(title) { isOpen = true }
            .font(.subheadline)
            .tint(SettingsTheme.accent)
            .frame(minHeight: 44)
            .sheet(isPresented: $isOpen) {
                NavigationView {
                    ScrollView {
                        Text(text)
                            .font(.footnote)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("完成") { isOpen = false } }
                    }
                }
                .navigationViewStyle(.stack)
            }
    }
}

// MARK: - SafariView (in-app Safari)

/// Presents a URL in an in-app `SFSafariViewController` so the user stays within
/// the app (used by the 使用手冊 / 版權說明 About chips).
private struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
#endif

// MARK: - SetupTabView

struct SetupTabView: View {

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var manageImController: ManageImController
    @EnvironmentObject private var navManager: NavigationManager

    // §4.4 — Rating prompt dismiss state (persisted to UserDefaults). 已完成 hides
    // it permanently; 以後再說 snoozes it for `ratingSnoozeInterval` OR until the app
    // version bumps, whichever comes first.
    @State private var ratingDismissed = false
    @State private var ratingSnoozedUntil: Date?
    @State private var ratingSnoozeVersion: String?
    @State private var showRatingDismissDialog = false

    // §4.3 — Installed-IM status. Mirrors the 輸入法 tab so a missing/disabled
    // IM surfaces on the first screen and the CTA routes straight to the fix.
    @State private var imCount = 0
    @State private var imAnyEnabled = false

    // keyboardEnabled: checked via the system AppleKeyboards bundle-ID list.
    // Active/current-keyboard status is a separate relay probe.
    @State private var keyboardEnabled   = false
    @State private var faState: FAState = .unknown
    @State private var faPingThisSession: Bool?
    @State private var hasFreshFAEvidence = false
    @State private var faPingObserver: FAPingObserver?
    @State private var faPingAt: TimeInterval?
    @State private var activeProbeFiredAt: TimeInterval?
    @State private var activeProbeMode: ActiveKeyboardProbeMode = .automatic
    @State private var activeProbePending = false
    @State private var activating = false

    @State private var pollTimer: Timer?
#if os(macOS)
    @State private var source = (added: false, current: false)
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
#endif

    // PrimaryLanguage from LimeKeyboard/Info.plist
    private let groupSuite   = LIMEPreferenceManager.suiteName
    private let githubURL        = URL(string: "https://github.com/lime-ime/limeime")!
    private let manualURL        = URL(string: "https://lime-ime.github.io/limeime/pages/index.html")!
    private let licenseURL       = URL(string: "https://lime-ime.github.io/limeime/pages/license.html")!
    // App Store write-review deep link (?action=write-review opens the rating sheet). §4.4.
    private let appStoreReviewURL = URL(string: "https://apps.apple.com/app/id6784694460?action=write-review")!

    // §4.4 — UserDefaults keys + snooze window (14 days; single tunable constant).
    private static let ratingDismissedKey    = "ratingPromptDismissed"
    private static let ratingSnoozeKey        = "ratingPromptSnoozeUntil"
    private static let ratingSnoozeVersionKey = "ratingPromptSnoozeVersion"
    private static let ratingSnoozeInterval: TimeInterval = 14 * 24 * 60 * 60

    // App short version (CFBundleShortVersionString); a 以後再說 snooze lapses when
    // this no longer matches the version recorded at snooze time (§4.4 version re-show).
    private var currentAppVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: SettingsMetrics.pageHorizontalPadding) {

                    // ── Brand hero (logo beside wordmark, centered) ───────
                    HStack(spacing: SettingsMetrics.setupHeroSpacing) {
                        logoImage
                        Text("萊姆輸入法")
                            .font(.system(size: SettingsMetrics.setupWordmarkFontSize, weight: .bold))
                    }
                    .padding(.top, SettingsMetrics.setupHeroTopPadding)

                    // ── Title ─────────────────────────────────────────────
                    Text("設定萊姆輸入法")
                        .font(.system(size: SettingsMetrics.setupTitleFontSize, weight: .bold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, SettingsMetrics.pageHorizontalPadding)

#if os(macOS)
                    macSteps
                        .padding(.horizontal, SettingsMetrics.pageHorizontalPadding)
#else
                    // ── Full Access status banner ─────────────────────────
                    fullAccessStatusBanner
                        .padding(.horizontal, SettingsMetrics.pageHorizontalPadding)

                    if fullAccessBannerState != .fullyEnabled {
                        // ── Step list ─────────────────────────────────────
                        VStack(alignment: .leading, spacing: SettingsMetrics.setupListSpacing) {
                            SetupStepRow(text: "點「前往設定」後，輕觸「鍵盤」，開啓萊姆輸入法與允許完整取用（建議）") {
                                Image(systemName: "keyboard")
                                    .font(.title3)
                                    .foregroundColor(.accentColor)
                            }

                            VStack(spacing: 0) {
                                KeyboardSettingsPreviewRow(text: "萊姆輸入法")

                                Divider()
                                    .padding(.leading, SettingsMetrics.groupedSectionHorizontalPadding)

                                KeyboardSettingsPreviewRow(text: "允許完整取用",
                                                           showsKeyboardIcon: true)
                            }
                            .background(Color(UIColor.secondarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.groupedSectionCornerRadius))
                        }
                        .padding(.horizontal, SettingsMetrics.pageHorizontalPadding)

                        // ── Explanatory note (hidden once Full Access is on) ─
                        Text("開啓完整取用以啓用備份資料庫、輸入法碼表編輯、按鍵震動回饋。不開啟也能正常輸入與安裝輸入法。")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, SettingsMetrics.pageHorizontalPadding)

                        // ── CTA button (full-width tonal — same legible style as the
                        //    資料庫 restore buttons; readable in dark mode). ─────
                        Button {
                            openLimeKeyboardSettings()
                        } label: {
                            Text("前往設定")
                        }
                        .buttonStyle(LimeTonalButtonStyle())
                        .padding(.horizontal, SettingsMetrics.pageHorizontalPadding)

                        settingsGuidance
                    }

                    // ── Active-keyboard status + CTA — placed BELOW the keyboard
                    //    activation steps: once LIME is enabled, switch to it as
                    //    the current keyboard. Hidden until the keyboard is enabled.
                    activeKeyboardStatusBanner
                        .padding(.horizontal, SettingsMetrics.pageHorizontalPadding)
#endif

                    // ── Installed-IM status (§4.3) ────────────────────────
                    // On the Mac it is the third step of `macSteps`.
#if os(iOS)
                    imStatusSection
                        .padding(.horizontal, SettingsMetrics.pageHorizontalPadding)
#endif

                    // ── Rating prompt (§4.4) ──────────────────────────────
                    // Only once the keyboard works end-to-end (enabled + current +
                    // an enabled IM) and the user hasn't dismissed/snoozed it.
#if os(iOS)
                    if showRatingPrompt {
                        ratingPromptCard
                            .padding(.horizontal, SettingsMetrics.pageHorizontalPadding)
                    }
#endif

                    // ── About footer ──────────────────────────────────────
                    // Three equal-width link chips (使用手冊 / 版權說明 / 原始碼)
                    // above a one-line copyright banner. Replaces the old grouped
                    // list whose lone left-aligned GitHub row looked inconsistent.
                    VStack(spacing: SettingsMetrics.aboutFooterSpacing) {
                        // Full-bleed separator (extends past the 24pt page inset).
                        Divider()
                            .padding(.horizontal, -SettingsMetrics.pageHorizontalPadding)
                        HStack(spacing: SettingsMetrics.aboutChipSpacing) {
                            LinkChip(title: "使用手冊", systemImage: "book", destination: manualURL, inApp: true)
                            LinkChip(title: "版權說明", systemImage: "doc.text", destination: licenseURL, inApp: true)
                            LinkChip(title: "原始碼", systemImage: "chevron.left.forwardslash.chevron.right", destination: githubURL)
                        }
                        Text("萊姆輸入法 \(appVersion())")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, SettingsMetrics.aboutCopyrightTopPadding)
// License, credit and copyright text is only on the 版權說明 page of the Mac.
#if os(iOS)
                        LicenseLink(title: "相關字詞的資料來源與授權", files: ["related_words_license"])
                        LicenseLink(title: "lime-core 的資料來源與授權", files: ["lime_core_license"])
                        if SuppliedDatabase.hasModel {
                            LicenseLink(title: "選字詞庫的資料來源與授權", files: ["ld_model_license", "ld_model_contributors"])
                        }
                        Text("© LIME 萊姆輸入法 \(copyrightLine())")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, SettingsMetrics.aboutCopyrightTopPadding)
                            // DEBUG-only: long-press the © banner to clear the
                            // rating-prompt dismiss/snooze and re-test the card. §4.4.
                            #if DEBUG
                            .onLongPressGesture { resetRatingPromptForTesting() }
                            #endif
#endif
                    }
                    .padding(.horizontal, SettingsMetrics.pageHorizontalPadding)
                    .padding(.top, SettingsMetrics.aboutFooterTopPadding)
                    .padding(.bottom, SettingsMetrics.setupBottomPadding)
                }
                // iPad / wide-screen reading-width cap: keeps the form column
                // at a comfortable width instead of stretching edge-to-edge in
                // iPad portrait and (especially) landscape. On iPhone this cap
                // never engages because the screen is narrower than 560pt.
                .frame(maxWidth: SettingsMetrics.contentMaxWidth)
                .frame(maxWidth: .infinity)
            }
#if os(macOS)
            .onAppear { refreshSource(); refreshIMStatus() }
            .onReceive(tick) { _ in refreshSource() }
            .onChange(of: manageImController.refreshToken) { _ in refreshIMStatus() }
#else
            .navigationBarHidden(true)
            .onAppear {
                ensureFAPingObserver()
                loadRatingState()
                refreshStatus()
                refreshIMStatus()
                startPolling()
                triggerRootRelayIfNeeded()
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    refreshStatus()
                    refreshIMStatus()
                    startPolling()
                    triggerRootRelayIfNeeded()
                } else if phase == .background {
                    stopPolling()
                }
            }
            .onChange(of: hasFreshFAEvidence) { hasFreshEvidence in
                if hasFreshEvidence && activeThisSession { finishActiveProbe() }
            }
            .onChange(of: manageImController.refreshToken) { _ in refreshIMStatus() }
            .onReceive(NotificationCenter.default.publisher(for: .limeColdDatabaseAccessResumed)) { _ in
                refreshIMStatus()
            }
            .onReceive(NotificationCenter.default.publisher(for: .limeRelayPayloadReceived)) { note in
                handleRelayPayloadNotification(note)
            }
            .onReceive(NotificationCenter.default.publisher(for: .limeRelayResolvedNotActive)) { _ in
                activeProbePending = false
                activating = false
            }
            // scenePhase → .active is unreliable when SwiftUI is hosted in a
            // UIHostingController under a UIKit SceneDelegate, so the §4.3 IM
            // count could stay stale (showing 0) after returning from system
            // Settings. didBecomeActiveNotification fires reliably on every
            // foreground activation and is delivered on the main actor in the
            // view context, where the @EnvironmentObject and @State are valid.
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.didBecomeActiveNotification)) { _ in
                ensureFAPingObserver()
                refreshStatus()
                refreshIMStatus()
                startPolling()
                triggerRootRelayIfNeeded()
            }
#endif
        }
    }

#if os(macOS)
    // MARK: - The steps of macOS

    private func refreshSource() {
        let now = MacSettings.inputSource()
        if now != source { source = now }
    }

    /// The three steps of a new installation, each with its state. The first one that is not done is the next.
    @ViewBuilder
    private var macSteps: some View {
        let added = source.added, selected = added && source.current, ready = imStatusState == .ok
        let next = !added ? 1 : !selected ? 2 : !ready ? 3 : 0
        VStack(spacing: SettingsMetrics.aboutFooterSpacing) {
            macStep(1, done: added, next: next, added ? "萊姆輸入法已加入輸入方式" : "尚未加入萊姆輸入法") {
                if !added {
                    macNote("打開系統設定的「鍵盤」，在「文字輸入方式」按「編輯…」，按「＋」，在「繁體中文」選「LIME」後按「加入」。")
                    macNote("列表中沒有 LIME 時，請先登出再登入。")
                    Button { MacSettings.openKeyboardSettings() } label: { Text("前往設定") }
                        .buttonStyle(LimeCapsuleButtonStyle(wide: true))
                }
            }
            macStep(2, done: selected, next: next,
                    selected ? "萊姆輸入法已啟用且為目前輸入法 ✓" : added ? "已啟用，但尚未切換萊姆輸入法" : "選用萊姆輸入法") {
                if added && !selected {
                    Button { MacSettings.selectInputSource(); refreshSource() } label: { Text("選用萊姆輸入法") }
                        .buttonStyle(LimeCapsuleButtonStyle(wide: true))
                    macNote("從選單列的輸入法選單選「LIME」，或用 macOS 切換輸入方式的快速鍵。")
                }
            }
            macStep(3, done: ready, next: next, imStatusState == .none ? "下載或匯入輸入法" : imStatusText) {
                if let cta = imStatusCTA {
                    if next == 3 { macNote("在「輸入法」分頁下載輸入法，或匯入自己的字根表。") }
                    Button { navManager.selectTab(1) } label: { Text(cta) }
                        .buttonStyle(LimeCapsuleButtonStyle(wide: true))
                }
            }
            if next == 0 {
                Text("設定完成，可以開始輸入了。")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(SettingsTheme.successInk)
            }
        }
    }

    private func macNote(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func macStep<Content: View>(_ number: Int, done: Bool, next: Int, _ title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.aboutFooterSpacing) {
            HStack {
                Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle\(number == next ? ".fill" : "")")
                    .foregroundColor(done ? SettingsTheme.successInk : number == next ? .accentColor : .secondary)
                Text(title)
                    .foregroundColor(done ? SettingsTheme.successInk : number == next ? .primary : .secondary)
                Spacer()
                if number == next { Text("下一步").font(.footnote).foregroundColor(.accentColor) }
            }
            .font(.system(size: 15, weight: .semibold))
            content()
        }
        .padding(.vertical, SettingsMetrics.statusVerticalPadding)
        .padding(.horizontal, SettingsMetrics.statusHorizontalPadding)
        .background(done ? SettingsTheme.statusTintGreen : Color(UIColor.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.groupedSectionCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: SettingsMetrics.groupedSectionCornerRadius)
            .strokeBorder(number == next ? Color.accentColor : .clear, lineWidth: 1.5))
    }
#endif

    // MARK: - Installed-IM status (§4.3)

    /// Three states derived from the installed IM list:
    ///   none     → no IM table installed     → CTA「安裝輸入法」 → IM tab (install)
    ///   disabled → ≥1 installed, all disabled → CTA「啟用輸入法」 → IM tab (list)
    ///   ok       → ≥1 installed & enabled     → no CTA
    private enum IMStatusState { case none, disabled, ok }

    private var imStatusState: IMStatusState {
        if imCount == 0 { return .none }
        return imAnyEnabled ? .ok : .disabled
    }

    @ViewBuilder
    private var imStatusSection: some View {
        VStack(spacing: SettingsMetrics.aboutFooterSpacing) {
            Label(imStatusText, systemImage: imStatusSymbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(imStatusInk)
                .padding(.vertical, SettingsMetrics.statusVerticalPadding)
                .padding(.horizontal, SettingsMetrics.statusHorizontalPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(imStatusTint)
                .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.groupedSectionCornerRadius))

            if let cta = imStatusCTA {
                Button { navManager.selectTab(1) } label: { Text(cta) }
#if os(macOS)
                    .buttonStyle(LimeCapsuleButtonStyle(wide: true))
#else
                    .buttonStyle(LimeTonalButtonStyle())
#endif
            }
        }
    }

    private var imStatusText: String {
        switch imStatusState {
        case .none:     return "尚未安裝任何輸入法"
        case .disabled: return "已安裝 \(imCount) 個輸入法，但全部停用"
        case .ok:       return "已安裝 \(imCount) 個輸入法"
        }
    }

    private var imStatusSymbol: String {
        switch imStatusState {
        case .none:     return "xmark.circle.fill"
        case .disabled: return "exclamationmark.triangle.fill"
        case .ok:       return "checkmark.circle.fill"
        }
    }

    private var imStatusInk: Color {
        switch imStatusState {
        case .none:     return SettingsTheme.dangerInk
        case .disabled: return SettingsTheme.warningInk
        case .ok:       return SettingsTheme.successInk
        }
    }

    private var imStatusTint: Color {
        switch imStatusState {
        case .none:     return SettingsTheme.statusTintRed
        case .disabled: return SettingsTheme.statusTintOrange
        case .ok:       return SettingsTheme.statusTintGreen
        }
    }

    private var imStatusCTA: String? {
        switch imStatusState {
        case .none:     return "安裝輸入法"
        case .disabled: return "啟用輸入法"
        case .ok:       return nil
        }
    }

    private func refreshIMStatus() {
        Task {
            let configs = await manageImController.loadIMList()
            imCount = configs.count
            imAnyEnabled = configs.contains { $0.enabled }
        }
    }

#if os(iOS)
    // MARK: - Rating prompt (§4.4)

    /// Shown only when the keyboard is enabled (Banner 1 orange/green — Full Access
    /// optional), LIME is the current keyboard (Banner 2 green), an IM is installed
    /// & enabled (Banner 3 green), and the user has not dismissed (已完成) or snoozed
    /// (以後再說) it — i.e. only after the user is actually using LIME.
    private var showRatingPrompt: Bool {
        guard fullAccessBannerState != .notEnabled,
              activeKeyboardBannerState == .active,
              imStatusState == .ok,
              !ratingDismissed
        else { return false }
        // 以後再說 suppresses only until the snooze expires OR the app version bumps:
        // a new version no longer matches the recorded snooze version → re-show.
        if let until = ratingSnoozedUntil, until > Date(),
           ratingSnoozeVersion == currentAppVersion {
            return false
        }
        return true
    }

    private var ratingPromptCard: some View {
        ZStack(alignment: .topTrailing) {
            // Card body — tapping anywhere opens the App Store review sheet.
            Button {
                openURL(appStoreReviewURL)
            } label: {
                HStack(spacing: SettingsMetrics.ratingCardSpacing) {
                    VStack(alignment: .leading, spacing: SettingsMetrics.ratingCardInnerSpacing) {
                        Text("喜歡萊姆輸入法嗎？")
                            .font(.system(size: SettingsMetrics.ratingTitleFontSize, weight: .semibold))
                            .foregroundColor(.primary)
                        ratingStars
                        Text("到 App Store 給個 5 星好評，支持作者持續開發。")
                            .font(.system(size: SettingsMetrics.ratingSubtitleFontSize))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: SettingsMetrics.ratingCardSpacing)
                    Image(systemName: "chevron.right")
                        .font(.system(size: SettingsMetrics.ratingChevronFontSize, weight: .semibold))
                        .foregroundColor(Color(uiColor: .tertiaryLabel))
                }
                .padding(.vertical, SettingsMetrics.ratingCardVerticalPadding)
                .padding(.horizontal, SettingsMetrics.ratingCardHorizontalPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.quaternarySystemFill),
                            in: RoundedRectangle(cornerRadius: SettingsMetrics.ratingCardCornerRadius))
                .contentShape(RoundedRectangle(cornerRadius: SettingsMetrics.ratingCardCornerRadius))
            }
            .buttonStyle(.plain)

            // Dismiss × — its own tap target in the top-right corner; opens the
            // confirm dialog and never falls through to the store link.
            Button {
                showRatingDismissDialog = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: SettingsMetrics.ratingDismissGlyphSize, weight: .bold))
                    .foregroundColor(.secondary)
                    .frame(width: SettingsMetrics.ratingDismissSize,
                           height: SettingsMetrics.ratingDismissSize)
                    .background(Color(.tertiarySystemFill), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(SettingsMetrics.ratingDismissInset)
            .accessibilityLabel("隱藏")
        }
        .confirmationDialog("隱藏評分邀請？",
                            isPresented: $showRatingDismissDialog,
                            titleVisibility: .visible) {
            Button("已完成") { dismissRatingDone() }
            Button("以後再說") { snoozeRating() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("如果您已給評分，選「已完成」即可不再顯示；還沒決定的話，選「以後再說」，我們稍後再提醒您。")
        }
    }

    private var ratingStars: some View {
        HStack(spacing: SettingsMetrics.ratingStarSpacing) {
            ForEach(0 ..< 5, id: \.self) { _ in
                Image(systemName: "star.fill")
                    .font(.system(size: SettingsMetrics.ratingStarSize))
                    .foregroundColor(SettingsTheme.ratingStar)
            }
        }
    }

    private func loadRatingState() {
        let defaults = UserDefaults.standard
        ratingDismissed = defaults.bool(forKey: Self.ratingDismissedKey)
        let ts = defaults.double(forKey: Self.ratingSnoozeKey)
        ratingSnoozedUntil = ts > 0 ? Date(timeIntervalSince1970: ts) : nil
        ratingSnoozeVersion = defaults.string(forKey: Self.ratingSnoozeVersionKey)
    }

    /// 已完成 — the user has rated (or would rather not). Hide permanently.
    private func dismissRatingDone() {
        UserDefaults.standard.set(true, forKey: Self.ratingDismissedKey)
        ratingDismissed = true
    }

    /// 以後再說 — snooze for `ratingSnoozeInterval`, or until the app version bumps,
    /// whichever comes first; then the card returns if the three banner conditions hold.
    private func snoozeRating() {
        let until = Date().addingTimeInterval(Self.ratingSnoozeInterval)
        let version = currentAppVersion
        UserDefaults.standard.set(until.timeIntervalSince1970, forKey: Self.ratingSnoozeKey)
        UserDefaults.standard.set(version, forKey: Self.ratingSnoozeVersionKey)
        ratingSnoozedUntil = until
        ratingSnoozeVersion = version
    }

    #if DEBUG
    /// Debug-only: clear the 已完成/以後再說 flags so the card can be re-tested on the
    /// simulator without reinstalling. Wired to a long-press on the © banner. The
    /// card reappears immediately if the three banner conditions still hold.
    private func resetRatingPromptForTesting() {
        UserDefaults.standard.removeObject(forKey: Self.ratingDismissedKey)
        UserDefaults.standard.removeObject(forKey: Self.ratingSnoozeKey)
        UserDefaults.standard.removeObject(forKey: Self.ratingSnoozeVersionKey)
        ratingDismissed = false
        ratingSnoozedUntil = nil
        ratingSnoozeVersion = nil
    }
    #endif
#endif

    // MARK: - Logo

    @ViewBuilder
    private var logoImage: some View {
        // Transparent-background brand logo (adapts to light/dark) — NOT the
        // white-background app icon. Source: Resources/Limeicon/Icon.png.
#if os(macOS)
        let hasLogo = NSImage(named: "LimeLogo") != nil
#else
        let hasLogo = UIImage(named: "LimeLogo") != nil
#endif
        if hasLogo {
            Image("LimeLogo")
                .resizable()
                .scaledToFit()
                .frame(width: SettingsMetrics.setupLogoSize,
                       height: SettingsMetrics.setupLogoSize)
        } else {
            Image(systemName: "keyboard.fill")
                .resizable()
                .scaledToFit()
                .frame(width: SettingsMetrics.setupFallbackLogoSize,
                       height: SettingsMetrics.setupFallbackLogoSize)
                .padding(SettingsMetrics.setupFallbackLogoPadding)
                .foregroundColor(.accentColor)
#if os(iOS)
                .background(Color(.quaternarySystemFill))
#endif
                .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.setupLogoCornerRadius))
        }
    }

#if os(iOS)
    // MARK: - Status banners

    // Status banners (§4.2): Banner 1 is Full Access only; Banner 2 is the
    // active-keyboard axis and owns the switch-keyboard CTA.
    private var fullAccessStatusBanner: some View {
        statusBanner(text: fullAccessStatusText,
                     systemImage: fullAccessStatusSymbol,
                     ink: fullAccessStatusInk,
                     tint: fullAccessStatusTint)
    }

    @ViewBuilder
    private var activeKeyboardStatusBanner: some View {
        switch activeKeyboardBannerState {
        case .hidden:
            EmptyView()
        case .checking:
            statusBanner(text: "萊姆輸入法檢查中…",
                         systemImage: "hourglass",
                         ink: .secondary,
                         tint: Color(UIColor.secondarySystemBackground))
        case .notActive:
            statusBanner(text: "已啟用，但尚未切換萊姆輸入法",
                         systemImage: "xmark.circle.fill",
                         ink: SettingsTheme.dangerInk,
                         tint: SettingsTheme.statusTintRed) {
                Button { activateKeyboard() } label: { Text("選用萊姆輸入法") }
                    .buttonStyle(LimeTonalButtonStyle())

                Text("長按 🌐 選用萊姆輸入法")
                    .font(.footnote)
                    .foregroundColor(.secondary)

                if faState == .confirmedOn && !activeThisSession {
                    Text("啓用備份資料庫與輸入法碼表編輯需切換目前鍵盤為萊姆輸入法。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
            }
        case .active:
            statusBanner(text: "萊姆輸入法已啟用且為目前輸入法 ✓",
                         systemImage: "checkmark.circle.fill",
                         ink: SettingsTheme.successInk,
                         tint: SettingsTheme.statusTintGreen)
        }
    }

    private func statusBanner(text: String,
                              systemImage: String,
                              ink: Color,
                              tint: Color) -> some View {
        statusBanner(text: text, systemImage: systemImage, ink: ink, tint: tint) {
            EmptyView()
        }
    }

    private func statusBanner<Content: View>(text: String,
                                             systemImage: String,
                                             ink: Color,
                                             tint: Color,
                                             @ViewBuilder extra: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Only the status label carries the tinted background — any button or
            // notes below sit outside the colored card.
            Label(text, systemImage: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, SettingsMetrics.statusVerticalPadding)
                .padding(.horizontal, SettingsMetrics.statusHorizontalPadding)
                .background(tint)
                .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.groupedSectionCornerRadius))

            extra()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var fullAccessStatusText: String {
        switch fullAccessBannerState {
        case .notEnabled:           return "尚未啟用萊姆輸入法鍵盤"
        case .enabledNoFullAccess:  return "萊姆輸入法已啓用，完整取用未開啓"
        case .activeNoFullAccess:   return "萊姆輸入法已啓用，完整取用未開啓"
        case .fullyEnabled:         return "萊姆輸入法已啓用、完整取用已開啓 ✓"
        }
    }

    private var fullAccessStatusSymbol: String {
        switch fullAccessBannerState {
        case .notEnabled:           return "xmark.circle.fill"
        case .enabledNoFullAccess:  return "info.circle.fill"
        case .activeNoFullAccess:   return "info.circle.fill"
        case .fullyEnabled:         return "checkmark.circle.fill"
        }
    }

    private var fullAccessStatusInk: Color {
        switch fullAccessBannerState {
        case .notEnabled:           return SettingsTheme.dangerInk
        case .enabledNoFullAccess:  return SettingsTheme.warningInk
        case .activeNoFullAccess:   return SettingsTheme.warningInk
        case .fullyEnabled:         return SettingsTheme.successInk
        }
    }

    private var fullAccessStatusTint: Color {
        switch fullAccessBannerState {
        case .notEnabled:           return SettingsTheme.statusTintRed
        case .enabledNoFullAccess:  return SettingsTheme.statusTintOrange
        case .activeNoFullAccess:   return SettingsTheme.statusTintOrange
        case .fullyEnabled:         return SettingsTheme.statusTintGreen
        }
    }

    @ViewBuilder
    private var settingsGuidance: some View {
        if fullAccessBannerState != .fullyEnabled {
            Text("若設定未直接顯示萊姆輸入法，請到「設定」>「Apps」>「萊姆輸入法」>「Keyboards」，開啟萊姆輸入法與允許完整取用。")
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, SettingsMetrics.pageHorizontalPadding)
        }
    }

    // MARK: - Detection

    private var fullAccessBannerState: FullAccessBannerState {
        SetupDetection.fullAccessBannerState(keyboardEnabled: keyboardEnabled,
                                             faConfirmedOn: faState == .confirmedOn,
                                             activeThisSession: activeThisSession)
    }

    private var activeKeyboardBannerState: ActiveKeyboardBannerState {
        SetupDetection.activeKeyboardBannerState(keyboardEnabled: keyboardEnabled,
                                                activeThisSession: activeThisSession,
                                                probePending: activeProbePending)
    }

    private var activeThisSession: Bool {
        #if DEBUG
        if SetupDetection.forceNotActive() { return false }
        #endif
        return FAStateResolver.isActiveThisSession(faPingAt: faPingAt,
                                                   probeFiredAt: activeProbeFiredAt,
                                                   mode: activeProbeMode)
    }

    private func refreshStatus() {
        // Avoid UITextInputMode private KVC here: an Objective-C exception on
        // foreground would terminate the app, and Section 2's relay owns active
        // keyboard detection anyway.
        keyboardEnabled = SetupDetection.isKeyboardInSystemList()

        if keyboardEnabled {
            let heartbeat = readKeyboardHeartbeat()
            faState = FAStateResolver.resolve(heartbeat: heartbeat,
                                              faPingThisSession: faPingThisSession,
                                              faPingAt: faPingAt)
            hasFreshFAEvidence = FAStateResolver.hasFreshEvidence(heartbeat: heartbeat,
                                                                  faPingThisSession: faPingThisSession)
            if activeThisSession {
                activeProbePending = false
            } else if let firedAt = activeProbeFiredAt,
                      Date().timeIntervalSince1970 - firedAt >= activeProbeMode.timeout {
                activeProbePending = false
            }
        } else {
            faState = .unknown
            hasFreshFAEvidence = false
            activeProbeFiredAt = nil
            activeProbePending = false
            activating = false
        }
    }

    private func readKeyboardHeartbeat() -> KeyboardHeartbeat? {
        guard let baseURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: groupSuite),
              let data = try? Data(contentsOf: SyncPaths.heartbeat(baseURL))
        else { return nil }
        return try? JSONDecoder().decode(KeyboardHeartbeat.self, from: data)
    }

    private func handleRelayPayloadNotification(_ note: Notification) {
        guard note.userInfo?["source"] as? String == "root",
              let faOn = note.userInfo?["faOn"] as? Bool,
              let ts = note.userInfo?["ts"] as? TimeInterval
        else { return }
        let firedAt = note.userInfo?["firedAt"] as? TimeInterval
        applyRelayPayload((proto: 1, faOn: faOn, ts: ts), firedAt: firedAt)
    }

    private func applyRelayPayload(_ payload: (proto: Int, faOn: Bool, ts: TimeInterval),
                                   firedAt: TimeInterval?) {
        let relayFiredAt = firedAt ?? payload.ts
        activeProbeFiredAt = FAStateResolver.isActiveThisSession(faPingAt: payload.ts,
                                                                 probeFiredAt: relayFiredAt,
                                                                 mode: activeProbeMode)
            ? relayFiredAt
            : payload.ts
        faPingThisSession = payload.faOn
        faPingAt = payload.ts
        activeProbePending = false
        activating = false
        refreshStatus()
        if activeThisSession {
            finishActiveProbe()
        }
    }

    private func ensureFAPingObserver() {
        guard faPingObserver == nil else { return }
        faPingObserver = FAPingObserver { hasFullAccess in
            let pingAt = Date().timeIntervalSince1970
            faPingThisSession = hasFullAccess
            faPingAt = pingAt
            if activating {
                activeProbeFiredAt = pingAt
            }
            refreshStatus()
            if activeThisSession {
                finishActiveProbe()
            }
        }
    }

    // Poll every 1 s while active so enabled state and Full Access both
    // reflect changes made in Settings without requiring a manual refresh.
    // (IM count is NOT refreshed here — it reads an @EnvironmentObject and writes
    // @State, which is only valid inside view-lifecycle closures, not a raw Timer.
    // It refreshes on foreground via .onReceive(didBecomeActive) instead.)
    private func startPolling() {
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            refreshStatus()
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func triggerRootRelayIfNeeded() {
        // Re-detect on every foreground/appear even if we currently believe LIME is active —
        // the user may have switched to another keyboard while away. requestRootRelay bumps
        // activeProbeFiredAt, which invalidates the stale "active this session" match so the
        // ladder can fall back to enabled-but-not-active when LIME no longer responds.
        guard keyboardEnabled && !activeProbePending && !activating else { return }
        requestRootRelay(mode: .automatic)
    }

    private func requestRootRelay(mode: ActiveKeyboardProbeMode) {
        let firedAt = Date().timeIntervalSince1970
        activeProbeMode = mode
        activeProbePending = true
        activeProbeFiredAt = firedAt
        NotificationCenter.default.post(name: .limeTriggerRelay,
                                        object: nil,
                                        userInfo: mode.notificationUserInfo)
    }

    private func activateKeyboard() {
        activating = true
        requestRootRelay(mode: .manualSwitch)
    }

    private func finishActiveProbe() {
        activeProbePending = false
        activating = false
    }

    private func openLimeKeyboardSettings() {
        let plainURL = URL(string: UIApplication.openSettingsURLString)
        let firstURL = Bundle.main.bundleIdentifier
            .flatMap { URL(string: "\(UIApplication.openSettingsURLString)/\($0)") }
            ?? plainURL
        guard let firstURL else { return }
        UIApplication.shared.open(firstURL) { opened in
            if !opened, let plainURL {
                UIApplication.shared.open(plainURL)
            }
        }
    }
#endif

    // MARK: - Version

    private func appVersion() -> String {
        let v = AppIdentity.shownVersion()
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "\(v) (\(b))"
    }

    /// "6.1.15 - 2026" — short version + current year, for the © footer banner.
    private func copyrightLine() -> String {
        let v = AppIdentity.shownVersion()
        let year = Calendar.current.component(.year, from: Date())
        return "\(v) - \(year)"
    }
}
