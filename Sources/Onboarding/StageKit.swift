import SwiftUI

// Building blocks of the tour's stages: a widget panel drawn as a picture,
// and the timing helpers its storyboards run on.

/// A widget panel as a picture: the real header grammar (accent mono title,
/// a few inert header glyphs, ✕) over the module's mock content.
struct StagePanel<Accessories: View, Content: View>: View {
    let title: String
    /// Red unread readout after the title, as the mail panel shows it.
    var badge: String?
    /// One level deep — the header starts with a chevron.
    var showsBack = false
    @ViewBuilder var accessories: Accessories
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                if showsBack {
                    StageGlyph(systemName: "chevron.left")
                }
                Text(title.uppercased())
                    .font(Theme.labelFont)
                    .kerning(1.2)
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                if let badge {
                    Text(badge)
                        .font(Theme.readoutSFont)
                        .foregroundStyle(Theme.critical)
                        .padding(.leading, 2)
                }
                Spacer(minLength: 0)
                accessories
                StageGlyph(systemName: "xmark")
            }
            .padding(.horizontal, Theme.panelInset)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .overlay(alignment: .bottom) {
                Hairline(color: Theme.hairline)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.horizontal, Theme.panelInset)
                .padding(.top, Theme.panelInset)
                .padding(.bottom, 12)
        }
    }
}

/// A header icon as HeaderIconButton draws it — inert; `active` is the
/// accent state a storyboard flips to show the button "pressed".
struct StageGlyph: View {
    let systemName: String
    var active = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(active ? Theme.accent : Theme.textTertiary)
            .frame(width: 24, height: 24)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(active ? Theme.raisedFill : .clear)
            )
            .animation(.easeOut(duration: 0.15), value: active)
    }
}

/// The square accent/ghost button of the modules (play, send), inert.
struct StageButton: View {
    let systemName: String
    var size: CGFloat = 28
    var solid = false
    var pressed = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
        Image(systemName: systemName)
            .font(.system(size: size * 0.38, weight: .medium))
            .foregroundStyle(solid ? Theme.inkOnAccent : Theme.textPrimary)
            .frame(width: size, height: size)
            .background(shape.fill(solid ? Theme.accent : Theme.raisedFill))
            .scaleEffect(pressed ? 0.88 : 1)
            .animation(.easeOut(duration: pressed ? 0.06 : 0.18), value: pressed)
            .animation(.easeOut(duration: 0.15), value: solid)
    }
}

/// The two lines of a mock row: what it is, and a detail under it.
struct StageRowText: View {
    let title: String
    var weight = Font.Weight.medium
    var color = Theme.textPrimary
    let detail: String
    var detailColor = Theme.textTertiary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Theme.bodyFont)
                .fontWeight(weight)
                .foregroundStyle(color)
            Text(detail)
                .font(Theme.subFont)
                .foregroundStyle(detailColor)
        }
        .lineLimit(1)
    }
}

/// Sender badge with initials, coloured the way SenderAvatarView colours
/// a real sender.
struct StageAvatar: View {
    let name: String

    var body: some View {
        Text(SenderAvatarView.initials(name: name, address: ""))
            .font(.system(size: 32 * 0.34, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(width: 32, height: 32)
            .background(SenderAvatarView.color(for: name))
            .clipShape(Circle())
    }
}

/// The editor caret: a thin accent bar on the 1 s hardware blink.
struct StageCaret: View {
    var body: some View {
        LoopingLayer(id: 0) { host in
            let bar = CALayer()
            bar.frame = host.bounds
            bar.cornerRadius = 1
            bar.backgroundColor = NSColor(Theme.accent).cgColor
            host.addSublayer(bar)
            let blink = CAKeyframeAnimation(keyPath: "opacity")
            blink.values = [1, 0]
            blink.calculationMode = .discrete
            blink.duration = 1
            bar.loop(blink, frameRate: 8)
        }
        .frame(width: 2, height: 14)
    }
}

// MARK: - Storyboard timing

/// One cue of a stage storyboard: waits, then changes the picture. Throws
/// once the stage has gone away (page turned, panel closed) — the script
/// stops right there.
@MainActor
func beat(_ seconds: Double, _ animation: Animation? = nil, _ change: () -> Void = {}) async throws {
    try await Task.sleep(for: .seconds(seconds))
    withAnimation(animation, change)
}

/// Counts from 1 to `end`, pausing after each step: typing, rows arriving.
@MainActor
func count(
    to end: Int,
    every seconds: Double,
    _ animation: Animation? = nil,
    _ change: (Int) -> Void
) async throws {
    for value in 1...end {
        withAnimation(animation) { change(value) }
        try await beat(seconds)
    }
}

extension View {
    /// Runs a looping storyboard for as long as the stage is on screen. With
    /// Reduce Motion the stage shows its finished frame instead — the story
    /// still reads, nothing moves.
    func storyboard(
        finalFrame: @escaping @MainActor () -> Void,
        loop: @escaping @MainActor () async throws -> Void
    ) -> some View {
        task {
            if Theme.reduceMotion { return finalFrame() }
            while (try? await loop()) != nil {}
        }
    }
}

/// Typing in units a reader perceives: words where the language spaces
/// them, characters where it does not (Chinese, Japanese).
struct TypedText {
    private let full: String
    /// Where each unit ends. Separators stay attached to the word before them.
    private let ends: [String.Index]

    init(_ full: String, byWord: Bool = true) {
        self.full = full
        let byWord = byWord && full.filter { $0 == " " }.count >= 3
        ends = full.indices
            .filter { !byWord || full[$0] == " " || full[$0] == "\n" || full.index(after: $0) == full.endIndex }
            .map(full.index(after:))
    }

    var count: Int { ends.count }

    func prefix(_ n: Int) -> String {
        ends.prefix(max(0, n)).last.map { String(full[..<$0]) } ?? ""
    }
}

/// Sample module colours — the avatar palette, so mock windows and
/// calendars feel like the rest of the app.
enum StagePalette {
    static let blue = Color(red: 0.349, green: 0.451, blue: 0.600)
    static let orange = Color(red: 0.898, green: 0.400, blue: 0.251)
    static let purple = Color(red: 0.502, green: 0.349, blue: 0.600)
    static let teal = Color(red: 0.227, green: 0.525, blue: 0.482)
}
