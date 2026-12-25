import SwiftUI

/// "Add calendar": the empty module, and the page opened on demand. One
/// tile per provider, in the look of the Chats messenger picker; a tile
/// opens that provider's steps. Accounts are added in System Settings ▸
/// Internet Accounts, and the service notices the new calendar by itself.
/// Back goes through the panel header.
struct AddCalendarPage: View {
    var service: CalendarService

    var body: some View {
        Group {
            if let guide = CalendarProviderGuide.all.first(where: { $0.id == service.addCalendarProvider }) {
                CalendarProviderSteps(service: service, guide: guide)
                    .transition(.opacity)
            } else {
                tiles
            }
        }
        .animation(Theme.stateSpring, value: service.addCalendarProvider)
    }

    private var tiles: some View {
        GeometryReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 18) {
                    VStack(spacing: 6) {
                        Text(L10n.t(.addCalTitle))
                            .font(Theme.headlineFont)
                            .foregroundStyle(Theme.textSecondary)
                        Text(L10n.t(.addCalSub))
                            .font(Theme.subFont)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 16)
                    }
                    // The empty module without access: grant it here too,
                    // not only behind a provider's tile.
                    if service.systemCalendarsNeedPermission {
                        CalendarAccessButton(service: service)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                        ForEach(CalendarProviderGuide.all, content: tile)
                    }
                    .frame(maxWidth: 360)
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
        .animation(Theme.stateSpring, value: service.systemCalendarsNeedPermission)
    }

    private func tile(_ guide: CalendarProviderGuide) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous)
        return Button {
            service.pickProvider(guide.id)
        } label: {
            VStack(spacing: 8) {
                IconTile(systemName: guide.icon, size: 36)
                VStack(spacing: 1) { CalendarProviderName(guide: guide) }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 96)
            .background(Theme.cardFill, in: shape)
            .overlay(shape.stroke(Theme.hairlineSoft, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(PressableStyle())
    }
}

/// The provider's name over its smaller second line, when it has one.
private struct CalendarProviderName: View {
    let guide: CalendarProviderGuide

    var body: some View {
        Text(guide.name)
            .font(Theme.headlineFont)
            .foregroundStyle(Theme.textPrimary)
            .lineLimit(1)
        if let detail = guide.detail {
            Text(detail)
                .font(Theme.captionFont)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
        }
    }
}

/// One provider's steps, from its `CalendarProviderGuide`: "Allow access
/// to calendars" first while the system calendars wait for the permission,
/// then the steps in System Settings, the note and link, and "Open
/// Settings". Nothing opens Settings except that click.
private struct CalendarProviderSteps: View {
    var service: CalendarService
    let guide: CalendarProviderGuide

    var body: some View {
        let needsAccess = service.systemCalendarsNeedPermission
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    IconTile(systemName: guide.icon, size: 30)
                    VStack(alignment: .leading, spacing: 1) { CalendarProviderName(guide: guide) }
                }
                VStack(alignment: .leading, spacing: 10) {
                    if needsAccess {
                        // Once refused, the step says where to turn it on.
                        step(1, L10n.t(service.systemPermissionRefused ? .addCalStepRefused : .addCalStepAllow)) {
                            CalendarAccessButton(service: service)
                        }
                    }
                    ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, text in
                        step(index + (needsAccess ? 2 : 1), text) {}
                    }
                }
                if let note = guide.note {
                    Label(note, systemImage: "exclamationmark.triangle")
                        .font(Theme.subFont)
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let link = guide.passwordLink {
                    Link(destination: link) {
                        Label(L10n.t(.addCalYandexPasswordLink), systemImage: "arrow.up.right.square")
                            .font(Theme.subFont)
                    }
                    .foregroundStyle(Theme.accent)
                }
                VStack(spacing: 6) {
                    ModuleButton(label: L10n.t(.addCalOpenSettings), systemName: "gear", kind: .light) {
                        InternetAccounts.open()
                    }
                    Text(L10n.t(.addCalWatching))
                        .font(Theme.captionFont)
                        .foregroundStyle(Theme.textQuaternary)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: 360, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
    }

    private func step(_ number: Int, _ text: String, @ViewBuilder extra: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number)")
                .font(Theme.captionFont.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 18, height: 18)
                .background(Circle().fill(Theme.raisedFill))
            VStack(alignment: .leading, spacing: 6) {
                Text(text)
                    .font(Theme.subFont)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                extra()
            }
        }
    }
}

/// "Allow access to calendars" while the question is unanswered; once
/// refused, a button to the Privacy ▸ Calendars pane.
private struct CalendarAccessButton: View {
    var service: CalendarService

    var body: some View {
        let refused = service.systemPermissionRefused
        ModuleButton(
            label: L10n.t(refused ? .addCalOpenPrivacy : .addCalAllowButton),
            systemName: refused ? "lock" : "calendar",
            kind: .light,
            height: 26
        ) {
            if refused {
                PermissionGuide.shared.show(.calendars) {
                    Task { await service.requestAccess() }
                }
            } else {
                Task { await service.requestAccess() }
            }
        }
    }
}

/// "Done, calendar added" over the calendar for a moment after the page
/// saw a new calendar land.
struct CalendarAddedBanner: View {
    var service: CalendarService

    var body: some View {
        if service.calendarWasAdded {
            Label(L10n.t(.addCalAdded), systemImage: "checkmark.circle.fill")
                .font(Theme.subFont.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(Theme.raisedFill))
                .overlay(Capsule().stroke(Theme.hairlineSoft, lineWidth: 1))
                .padding(.bottom, 10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task {
                    try? await Task.sleep(for: .seconds(3))
                    service.dismissCalendarAdded()
                }
        }
    }
}
