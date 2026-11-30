import AppKit
import SwiftUI

/// The welcome tour, hosted in the widget panel's Settings slot, on the
/// panel's glass. One card per page: an illustration on top — the widget
/// itself, alive, over a colourful wallpaper its glass picks up — then the
/// words, then the way on.
struct OnboardingView: View {
    /// The page, owned by the widget so a settings detour can come back to it.
    @Binding var step: OnboardingStep
    var services: ModuleServices
    @Bindable var settings: AppSettings
    /// ✕, Esc and Start on the last page.
    let onClose: () -> Void

    /// Entry choreography: the card settles, the widget's strip pops in,
    /// its panel opens, then the words arrive.
    @State private var appeared = false

    /// The illustration's designed height; a shorter panel scales it down.
    static let cardHeight: CGFloat = 330
    /// Room the words and the footer need below the card.
    private static let textReserve: CGFloat = 236
    private static let minCardHeight: CGFloat = 160

    var body: some View {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                illustration(height: Self.cardHeight(forPanelHeight: proxy.size.height))
                    .padding(.horizontal, 14)
                    .padding(.top, 14)
                copy
                    .padding(.horizontal, 28)
                    .padding(.top, 22)
                Spacer(minLength: 0)
                footer
                    .padding(.horizontal, 24)
                    .padding(.bottom, 22)
            }
        }
        .onAppear {
            guard !appeared else { return }
            // One tick later, so the entry runs as its own transaction on
            // top of the panel's opening instead of merging into it.
            Task { appeared = true }
        }
    }

    /// The panel is user-sized (it shares the Settings size): the card
    /// gives up height first, the words never do.
    private static func cardHeight(forPanelHeight height: CGFloat) -> CGFloat {
        max(minCardHeight, min(cardHeight, height - textReserve))
    }

    private func go(to target: OnboardingStep) {
        guard target != step else { return }
        withAnimation(Theme.stateSpring) {
            step = target
        }
    }

    // MARK: - Illustration

    private func illustration(height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return ZStack {
            TourBackdrop()
            // Laid out at the designed height, scaled to the card.
            TourScene(step: step, appeared: appeared, hotkeys: services.hotkeys)
                .frame(height: Self.cardHeight)
                .scaleEffect(height / Self.cardHeight)
                .frame(height: height)
        }
        // A picture, not a control: only the close key takes clicks.
        .allowsHitTesting(false)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            GlassCloseButton {
                onClose()
            }
            .keyboardShortcut(.cancelAction)
            .padding(12)
        }
        .scaleEffect(appeared || Theme.reduceMotion ? 1 : 0.96)
        .opacity(appeared ? 1 : 0)
        .animation(Theme.stateSpring, value: appeared)
    }

    // MARK: - Copy

    private var copy: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                Text(step.title)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(step.body)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textPrimary.opacity(0.55))
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                OnboardingAction(step: step, services: services)
                    .padding(.top, 14)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(step)
            .transition(Self.copySwap)
        }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared || Theme.reduceMotion ? 0 : 8)
        .animation(Theme.stateSpring.delay(0.3), value: appeared)
    }

    private static var copySwap: AnyTransition {
        Theme.reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .opacity.combined(with: .offset(y: 6))
                    .animation(.easeOut(duration: 0.3).delay(0.1)),
                removal: .opacity.animation(.easeOut(duration: 0.12))
            )
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 8) {
            LaunchCheckbox(isOn: $settings.showOnboardingAtLaunch)
            Spacer(minLength: 0)
            if let previous = step.previous {
                PillButton(L10n.t(.obBack)) {
                    go(to: previous)
                }
                .transition(.opacity)
            }
            PillButton(L10n.t(step.isLast ? .obStart : .obNext), style: .primary) {
                if let next = step.next {
                    go(to: next)
                } else {
                    onClose()
                }
            }
            .keyboardShortcut(.defaultAction)
        }
        .overlay {
            PageDots(current: step, onSelect: go(to:))
        }
        .opacity(appeared ? 1 : 0)
        .animation(.easeOut(duration: 0.3).delay(0.4), value: appeared)
    }
}

// MARK: - Footer controls

/// Where the tour is: a dot per page, the current one stretched into a
/// pill. Each dot jumps to its page.
private struct PageDots: View {
    let current: OnboardingStep
    let onSelect: (OnboardingStep) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingStep.allCases) { item in
                let isCurrent = item == current
                Button {
                    onSelect(item)
                } label: {
                    Capsule()
                        .fill(Theme.textPrimary.opacity(isCurrent ? 0.9 : item.rawValue < current.rawValue ? 0.45 : 0.2))
                        .frame(width: isCurrent ? 18 : 6, height: 6)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.panelTitle)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: current)
    }
}

/// "Show at launch" — the welcome-window checkbox, on glass.
private struct LaunchCheckbox: View {
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                let box = RoundedRectangle(cornerRadius: 5, style: .continuous)
                box.fill(isOn ? Theme.accent : Theme.textPrimary.opacity(0.08))
                    .overlay(box.strokeBorder(isOn ? .clear : Theme.textPrimary.opacity(0.25), lineWidth: 1))
                    .overlay {
                        if isOn {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .heavy))
                                .foregroundStyle(Theme.inkOnAccent)
                                .transition(.scale(scale: 0.5).combined(with: .opacity))
                        }
                    }
                    .frame(width: 16, height: 16)
                Text(L10n.t(.obShowAtLaunch))
                    .font(Theme.subFont)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .animation(.easeOut(duration: 0.15), value: isOn)
    }
}

// MARK: - Page actions

/// The one real thing a page can do: grant access, connect an account,
/// pick the notes folder. Shows the state once it is done.
private struct OnboardingAction: View {
    let step: OnboardingStep
    var services: ModuleServices

    /// Not observable — read on appearance, set by the guide on success.
    @State private var accessibilityTrusted = WindowLayoutService.isTrusted

    var body: some View {
        switch step {
        case .calendar:
            calendarAction
        case .mail:
            if let config = services.emailService.config {
                StatusChip(text: config.email)
            } else {
                PillButton(L10n.t(.obConnect), systemName: "at", size: .small) {
                    // Setup lives in the module: open it on the sign-in
                    // choice, the same setup Settings shows.
                    services.emailService.beginSetup()
                    NotificationCenter.default.post(
                        name: .pocketShowModule,
                        object: nil,
                        userInfo: ["tab": ModuleTab.email.rawValue]
                    )
                }
            }
        case .playbooks:
            HStack(spacing: 8) {
                // Playbooks arrange windows, which takes Accessibility.
                if accessibilityTrusted {
                    StatusChip(text: L10n.t(.obAccessGranted))
                } else {
                    PillButton(L10n.t(.obAllowAccess), systemName: "macwindow", size: .small) {
                        WindowLayoutService.requestAccess {
                            accessibilityTrusted = true
                        }
                    }
                }
                PillButton(L10n.t(.playAdd), systemName: "plus", size: .small) {
                    requestSettings(page: .playbooks)
                }
            }
        case .notes:
            notesFolder
        case .assistant:
            if let config = services.assistantService.config {
                StatusChip(text: config.provider.title)
            } else {
                PillButton(L10n.t(.obConnect), systemName: "sparkles", size: .small) {
                    // Setup lives in the module: open it on the chooser.
                    NotificationCenter.default.post(
                        name: .pocketShowModule,
                        object: nil,
                        userInfo: ["tab": ModuleTab.assistant.rawValue]
                    )
                }
            }
        case .welcome, .ready:
            EmptyView()
        }
    }

    /// The system permission, then the online accounts: those connected,
    /// and "Sign in with …" for another — either way in is enough.
    private var calendarAction: some View {
        let accounts = services.calendarAccounts
        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { calendarStatus }
                VStack(alignment: .leading, spacing: 8) { calendarStatus }
            }
            let providers = accounts.availableProviders
            if !providers.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { signInPills(providers, label: { L10n.f(.calAccSignInWith, $0.name) }) }
                    HStack(spacing: 8) { signInPills(providers, label: \.name) }
                }
                CalendarSignInLine(accounts: accounts, accountID: nil)
                    .frame(maxWidth: 360, alignment: .leading)
            }
        }
        .animation(Theme.stateSpring, value: accounts.signInState)
    }

    /// The system permission's state or button, then a chip per connected
    /// account.
    @ViewBuilder
    private var calendarStatus: some View {
        let calendar = services.calendarService
        if calendar.systemCalendarsNeedPermission {
            if calendar.systemPermissionRefused {
                PillButton(L10n.t(.obOpenPrivacy), systemName: "lock", size: .small) {
                    PermissionGuide.shared.show(.calendars) {
                        Task { await calendar.requestAccess() }
                    }
                }
            } else {
                PillButton(L10n.t(.calAccAllowMacCalendars), systemName: "calendar", size: .small) {
                    Task { await calendar.requestAccess() }
                }
            }
        } else {
            StatusChip(text: L10n.t(.obAccessGranted))
        }
        ForEach(services.calendarAccounts.accounts) { account in
            StatusChip(text: account.address)
        }
    }

    private func signInPills(
        _ providers: [SignInProviderKind],
        label: @escaping (SignInProviderKind) -> String
    ) -> some View {
        ForEach(providers, id: \.self) { kind in
            PillButton(label(kind), systemName: "plus", size: .small) {
                Task { await services.calendarAccounts.signIn(with: kind) }
            }
            .disabled(services.calendarAccounts.signInState.isWaiting)
        }
    }

    private var notesFolder: some View {
        let path = services.notesStore.folderURL.path
            .replacingOccurrences(of: NSHomeDirectory(), with: "~")
        return HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                Text(path)
                    .font(Theme.readoutSFont)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(Capsule().fill(Theme.textPrimary.opacity(0.06)))
            if services.notesStore.isActive {
                PillButton(L10n.t(.notesChange), size: .small) {
                    services.notesStore.pickFolder(activating: false)
                }
            } else {
                // The default folder sits in Documents — this is where
                // macOS asks for it, not at launch.
                PillButton(L10n.t(.obAllowAccess), systemName: "folder", size: .small) {
                    services.notesStore.activate()
                }
            }
        }
    }
}

/// "● done" — the connected state, as the settings' integrations read it.
private struct StatusChip: View {
    let text: String

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(Theme.accent)
                .frame(width: 6, height: 6)
                .shadow(color: Theme.accent.opacity(0.7), radius: 3)
            Text(text)
                .font(Theme.subFont)
                .fontWeight(.medium)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(Capsule().fill(Theme.textPrimary.opacity(0.06)))
    }
}
