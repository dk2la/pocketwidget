import SwiftUI

/// Compact event presentation for the widget's event pill: instrument
/// caption first, mono readout after it. The readout takes what is left and
/// truncates (long device and playbook names).
struct LiveEventView: View {
    let event: LiveEvent

    /// The dot before the caption.
    private enum Dot { case none, still, blinking }

    var body: some View {
        Group {
            switch event {
            case .charging(let percent, let plugged):
                instrument("pwr", isLit: plugged, dot: plugged ? .blinking : .still) {
                    readout(plugged ? "\(percent)% charging" : "\(percent)%", isLit: plugged)
                }
            case .audioDevice(let name):
                instrument("out", dot: .still) { readout(name) }
            case .volume(let level):
                instrument("vol", isLit: false) {
                    HStack(spacing: 6) {
                        SegmentBar(fraction: level, segments: 8, fillColor: Theme.segmentOn)
                            .frame(width: 48)
                        readout("\(Int(level * 100))")
                            .frame(width: 20, alignment: .trailing)
                    }
                }
            case .timerFinished:
                instrument("timer", dot: .blinking) { readout("done", isLit: true) }
            case .playbookRan(let name):
                instrument("run", dot: .blinking) { readout(name) }
            case .chatMessage(let notification):
                message(notification)
            }
        }
        .padding(.horizontal, 14)
    }

    private func instrument(
        _ caption: String, isLit: Bool = true, dot: Dot = .none, @ViewBuilder readout: () -> some View
    ) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                switch dot {
                case .none: EmptyView()
                case .still: StatusDot(color: isLit ? Theme.accent : Theme.segmentOff, size: 5)
                case .blinking: BlinkingDot(size: 5)
                }
                InstrumentLabel(caption, color: isLit ? Theme.accent : Theme.textQuaternary)
            }
            .fixedSize()
            Spacer(minLength: 0)
            readout()
        }
    }

    private func readout(_ text: String, isLit: Bool = false) -> some View {
        Text(text)
            .font(Theme.readoutSFont)
            .lineLimit(1)
            .truncationMode(.tail)
            .foregroundStyle(isLit ? Theme.accent : Theme.textSecondary)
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
}
