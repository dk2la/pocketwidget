import SwiftUI

/// Calendar visibility picker — every account configured in the system
/// (iCloud, Google, Exchange, …) grouped by its title, each group a Pocket
/// card with a coloured switch per calendar.
struct CalendarPickerView: View {
    var service: CalendarService

    private var groups: [CalendarGroup] {
        CalendarGroups.make(service.calendars)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeader(title: group.title, trailing: shownCount(of: group))
                        GroupedCard {
                            ForEach(Array(group.calendars.enumerated()), id: \.element.id) { index, calendar in
                                CalendarPickerRow(
                                    calendar: calendar,
                                    isOn: service.isEnabled(calendar.id),
                                    isLast: index == group.calendars.count - 1
                                ) {
                                    service.toggleCalendar(calendar.id)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.trailing, 4)
        }
    }

    /// "3/5": how many of the account's calendars are shown.
    private func shownCount(of group: CalendarGroup) -> String {
        let shown = group.calendars.filter { service.isEnabled($0.id) }.count
        return "\(shown)/\(group.calendars.count)"
    }
}

/// One calendar in the picker: its colour, its name, and a small switch in
/// that colour. A hidden calendar dims; the whole row toggles it.
private struct CalendarPickerRow: View {
    let calendar: CalendarInfo
    let isOn: Bool
    let isLast: Bool
    let toggle: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(calendar.color.opacity(isOn ? 1 : 0.35))
                    .frame(width: 4, height: 18)
                Text(calendar.title)
                    .font(Theme.bodyFont)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(isOn ? Theme.textPrimary : Theme.textTertiary)
                Spacer(minLength: 8)
                CalendarSwitch(isOn: isOn, color: calendar.color)
            }
            .groupedRow(isLast: isLast)
            .background(Color.white.opacity(hovering ? 0.05 : 0))
        }
        .buttonStyle(PressableStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .animation(Theme.stateSpring, value: isOn)
        .help(calendar.title)
    }
}

/// A compact switch drawn in the calendar's colour, not the system toggle.
private struct CalendarSwitch: View {
    let isOn: Bool
    let color: Color

    var body: some View {
        let track = RoundedRectangle(cornerRadius: 8, style: .continuous)
        ZStack(alignment: isOn ? .trailing : .leading) {
            track
                .fill(isOn ? color : Theme.raisedFill)
                .overlay(track.stroke(Theme.hairlineSoft, lineWidth: 1))
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.white)
                .frame(width: 14, height: 14)
                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                .padding(2)
        }
        .frame(width: 32, height: 18)
    }
}
