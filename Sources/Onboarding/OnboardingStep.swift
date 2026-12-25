/// Pages of the welcome tour, in order. Module pages wear their module's
/// own name, as the widget's panel header does.
enum OnboardingStep: Int, CaseIterable, Identifiable {
    case welcome
    case calendar
    case mail
    case playbooks
    case notes
    case assistant
    case ready

    var id: Int { rawValue }

    private var spec: (tab: ModuleTab?, title: L10nKey?, body: L10nKey) {
        switch self {
        case .welcome: (nil, nil, .obWelcomeBody)
        case .calendar: (.calendar, .obCalendarTitle, .obCalendarBody)
        case .mail: (.email, .obMailTitle, .obMailBody)
        case .playbooks: (.playbooks, .obPlaybooksTitle, .obPlaybooksBody)
        case .notes: (.notes, .obNotesTitle, .obNotesBody)
        case .assistant: (.assistant, .obAssistantTitle, .obAssistantBody)
        case .ready: (nil, .obFinishTitle, .obFinishBody)
        }
    }

    /// The module the page presents, if any.
    var tab: ModuleTab? { spec.tab }
    @MainActor var title: String { spec.title.map { L10n.t($0) } ?? "Pocket" }
    @MainActor var body: String { L10n.t(spec.body) }

    /// The stage panel's header — the module name, as on the widget.
    @MainActor var panelTitle: String {
        tab?.title ?? L10n.t(self == .ready ? .obReadyKicker : .obWelcomeKicker)
    }

    var next: OnboardingStep? { OnboardingStep(rawValue: rawValue + 1) }
    var previous: OnboardingStep? { OnboardingStep(rawValue: rawValue - 1) }
    var isLast: Bool { next == nil }
}
