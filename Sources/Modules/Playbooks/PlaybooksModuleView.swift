import AppKit
import SwiftUI

/// "Playbooks" module: the last-run playbook as a hero card with Run, the
/// rest as one grouped list — symbol, name over a one-line recipe of its
/// steps, a run button — ending in "Add playbook…", which opens the editor
/// right here in the panel. Clicking the hero or a row outside its run
/// button opens the playbook: a hero card with Run and
/// its steps in order, so it is clear what running it will do, Delete, and
/// Edit, which opens the same editor filled with it. With no playbook at all the
/// module is the empty message over "Add playbook…". A quiet register
/// underneath reports failures of the last run.
struct PlaybooksModuleView: View {
    var store: PlaybookStore
    var runner: PlaybookRunner

    /// Playbook that just finished — it shows a checkmark for 3 s.
    @State private var justRanID: UUID?
    /// Where the module is; read through `shown`.
    @State private var route: PlaybooksRoute = .list
    /// Opened playbook whose Delete was clicked once and waits for the
    /// confirming click.
    @State private var confirmingDeleteID: UUID?
    /// Not observable — re-read on appearance, set by the guide on success.
    @State private var accessibilityTrusted = WindowLayoutService.isTrusted

    /// Some playbook arranges windows, which silently does nothing without
    /// Accessibility — say so where the playbooks are run.
    private var needsAccessibility: Bool {
        !accessibilityTrusted && store.playbooks.contains { $0.steps.contains { $0.layout != .none } }
    }

    /// The route on screen: an opened or edited playbook deleted meanwhile
    /// (in Settings, or by the editor itself) drops back to the list.
    private var shown: PlaybooksRoute {
        route.resolved(existing: store.playbooks.map(\.id))
    }

    private func show(_ route: PlaybooksRoute) {
        withAnimation(.snappy) { self.route = route }
    }

    var body: some View {
        let isEditing = shown.isEditor
        return VStack(spacing: 10) {
            if store.playbooks.isEmpty, !isEditing {
                emptyScreen
            } else {
                screens
            }
            // The editor gets the whole panel: at the smallest size there
            // is no room to spare, and it has its own access hint.
            if !isEditing {
                if needsAccessibility {
                    accessNotice
                }
                if let last = runner.lastRun, !last.result.failures.isEmpty {
                    runRegister(last)
                }
            }
        }
        .onAppear { accessibilityTrusted = WindowLayoutService.isTrusted }
        .disarmsDelete($confirmingDeleteID)
        .onChange(of: runner.lastRun) { _, record in
            guard let record else { return }
            justRanID = record.playbook.id
            Task {
                try? await Task.sleep(for: .seconds(3))
                if justRanID == record.playbook.id, runner.lastRun == record {
                    justRanID = nil
                }
            }
        }
    }

    /// The list with whatever is opened laid over it. The list stays
    /// mounted underneath, so Back finds it at the same scroll position.
    private var screens: some View {
        let shown = shown
        return ZStack {
            list
                .opacity(shown == .list ? 1 : 0)
                .allowsHitTesting(shown == .list)
                .accessibilityHidden(shown != .list)
            switch shown {
            case .list:
                EmptyView()
            case .playbook(let id):
                if let playbook = store.playbooks.first(where: { $0.id == id }) {
                    opened(playbook)
                        .transition(.opacity)
                }
            case .editor(let id):
                editor(for: id)
                    .transition(.opacity)
            }
        }
    }

    // MARK: - Empty

    /// No playbook yet: the empty message, centred in the free space, over
    /// the button that adds the first one.
    private var emptyScreen: some View {
        ModuleEmptyScreen(label: L10n.t(.playNoneTitle), sublabel: L10n.t(.playNoneSub)) {
            ModuleButton(label: L10n.t(.playAdd), kind: .light) {
                show(.editor(nil))
            }
        }
    }

    // MARK: - List

    /// The hero: the last playbook run, else the first one.
    private var featured: Playbook? {
        if let last = runner.lastRun,
           let current = store.playbooks.first(where: { $0.id == last.playbook.id }) {
            return current
        }
        return store.playbooks.first
    }

    private var list: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                if let featured {
                    // Like a row: a click outside Run opens the playbook.
                    hero(featured)
                        .contentShape(Rectangle())
                        .onTapGesture { show(.playbook(featured.id)) }
                }
                // Every playbook, the featured one too: the hero is a
                // shortcut to one of them, the list is the whole set.
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: L10n.t(.modPlaybooks), trailing: "\(store.playbooks.count)")
                    GroupedCard {
                        ForEach(store.playbooks) { playbook in
                            row(for: playbook)
                        }
                        AddRow(label: L10n.t(.playAdd)) {
                            show(.editor(nil))
                        }
                    }
                }
            }
        }
    }

    /// Run runs the playbook in place; a click anywhere else on the row
    /// opens it.
    private func row(for playbook: Playbook) -> some View {
        let isRunningThis = runner.runningPlaybookID == playbook.id
        let justRan = justRanID == playbook.id
        return HStack(alignment: .center, spacing: 12) {
            IconTile(systemName: playbook.icon)
            labels(playbook.name, weight: .medium, detail: summary(for: playbook), detailLines: 1)
            Spacer(minLength: 0)
            if justRan {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .transition(.opacity)
            }
            CircleGlassButton(systemName: "play.fill", size: 30, solid: isRunningThis) {
                // Stays enabled during a run so the click is not passed on to
                // the row, which would open the playbook; the runner ignores it.
                runner.run(playbook)
            }
            .opacity(runner.isRunning && !isRunningThis ? 0.5 : 1)
            .help(L10n.t(.asstPlaybookRun))
        }
        .groupedRow(isLast: false)
        .onTapGesture { show(.playbook(playbook.id)) }
        .animation(.easeOut(duration: 0.15), value: justRan)
    }

    /// The two lines of a row: what it is over what it does.
    private func labels(_ title: String, weight: Font.Weight? = nil, detail: String?, detailLines: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Theme.bodyFont)
                .fontWeight(weight)
                .lineLimit(1)
                .foregroundStyle(Theme.textPrimary)
            if let detail {
                Text(detail)
                    .font(Theme.subFont)
                    .lineLimit(detailLines)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    // MARK: - Opened playbook

    /// One playbook on its own: Back, Delete and Edit pinned on top, then
    /// the hero card with Run and the steps in order.
    private func opened(_ playbook: Playbook) -> some View {
        let confirming = confirmingDeleteID == playbook.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ModuleButton(label: L10n.t(.playBack), systemName: "chevron.left", height: 28) {
                    show(.list)
                }
                Spacer(minLength: 0)
                PlaybookTrashButton(playbook: playbook, armedID: $confirmingDeleteID) {
                    withAnimation(.snappy) {
                        store.remove(playbook)
                        route = .list
                    }
                }
                // Edit gives up its label while Delete shows one: both do
                // not fit beside Back at the smallest panel size.
                ModuleButton(
                    label: confirming ? nil : L10n.t(.calEdit),
                    systemName: "pencil",
                    height: 28
                ) {
                    show(.editor(playbook.id))
                }
                .help(L10n.t(.calEdit))
            }
            .animation(Theme.stateSpring, value: confirming)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    hero(playbook)
                    steps(of: playbook)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Editor

    /// The Settings editor in its panel layout: empty for a new playbook,
    /// filled for an existing one. It works on a draft of its own, so
    /// leaving it any way but Save — Back, or the panel closed by hand —
    /// changes nothing. Done leads back to where it was opened from: the
    /// list after adding, the playbook after editing, the list again when
    /// that playbook was just deleted.
    private func editor(for id: UUID?) -> some View {
        PlaybookEditorView(
            store: store,
            existing: store.playbooks.first { $0.id == id },
            layout: .panel
        ) {
            show(PlaybooksRoute.editor(id).back.resolved(existing: store.playbooks.map(\.id)))
        }
        .id(id)
    }

    // MARK: - Hero

    private func hero(_ playbook: Playbook) -> some View {
        let isRunningThis = runner.runningPlaybookID == playbook.id
        return HeroCard {
            if let last = runner.lastRun, last.playbook.id == playbook.id {
                HStack(spacing: 7) {
                    StatusDot()
                    Text(L10n.f(.playLastRun, Self.timeFormatter.string(from: last.finishedAt)))
                        .heroCaption()
                        .monospacedDigit()
                }
            }
            HStack(spacing: 12) {
                IconTile(systemName: playbook.icon, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(playbook.name)
                        .font(Theme.heroFont)
                        .lineLimit(1)
                        .foregroundStyle(Theme.textPrimary)
                    Text(summary(for: playbook))
                        .font(Theme.subFont)
                        .lineLimit(1)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            HStack(spacing: 4) {
                ForEach(playbook.appBundleIDs.prefix(6), id: \.self) { bundleID in
                    if let icon = AppVisuals.icon(for: bundleID) {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 24, height: 24)
                            .help(AppVisuals.name(for: bundleID) ?? bundleID)
                    }
                }
                Spacer(minLength: 0)
                ModuleButton(
                    label: L10n.t(.asstPlaybookRun),
                    systemName: justRanID == playbook.id ? "checkmark" : "play.fill",
                    kind: .accent,
                    height: 34,
                    enabled: !runner.isRunning || isRunningThis
                ) {
                    runner.run(playbook)
                }
            }
        }
    }

    private static let timeFormatter = DateFormatter(format: "HH:mm")

    // MARK: - Steps

    /// What the playbook does, in the order it does it.
    private func steps(of playbook: Playbook) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: L10n.t(.playSteps), trailing: "\(playbook.steps.count)")
            if playbook.steps.isEmpty {
                Text(L10n.t(.playEmpty))
                    .font(Theme.subFont)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, 4)
            } else {
                GroupedCard {
                    ForEach(Array(playbook.steps.enumerated()), id: \.element.id) { index, step in
                        stepRow(step, number: index + 1, isLast: index == playbook.steps.count - 1)
                    }
                }
            }
        }
    }

    private func stepRow(_ step: PlaybookStep, number: Int, isLast: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            IconTile(systemName: step.kind.icon)
            labels(step.kind.title, detail: detail(for: step), detailLines: 2)
            Spacer(minLength: 8)
            Text("\(number)")
                .font(Theme.subFont)
                .monospacedDigit()
                .foregroundStyle(Theme.textQuaternary)
        }
        .groupedRow(isLast: isLast)
    }

    /// The specifics of a step: which apps and how they are laid out, which
    /// shortcut, how long, which sites.
    private func detail(for step: PlaybookStep) -> String? {
        var parts: [String] = []
        switch step.kind {
        case .openApps:
            if !step.bundleIDs.isEmpty {
                parts.append(step.bundleIDs.map { AppVisuals.name(for: $0) ?? $0 }.joined(separator: ", "))
            }
            if step.layout != .none { parts.append(step.layout.title) }
        case .closeOtherApps:
            break
        case .runShortcut, .setFocus:
            if !step.shortcut.isEmpty { parts.append(step.shortcut) }
        case .startTimer:
            parts.append(L10n.f(.ageMin, step.minutes))
        case .openURLs:
            if !step.urls.isEmpty { parts.append(step.urls.map { URL(string: $0)?.host ?? $0 }.joined(separator: ", ")) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "3 apps · Three columns · focus · 25 min" — one token per step.
    private func summary(for playbook: Playbook) -> String {
        var parts: [String] = []
        for step in playbook.steps {
            switch step.kind {
            case .openApps:
                parts.append(L10n.f(.playApps, step.bundleIDs.count))
                if step.layout != .none { parts.append(step.layout.title) }
            case .closeOtherApps: parts.append(L10n.t(.playCloseRest))
            case .runShortcut: parts.append(step.shortcut.isEmpty ? step.kind.title : step.shortcut)
            case .setFocus: parts.append(L10n.t(.playFocus))
            case .startTimer: parts.append(L10n.f(.ageMin, step.minutes))
            case .openURLs: parts.append(L10n.f(.playLinks, step.urls.count))
            }
        }
        return parts.isEmpty ? L10n.t(.playEmpty) : parts.joined(separator: " · ")
    }

    // MARK: - Access notice

    /// One quiet line under the list.
    private func notice<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 10, content: content)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous))
    }

    private var accessNotice: some View {
        notice {
            Image(systemName: "macwindow")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text(L10n.t(.playAccessNeeded))
                .font(Theme.subFont)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ModuleButton(label: L10n.t(.obAllowAccess), kind: .accent, height: 28) {
                WindowLayoutService.requestAccess {
                    accessibilityTrusted = true
                }
            }
        }
    }

    // MARK: - Run register

    /// "«Работа» — закрыто 6, ошибок 1". Shown only when something failed:
    /// success already has its checkmark in the row.
    private func runRegister(_ last: PlaybookRunner.RunRecord) -> some View {
        notice {
            StatusDot(color: Theme.critical, size: 5)
            Text(registerText(last))
                .font(Theme.subFont)
                .lineLimit(1)
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 0)
        }
    }

    private func registerText(_ last: PlaybookRunner.RunRecord) -> String {
        var parts: [String] = []
        if last.result.closed > 0 { parts.append(L10n.f(.playClosed, last.result.closed)) }
        if last.result.opened > 0 { parts.append(L10n.f(.playOpened, last.result.opened)) }
        parts.append(L10n.f(.playErrors, last.result.failures.count))
        return "«\(last.playbook.name)» — \(parts.joined(separator: ", "))"
    }
}

/// The trash button of an opened playbook and of its editor in the panel.
/// Delete asks first: the first click grows it a "Delete" label for a few
/// seconds (see `disarmsDelete`), the second one deletes.
struct PlaybookTrashButton: View {
    let playbook: Playbook
    /// The playbook whose Delete was clicked once.
    @Binding var armedID: UUID?
    let onDelete: () -> Void

    var body: some View {
        let confirming = armedID == playbook.id
        ModuleButton(
            label: confirming ? L10n.t(.calDelete) : nil,
            systemName: "trash",
            height: 28,
            tint: Theme.critical.opacity(0.9)
        ) {
            $armedID.confirmDelete(of: playbook.id, onDelete)
        }
        .help(L10n.t(.calDelete))
        .accessibilityLabel(L10n.t(confirming ? .calConfirmDelete : .calDelete))
    }
}

extension Binding where Value == UUID? {
    /// One click on Delete: the first arms it, the second runs `delete`.
    @MainActor
    func confirmDelete(of id: UUID, _ delete: () -> Void) {
        let confirmed = wrappedValue == id
        wrappedValue = confirmed ? nil : id
        if confirmed { delete() }
    }
}

extension View {
    /// Takes back a Delete that got no second click for three seconds.
    func disarmsDelete(_ armedID: Binding<UUID?>) -> some View {
        task(id: armedID.wrappedValue) {
            guard armedID.wrappedValue != nil, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            armedID.wrappedValue = nil
        }
    }
}
