import SwiftUI

/// Compact event presentation for the widget's event pill: instrument
/// caption first, mono readout after it. The readout takes what is left and
/// truncates (long device and playbook names).
struct LiveEventView: View {
    let event: LiveEvent

    var body: some View {
        Group {
            if case .chatMessage(let notification) = event {
                message(notification)
            } else {
                HStack(spacing: 10) {
                    leading
                        .fixedSize()
                    Spacer(minLength: 0)
                    trailing
                }
            }
        }
        .padding(.horizontal, 14)
    }

    /// A chat message: the messenger's glyph, then "Sender  start of the
    /// text" on one line that truncates — the pill is a glance, the chat
    /// itself is one click away.
    private func message(_ notification: ChatNotification) -> some View {
        HStack(spacing: 8) {
            Image(systemName: notification.messenger.icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 14)
            (Text(notification.senderName).fontWeight(.semibold).foregroundStyle(Theme.textPrimary)
                + Text("  " + notification.preview).foregroundStyle(Theme.textSecondary))
                .font(Theme.subFont)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var leading: some View {
        switch event {
        case .charging(_, let plugged):
            HStack(spacing: 6) {
                if plugged {
                    BlinkingDot(size: 5)
                } else {
                    Circle().fill(Theme.segmentOff).frame(width: 5, height: 5)
                }
                InstrumentLabel("pwr", color: plugged ? Theme.accent : Theme.textQuaternary)
            }
        case .audioDevice:
            HStack(spacing: 6) {
                Circle().fill(Theme.accent).frame(width: 5, height: 5)
                InstrumentLabel("out", color: Theme.accent)
            }
        case .volume:
            InstrumentLabel("vol", color: Theme.textQuaternary)
        case .timerFinished:
            HStack(spacing: 6) {
                BlinkingDot(size: 5)
                InstrumentLabel("timer", color: Theme.accent)
            }
        case .playbookRan:
            HStack(spacing: 6) {
                BlinkingDot(size: 5)
                InstrumentLabel("run", color: Theme.accent)
            }
        case .chatMessage:
            EmptyView() // drawn by `message(_:)`
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch event {
        case .charging(let percent, let plugged):
            Text(plugged ? "\(percent)% charging" : "\(percent)%")
                .font(Theme.readoutSFont)
                .foregroundStyle(plugged ? Theme.accent : Theme.textSecondary)
                .lineLimit(1)
        case .audioDevice(let name):
            Text(name)
                .font(Theme.readoutSFont)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(Theme.textSecondary)
        case .volume(let level):
            HStack(spacing: 6) {
                SegmentBar(fraction: level, segments: 8, fillColor: Theme.segmentOn)
                    .frame(width: 48)
                Text("\(Int(level * 100))")
                    .font(Theme.readoutSFont)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 20, alignment: .trailing)
            }
        case .timerFinished:
            Text("done")
                .font(Theme.readoutSFont)
                .foregroundStyle(Theme.accent)
        case .playbookRan(let name):
            Text(name)
                .font(Theme.readoutSFont)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(Theme.textSecondary)
        case .chatMessage:
            EmptyView() // drawn by `message(_:)`
        }
    }
}
