import AppKit
import SwiftUI

/// Choosing who answers, inside the Assistant module: one card each for
/// Claude, ChatGPT and an own key. Every decision is made by
/// `AssistantSetupFlow`; this view draws its cards and passes on clicks.
struct AssistantSetupView: View {
    var flow: AssistantSetupFlow
    /// Removes the saved provider.
    let onDisconnect: () -> Void

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            if flow.phase == .ownKey {
                AssistantKeyForm(flow: flow)
            } else {
                chooser
            }
        }
        .animation(Theme.stateSpring, value: flow.phase)
        .animation(Theme.stateSpring, value: flow.facts)
        .onAppear {
            flow.setVisible(true)
            Task { await flow.refresh() }
        }
        .onDisappear { flow.setVisible(false) }
        // Sign-in happens in Terminal and the browser. The panel stays open
        // meanwhile, so the waiting card is still there to connect and open
        // the chat when the person comes back.
        .holdsPanel(while: flow.waitingProvider != nil)
        // Back from Terminal or the browser: something may be installed now.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await flow.refresh() }
        }
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: L10n.t(.asstChoose))
            ForEach(AssistantProvider.allCases) { provider in
                AssistantProviderCardView(provider: provider, card: flow.card(for: provider)) { action in
                    perform(action, on: provider)
                }
            }
            if flow.canClose {
                HStack {
                    Spacer(minLength: 0)
                    ModuleButton(label: L10n.t(.asstDisconnect), tint: Theme.critical, action: onDisconnect)
                }
            }
        }
    }

    private func perform(_ action: AssistantProviderCard.Action, on provider: AssistantProvider) {
        switch action {
        case .connect where !provider.isCLI: flow.openKeyForm()
        case .connect: Task { await flow.connect(provider) }
        case .signIn, .installAndSignIn: flow.startSignIn(provider)
        case .cancel: flow.cancelWaiting()
        }
    }
}

/// One provider: what was found and the one thing to do.
private struct AssistantProviderCardView: View {
    let provider: AssistantProvider
    let card: AssistantProviderCard
    let onAction: (AssistantProviderCard.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading
            SetupCardNote(text: note)
            if card.status == .noInstaller {
                manualSteps
            }
            if let failure = card.failure {
                SetupCardNote(text: Self.text(for: failure), color: Theme.critical)
            }
            if let action = card.action {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    ModuleButton(label: label(for: action), kind: action == .cancel || !provider.isCLI ? .ghost : .light) {
                        onAction(action)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .assistantCard(radius: Theme.groupRadius)
    }

    /// Provider name on the left, its state on the right.
    private var heading: some View {
        // Good news: found, connected.
        let highlighted = card.status == .connected || card.status == .found
        return HStack(spacing: 8) {
            Text(provider.isCLI ? provider.title : L10n.t(.asstOwnKey))
                .font(Theme.headlineFont)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let status {
                HStack(spacing: 6) {
                    if card.status == .testing || card.status == .waiting {
                        BlinkingDot(color: Theme.accent, size: 5)
                    } else if highlighted {
                        StatusDot()
                    }
                    Text(status)
                        .font(Theme.subFont)
                        .lineLimit(1)
                        .foregroundStyle(highlighted ? Theme.textSecondary : Theme.textTertiary)
                }
            }
        }
    }

    private var status: String? {
        switch card.status {
        case .connected: L10n.t(.mailCheckOk)
        case .found: provider.isCLI ? L10n.t(.asstFound) : nil
        case .signedOut: L10n.t(.asstSignedOut)
        case .missing: L10n.t(.asstMissing)
        case .testing: L10n.t(.mailChecking)
        case .waiting: L10n.t(.asstWaiting)
        case .appOnly, .noInstaller: nil
        }
    }

    private var note: String {
        switch card.status {
        case .appOnly: L10n.f(.asstAppFound, provider.title)
        case .waiting: L10n.t(.asstWaitingSub)
        case .noInstaller: L10n.t(.asstManualIntro)
        default:
            switch provider {
            case .claudeCode: L10n.t(.asstProviderClaude)
            case .codex: L10n.t(.asstProviderCodex)
            case .api: L10n.t(.asstProviderAPI)
            }
        }
    }

    /// Nothing on this Mac can install the program: the steps, to be done
    /// by hand. Pocket does not install Node for the person.
    private var manualSteps: some View {
        let steps = [L10n.t(.asstManualNode)]
            + AssistantSetupPlan.manualCommands(for: provider).map { L10n.f(.asstManualRun, $0) }
            + [L10n.t(.asstManualDone)]
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(index + 1).")
                        .monospacedDigit()
                        .foregroundStyle(Theme.textTertiary)
                    Text(step)
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(Theme.subFont)
            }
        }
    }

    private func label(for action: AssistantProviderCard.Action) -> String {
        switch action {
        case .connect where !provider.isCLI: L10n.t(card.status == .connected ? .calEdit : .asstSetUp)
        case .connect: L10n.t(.mailConnect)
        case .signIn: L10n.t(.asstSignIn)
        case .installAndSignIn: L10n.t(.asstInstallSignIn)
        case .cancel: L10n.t(.mailCancel)
        }
    }

    private static func text(for failure: AssistantSetupFailure) -> String {
        switch failure {
        case .timedOut: L10n.t(.asstTimedOut)
        case .terminal: L10n.t(.asstTerminalFailed)
        case .notSaved: L10n.t(.mailErrorNotSaved)
        case .notInstalled, .other: L10n.t(.asstFailed)
        }
    }
}

/// The own-key form: presets, base URL, model, API key.
private struct AssistantKeyForm: View {
    var flow: AssistantSetupFlow

    var body: some View {
        let draft = Bindable(flow).draft
        let card = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: L10n.t(.asstOwnKey))
            presetRow
            VStack(spacing: 0) {
                field { TextField(L10n.t(.asstBaseURL), text: draft.baseURL) }
                Hairline()
                field { TextField(L10n.t(.asstModel), text: draft.model) }
                Hairline()
                field { SecureField(L10n.t(.asstKey), text: draft.key) }
            }
            .background(Theme.cardFill, in: card)
            SetupCardNote(text: L10n.t(.asstKeyHint))
                .padding(.horizontal, 4)
            if let failure = flow.keyFailure {
                SetupCardNote(text: Self.text(for: failure), color: Theme.critical)
                    .padding(.horizontal, 4)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                ModuleButton(label: L10n.t(.mailCancel)) {
                    flow.back()
                }
                ModuleButton(
                    label: flow.isTestingKey ? L10n.t(.mailChecking) : L10n.t(.mailConnect),
                    kind: .light,
                    enabled: flow.canConnectKey
                ) {
                    Task { await flow.connectKey() }
                }
            }
        }
        .animation(Theme.stateSpring, value: flow.keyFailure)
    }

    private var presetRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(AssistantAPIPreset.all) { preset in
                    AssistantChip(title: preset.title, height: 32, selected: AssistantAPIPreset.matching(flow.draft.baseURL) == preset) {
                        flow.applyPreset(preset)
                    }
                }
            }
        }
    }

    private func field<Field: View>(@ViewBuilder _ content: () -> Field) -> some View {
        content()
            .textFieldStyle(.plain)
            .font(Theme.bodyFont)
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
    }

    private static func text(for failure: AssistantSetupFlow.KeyFailure) -> String {
        switch failure {
        case .refused(let message): message
        case .notSaved: L10n.t(.mailErrorNotSaved)
        }
    }
}

private struct SetupCardNote: View {
    let text: String
    var color: Color = Theme.textTertiary

    var body: some View {
        Text(text)
            .font(Theme.subFont)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
