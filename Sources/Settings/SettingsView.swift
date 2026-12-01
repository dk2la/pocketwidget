import AppKit
import SwiftUI

/// Settings UI, hosted in the widget's Settings panel (see
/// WidgetPanelContent). Drawn on the widget's glass with nothing opaque in
/// between: a lighter sidebar of pages on the left, the page on
/// the right as a titled stack of grouped cards. A panel narrower than
/// `SettingsLayout.sidebarMinWidth` moves the pages to a scrolling strip on
/// top. Fully localized; sized by its host, not itself.
struct SettingsView: View {
    @Bindable var settings: AppSettings
    var services: ModuleServices
    var pageSelection: SettingsPageSelection
    /// Set when the settings were opened from the tour — the sidebar then
    /// leads with "‹ Back" to the page the tour left.
    var onBack: (() -> Void)?

    private var playbooks: PlaybookStore { services.playbookStore }

    @State private var editingPlaybook: Playbook?
    @State private var creatingPlaybook = false
    /// Follows the width the host gives, so a resize switches it live.
    @State private var layout: SettingsLayout = .sidebar

    private var isNarrow: Bool { layout == .topStrip }

    enum Page: String, CaseIterable, Identifiable {
        case general
        case license
        case appearance
        case modules
        case accounts
        case playbooks
        case hotkeys

        var id: String { rawValue }

        private var spec: (title: L10nKey, subtitle: L10nKey, icon: String) {
            switch self {
            case .general: (.setGeneral, .setGeneralSub, "gearshape")
            case .license: (.setLicense, .setLicenseSub, "key")
            case .appearance: (.setAppearance, .setAppearanceSub, "circle.lefthalf.filled")
            case .modules: (.setModules, .setModulesSub, "square.grid.2x2")
            case .accounts: (.setAccounts, .setAccountsSub, "at")
            case .playbooks: (.modPlaybooks, .setPlaybooksSub, "bolt.fill")
            case .hotkeys: (.setHotkeys, .setHotkeysSub, "command")
            }
        }

        @MainActor var title: String { L10n.t(spec.title) }
        @MainActor var subtitle: String { L10n.t(spec.subtitle) }
        var icon: String { spec.icon }
    }

    var body: some View {
        // One layout that only changes axis, so the page keeps its identity
        // (and an open playbook editor its draft) across the threshold.
        let stack = isNarrow
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        stack {
            if isNarrow {
                pageStrip
            } else {
                sidebar
            }
            page
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.settingsCompactRows, isNarrow)
        .onGeometryChange(for: SettingsLayout.self) { proxy in
            SettingsLayout.mode(forWidth: proxy.size.width)
        } action: { mode in
            layout = mode
        }
    }

    // MARK: - Page

    /// The playbook editor brings its own title row; every other page gets
    /// the big title and a line on what it is for.
    private var showsPageHeader: Bool {
        !(pageSelection.page == .playbooks && (creatingPlaybook || editingPlaybook != nil))
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsPageHeader {
                VStack(alignment: .leading, spacing: 4) {
                    Text(pageSelection.page.title)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                    Text(pageSelection.page.subtitle)
                        .font(Theme.bodyFont)
                        .foregroundStyle(Palette.ink40)
                }
                // The close button floats over the top-right corner.
                .padding(.trailing, 40)
                .padding(.bottom, 20)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, isNarrow ? 16 : 28)
        .padding(.top, isNarrow ? 16 : 20)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var content: some View {
        switch pageSelection.page {
        case .general: generalPage
        case .license: licensePage
        case .appearance: appearancePage
        case .modules: modulesPage
        case .accounts: accountsPage
        case .playbooks: playbooksPage
        case .hotkeys: hotkeysPage
        }
    }

    /// Titled card sections, scrolling once they outgrow the panel.
    private func sections<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                content()
            }
            .padding(.bottom, 8)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ rows: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(title)
            SettingsCard(content: rows)
        }
    }

    // MARK: General

    private var generalPage: some View {
        sections {
            section(L10n.t(.setBehavior)) {
                SettingRow(title: L10n.t(.setLanguage), subtitle: L10n.t(.setLanguageSub)) {
                    languagePicker
                }
                Hairline(color: Palette.hairline)
                SettingRow(title: L10n.t(.setLaunch), subtitle: L10n.t(.setLaunchSub)) {
                    InstrumentToggle(
                        isOn: Binding(
                            get: { settings.launchAtLogin },
                            set: { settings.setLaunchAtLogin($0) }
                        )
                    )
                }
                Hairline(color: Palette.hairline)
                SettingRow(title: L10n.t(.setOutsideClick), subtitle: L10n.t(.setOutsideClickSub)) {
                    InstrumentToggle(isOn: $settings.closeOnOutsideClick)
                }
            }
            // The welcome tour: replay it now, or have it greet every launch.
            section(L10n.t(.obTour)) {
                SettingRow(title: L10n.t(.obTour), subtitle: L10n.t(.obTourSub)) {
                    PillButton(L10n.t(.obShow), systemName: "play.fill", size: .small) {
                        requestOnboarding()
                    }
                }
                Hairline(color: Palette.hairline)
                SettingRow(title: L10n.t(.obShowAtLaunch), subtitle: L10n.t(.obShowAtLaunchSub)) {
                    InstrumentToggle(isOn: $settings.showOnboardingAtLaunch)
                }
            }
            demoSection
            // The strip has no room for the sidebar's footer: version and
            // updates close the first page instead.
            if isNarrow {
                HStack(spacing: 10) {
                    versionLabel
                    Spacer(minLength: 0)
                    updateButton
                }
                .padding(.horizontal, 4)
            }
        }
    }

    /// Demo mode toggle and, while it is on, one button per sample live
    /// event — everything a promo recording needs from one page.
    private var demoSection: some View {
        let demo = services.demo
        return section(L10n.t(.setDemoSection)) {
            SettingRow(title: L10n.t(.setDemo), subtitle: L10n.t(.setDemoSub)) {
                InstrumentToggle(
                    isOn: Binding(
                        get: { demo.isActive },
                        set: { demo.setActive($0) }
                    )
                )
            }
            if demo.isActive {
                Hairline(color: Palette.hairline)
                SettingRow(title: L10n.t(.setDemoEvents), subtitle: L10n.t(.setDemoEventsSub)) {
                    HStack(spacing: 5) {
                        ForEach(DemoMode.sampleEvents, id: \.label) { sample in
                            PillButton(sample.label, size: .small) {
                                demo.fire(sample.event)
                            }
                            .accessibilityIdentifier("settings.demo.event.\(sample.label)")
                        }
                    }
                }
            }
        }
        .animation(Theme.stateSpring, value: demo.isActive)
    }

    private var languagePicker: some View {
        Menu {
            ForEach(AppLanguage.allCases) { lang in
                Button {
                    settings.language = lang
                } label: {
                    if settings.language == lang {
                        Label(lang.title, systemImage: "checkmark")
                    } else {
                        Text(lang.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(settings.language.title)
                    .font(Theme.subFont)
                    .fontWeight(.medium)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(Capsule().fill(Theme.textPrimary.opacity(0.10)))
            .overlay(Capsule().strokeBorder(Theme.textPrimary.opacity(0.12), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    // MARK: License

    private var licensePage: some View {
        sections {
            LicenseSettingsView(access: services.access, isEnforced: services.licensingEnforced)
        }
    }

    // MARK: Appearance

    private var appearancePage: some View {
        sections {
            section(L10n.t(.setAppearance)) {
                SettingRow(title: L10n.t(.setWidgetMaterial), subtitle: L10n.t(.setWidgetMaterialSub)) {
                    WindowSegmented(
                        options: [
                            (GlassAppearance.light, L10n.t(.setLight)),
                            (GlassAppearance.dark, L10n.t(.setDark)),
                            (GlassAppearance.auto, L10n.t(.setAuto)),
                        ],
                        selection: $settings.glassAppearance
                    )
                }
            }
        }
    }

    // MARK: Modules

    /// Not a scroll of cards: the order list scrolls itself and takes all
    /// the height the page has.
    private var modulesPage: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 0) {
                SettingsSectionHeader(L10n.t(.setModulesHint))
                SettingsCard {
                    ModulesOrderList(settings: settings)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
            SettingsCard {
                SettingRow(
                    title: L10n.t(.notesFolder),
                    subtitle: services.notesStore.folderURL.path
                        .replacingOccurrences(of: NSHomeDirectory(), with: "~")
                ) {
                    PillButton(L10n.t(.notesChange), size: .small) {
                        services.notesStore.pickFolder(activating: false)
                    }
                }
            }
        }
    }

    // MARK: Accounts

    private var accountsPage: some View {
        sections {
            section(L10n.t(.modEmail)) {
                EmailSetupView(service: services.emailService)
                    .padding(.bottom, 12)
                Hairline(color: Palette.hairline)
                SettingRow(title: L10n.t(.setSenderPictures), subtitle: L10n.t(.setSenderPicturesSub)) {
                    InstrumentToggle(
                        isOn: Binding(
                            get: { services.senderAvatars.isEnabled },
                            set: { services.senderAvatars.isEnabled = $0 }
                        )
                    )
                }
            }
            section(L10n.t(.modChats)) {
                ChatAccountsRows(service: services.chatsService, onAdd: addChatAccount)
            }
            // macOS manages calendar accounts (Internet Accounts); Pocket
            // reads them through EventKit, so this only points there.
            section(L10n.t(.modCalendar)) {
                SettingRow(title: L10n.t(.calSetAddCalendar), subtitle: L10n.t(.calSetAddedInSystemSettings)) {
                    PillButton(L10n.t(.calSetOpenInternetAccounts), size: .small) {
                        InternetAccounts.open()
                    }
                }
            }
            // Pocket's own sign-in only with direct sign-in on
            // (`CalendarDirectSignIn`), and not in demo mode nor in a build
            // without sign-in identifiers and no account left from another.
            let calendarAccounts = services.calendarAccounts
            if CalendarDirectSignIn.isEnabled,
               !calendarAccounts.accounts.isEmpty || !calendarAccounts.availableProviders.isEmpty {
                section(L10n.t(.calAccSection)) {
                    CalendarAccountsRows(accounts: calendarAccounts)
                }
            }
        }
    }

    /// Signing in happens in the Chats module: open it on its messenger
    /// picker. A module that is switched off comes on — the button would
    /// otherwise do nothing.
    private func addChatAccount() {
        if !settings.isEnabled(.chats) {
            settings.toggle(.chats)
        }
        services.chatsService.beginAddAccount()
        requestModule(.chats)
    }

    // MARK: Playbooks

    /// The editor replaces the page in place: a sheet would hang out of the
    /// panel and close it as a click outside.
    @ViewBuilder
    private var playbooksPage: some View {
        if creatingPlaybook {
            PlaybookEditorView(store: playbooks, existing: nil, layout: editorLayout) {
                creatingPlaybook = false
            }
            .id("new")
        } else if let playbook = editingPlaybook {
            PlaybookEditorView(store: playbooks, existing: playbook, layout: editorLayout) {
                editingPlaybook = nil
            }
            .id(playbook.id)
        } else {
            playbooksList
        }
    }

    /// A narrow panel gets the editor's single-column layout.
    private var editorLayout: PlaybookEditorView.Layout {
        isNarrow ? .panel : .page
    }

    private var playbooksList: some View {
        sections {
            VStack(alignment: .leading, spacing: 12) {
                if !playbooks.playbooks.isEmpty {
                    SettingsCard {
                        ForEach(playbooks.playbooks) { playbook in
                            HStack(spacing: 12) {
                                Image(systemName: playbook.icon)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Palette.ink)
                                    .frame(width: 30, height: 30)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(Palette.raised)
                                    )
                                Text(playbook.name)
                                    .font(Theme.bodyFont)
                                    .fontWeight(.medium)
                                    .foregroundStyle(Palette.ink)
                                Spacer(minLength: 0)
                                PillButton(L10n.t(.calEdit), size: .small) {
                                    editingPlaybook = playbook
                                }
                            }
                            .padding(.vertical, 10)
                            if playbook.id != playbooks.playbooks.last?.id {
                                Hairline(color: Palette.hairline)
                            }
                        }
                    }
                }
                PillButton(L10n.t(.playAdd), systemName: "plus") {
                    creatingPlaybook = true
                }
            }
        }
    }

    // MARK: Hotkeys

    private var hotkeysPage: some View {
        sections {
            section(L10n.t(.hkBuiltIn)) {
                SettingRow(title: L10n.t(.setOpenSettings)) {
                    keyCaps(["⌘", ","])
                }
            }
            // The global ones are the user's to rebind.
            VStack(alignment: .leading, spacing: 0) {
                SettingsSectionHeader(L10n.t(.hkGlobal))
                SettingsCard {
                    SettingRow(title: L10n.t(.setHideWidget), subtitle: L10n.t(.setHideWidgetSub)) {
                        HotkeyRecorder(action: .toggleWidgetHidden, hotkeys: services.hotkeys)
                    }
                    Hairline(color: Palette.hairline)
                    SettingRow(title: L10n.t(.setPinPanel), subtitle: L10n.t(.setPinPanelSub)) {
                        HotkeyRecorder(action: .togglePanelPin, hotkeys: services.hotkeys)
                    }
                    Hairline(color: Palette.hairline)
                    SettingRow(title: L10n.t(.setModeToggle), subtitle: L10n.t(.setModeToggleSub)) {
                        HotkeyRecorder(action: .toggleSettings, hotkeys: services.hotkeys)
                    }
                }
                Text(L10n.t(.hkHint))
                    .font(Theme.captionFont)
                    .foregroundStyle(Palette.ink40)
                    .padding(.leading, 4)
                    .padding(.top, 8)
            }
        }
    }

    private func keyCaps(_ symbols: [String]) -> some View {
        HStack(spacing: 4) {
            ForEach(symbols, id: \.self) { symbol in
                KeyCap(symbol: symbol)
            }
        }
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
}

// MARK: - Page list

/// The sidebar, or in a narrow panel the strip on top, plus the version
/// footer both share.
extension SettingsView {
    /// "‹ Back" (when the tour sent us here) and the settings title.
    private var titleRow: some View {
        HStack(spacing: 10) {
            if let onBack {
                PillButton(L10n.t(.obBack), systemName: "chevron.left", size: .small, action: onBack)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
            }
            Text(L10n.t(.setTitle))
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
        }
        .frame(height: 30)
        .animation(Theme.stateSpring, value: onBack != nil)
    }

    private func pageButton(_ item: Page, fillsWidth: Bool) -> some View {
        SidebarRow(page: item, isActive: pageSelection.page == item, fillsWidth: fillsWidth) {
            pageSelection.page = item
        }
        .accessibilityIdentifier("settings.page.\(item.rawValue)")
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            titleRow
                .padding(.horizontal, 8)
                .padding(.top, 16)
                .padding(.bottom, 16)
            ForEach(Page.allCases) { item in
                pageButton(item, fillsWidth: true)
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 8) {
                versionLabel
                updateButton
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 18)
        }
        .padding(.horizontal, 12)
        .frame(width: 200)
        .frame(maxHeight: .infinity)
        .background(Palette.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Palette.hairline)
                .frame(width: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.pages.sidebar")
    }

    /// The narrow panel's page list: the title row, then every page in one
    /// horizontally scrolling row that keeps the open page in view.
    private var pageStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            titleRow
                .padding(.horizontal, 20)
                // The close button floats over the top-right corner.
                .padding(.trailing, 40)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(Page.allCases) { item in
                            pageButton(item, fillsWidth: false)
                                .id(item)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .onAppear {
                    proxy.scrollTo(pageSelection.page, anchor: .center)
                }
                .onChange(of: pageSelection.page) { _, item in
                    withAnimation(Theme.stateSpring) {
                        proxy.scrollTo(item, anchor: .center)
                    }
                }
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.sidebar)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Palette.hairline)
                .frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.pages.strip")
    }

    private var versionLabel: some View {
        Text("Pocket \(Self.version)")
            .font(Theme.captionFont)
            .foregroundStyle(Palette.ink40)
    }

    /// Debug builds have no updater (see AppUpdater): the button is shown
    /// there too, greyed out, so the layout can be checked.
    private var updateButton: some View {
        PillButton(L10n.t(.setCheckUpdates), systemName: "arrow.down.circle", size: .small) {
            services.updater.checkForUpdates()
        }
        .disabled(!services.updater.isAvailable)
    }
}

/// One page in the sidebar or the strip: icon and name; the open page sits on a raised glass
/// tile with its icon in the accent.
private struct SidebarRow: View {
    let page: SettingsView.Page
    let isActive: Bool
    /// The sidebar's rows span its width; the strip's hug their label.
    var fillsWidth = true
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: page.icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isActive ? Palette.accent : Palette.ink60)
                    .frame(width: 18)
                Text(page.title)
                    .font(Theme.bodyFont)
                    .fontWeight(isActive ? .semibold : .regular)
                    .foregroundStyle(isActive ? Palette.ink : Palette.ink60)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
            .background(
                shape.fill(Theme.textPrimary.opacity(isActive ? 0.09 : hovered ? 0.05 : 0))
            )
            .contentShape(shape)
        }
        .buttonStyle(PressableStyle())
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.15), value: hovered)
    }
}

/// Drag-to-reorder module list with enable toggles (Settings → Modules).
struct ModulesOrderList: View {
    @Bindable var settings: AppSettings

    var body: some View {
        List {
            ForEach(settings.tabOrder) { tab in
                HStack(spacing: 10) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.ink40)
                    Image(systemName: tab.icon)
                        .font(Theme.iconSmallFont)
                        .foregroundStyle(Palette.ink60)
                        .frame(width: 20)
                    Text(tab.title)
                        .font(Theme.bodyFont)
                        .fontWeight(.medium)
                        .foregroundStyle(Palette.ink)
                    if ModuleTab.defaultTabs.contains(tab) {
                        Text(L10n.t(.setDefaultTag))
                            .font(Theme.subFont)
                            .foregroundStyle(Palette.ink40)
                    }
                    Spacer(minLength: 0)
                    // Settings is always on: no switch, only the drag handle.
                    if tab != StripLineup.alwaysEnabled {
                        InstrumentToggle(
                            isOn: Binding(
                                get: { settings.isEnabled(tab) },
                                set: { _ in settings.toggle(tab) }
                            )
                        )
                        .disabled(!settings.canToggle(tab))
                        .accessibilityIdentifier("settings.modules.toggle.\(tab.rawValue)")
                    }
                }
                .padding(.vertical, 3)
                .listRowSeparatorTint(Palette.hairline)
                .listRowBackground(Color.clear)
            }
            .onMove { source, destination in
                settings.moveTabs(fromOffsets: source, toOffset: destination)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
    }
}

/// Shared page selection so module UI can deep-link into a settings page
/// (e.g. "Set up account" → Accounts).
@MainActor
@Observable
final class SettingsPageSelection {
    var page: SettingsView.Page = .general
}
