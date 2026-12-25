import AppKit
import SwiftUI

@MainActor
extension EmailMessage {
    /// A missing subject is localised at display time, not baked in on fetch.
    var displaySubject: String { subject.isEmpty ? L10n.t(.mailNoSubject) : subject }
}

@MainActor
extension Mailbox {
    var title: String {
        switch self {
        case .primary: L10n.t(.mailboxPrimary)
        case .starred: L10n.t(.mailboxStarred)
        case .important: L10n.t(.mailboxImportant)
        case .sent: L10n.t(.mailboxSent)
        case .spam: L10n.t(.mailboxSpam)
        }
    }

    var icon: String {
        switch self {
        case .primary: "tray"
        case .starred: "star"
        case .important: "bookmark"
        case .sent: "paperplane"
        case .spam: "xmark.bin"
        }
    }
}

/// "Email" module: inbox list with unread dots; opening a message loads its
/// body and marks it read. Navigation chrome (back, search toggle, refresh,
/// archive, open-in-Mail) lives in the shared panel header.
struct EmailModuleView: View {
    var service: EmailService
    var speech: SpeechCaptureService
    var avatars: SenderAvatarStore

    /// Letters of this day show their time, older ones their date.
    @State private var today = Date.now

    var body: some View {
        if service.needsSetup {
            if service.setup.isActive {
                ScrollView(.vertical, showsIndicators: false) {
                    MailSetupForm(flow: service.setup)
                }
                .animatesMailSetup(service.setup)
            } else {
                // The one thing to do without an account: setup starts
                // right here, not in Settings.
                ModuleEmptyScreen(label: L10n.t(.mailSetupTitle), sublabel: L10n.t(.mailSetupSub)) {
                    ModuleButton(label: L10n.t(.mailAddAction), kind: .light) {
                        service.beginSetup()
                    }
                }
            }
        } else if service.isComposeOpen, service.composeMode == nil {
            EmailComposeForm(service: service, speech: speech)
        } else if let message = service.openMessage {
            messageWithReplySheet(message)
        } else {
            inbox
        }
    }

    /// Below this panel height the reply form takes the whole panel: a
    /// split would leave neither half usable. Widen the widget to get both.
    private static let splitMinHeight: CGFloat = 520

    /// Reply/forward: the panel splits — the message keeps the top part and
    /// stays fully scrollable there, the form owns the bottom part. Nothing
    /// overlaps: the message's bottom edge is the form's top edge.
    private func messageWithReplySheet(_ message: EmailMessage) -> some View {
        GeometryReader { proxy in
            let split = proxy.size.height >= Self.splitMinHeight
            VStack(spacing: 0) {
                if !service.isComposeOpen || split {
                    EmailMessageView(service: service, avatars: avatars, message: message)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                if service.isComposeOpen {
                    EmailReplySheet(service: service, speech: speech, roundedTop: split)
                        .frame(height: split ? max(220, proxy.size.height * 0.55) : nil)
                        .frame(maxHeight: split ? nil : .infinity)
                        .transition(
                            Theme.reduceMotion
                                ? .opacity
                                : .move(edge: .bottom).combined(with: .opacity)
                        )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(Theme.stateSpring, value: service.isComposeOpen)
    }

    private var inbox: some View {
        let state = InboxListState(messages: service.messages, searchResults: service.searchResults)
        return VStack(alignment: .leading, spacing: 14) {
            if service.needsSignInAgain {
                MailSignInAgainCard(service: service)
            }
            mailboxRow
            if service.isSearchOpen {
                searchRow
            }
            // The mailbox tiles, search and status stay in both states — an
            // empty section must still let the user switch to another one.
            list(state).emptyScreen(when: state.isEmpty) {
                ModuleEmptyScreen(
                    label: L10n.t(state == .noSearchResults ? .mailNoResults : .mailInboxEmpty)
                )
            }
            statusFooter
        }
        .onAppear { today = .now }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            today = .now
        }
    }

    /// Gmail-like sections as a row of equal tiles, icon over the name.
    private var mailboxRow: some View {
        HStack(spacing: 6) {
            ForEach(service.availableMailboxes, id: \.self) { mailbox in
                let selected = mailbox == service.selectedMailbox
                Button {
                    service.select(mailbox)
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: selected ? "\(mailbox.icon).fill" : mailbox.icon)
                            .font(.system(size: 13, weight: .medium))
                            .frame(height: 16)
                        Text(mailbox.title)
                            .font(Theme.captionFont)
                            .fontWeight(selected ? .semibold : .medium)
                    }
                    .choiceTile(selected: selected, radius: Theme.cardRadius, height: 52)
                }
                .buttonStyle(PressableStyle())
            }
        }
        .animation(Theme.stateSpring, value: service.availableMailboxes)
    }

    @ViewBuilder
    private func list(_ state: InboxListState) -> some View {
        if case .messages(let shown) = state {
            // Search results stay one list; the mailbox splits into what is
            // new and what has been read.
            let unread = service.searchResults == nil ? shown.filter(\.isUnread) : []
            let read = service.searchResults == nil ? shown.filter { !$0.isUnread } : shown
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    if !unread.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionHeader(title: L10n.t(.mailSectionNew), trailing: "\(unread.count)")
                            group(unread)
                        }
                    }
                    if !read.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            if !unread.isEmpty {
                                SectionHeader(title: L10n.t(.mailSectionEarlier))
                            }
                            group(read)
                        }
                    }
                }
            }
        }
    }

    private func group(_ messages: [EmailMessage]) -> some View {
        GroupedCard {
            ForEach(messages) { message in
                MailRow(
                    message: message,
                    isSent: service.isSentMessage(message),
                    time: MailTime.string(from: message.date, today: today),
                    isLast: message.id == messages.last?.id,
                    service: service,
                    avatars: avatars
                )
            }
        }
    }

    private var searchRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
            SearchQueryField(service: service)
            if service.isSearching {
                BlinkingDot(size: 5)
            } else if service.searchResults != nil {
                Button {
                    service.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textQuaternary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 1)
        )
    }

    /// Connection state, quietly at the bottom — it is status, not chrome.
    private var statusFooter: some View {
        HStack(spacing: 8) {
            StatusDot(color: status.color)
            Text(status.text)
                .font(Theme.subFont)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(Theme.textTertiary)
            Spacer(minLength: 0)
            if service.didSend {
                MailSentLabel()
            }
        }
        .padding(.horizontal, 4)
        .animation(Theme.stateSpring, value: service.didSend)
    }

    private var status: (color: Color, text: String) {
        switch service.connection {
        case .online: (Theme.accent, service.config?.email ?? "")
        case .connecting, .offline: (Theme.textQuaternary, L10n.t(.mailChecking))
        case .failed(let message): (Theme.critical, message)
        }
    }
}

/// One letter of the list. A view of its own with everything that changes
/// passed in, so a refresh that brings in letter bodies one by one redraws
/// the row it touches and not the whole list.
private struct MailRow: View {
    let message: EmailMessage
    /// Sent mail is about who it went to, not who wrote it (that is us).
    let isSent: Bool
    let time: String
    let isLast: Bool
    var service: EmailService
    var avatars: SenderAvatarStore

    var body: some View {
        let name = isSent ? message.recipientDisplay : message.fromName
        let address = isSent ? (message.to.first ?? "") : message.fromAddress
        Button {
            service.open(message)
        } label: {
            HStack(alignment: .center, spacing: 10) {
                SenderAvatarView(name: name, address: address, size: 34, store: avatars)
                    .opacity(message.isUnread ? 1 : 0.8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(Theme.bodyFont)
                        .fontWeight(message.isUnread ? .semibold : .medium)
                        .lineLimit(1)
                        .foregroundStyle(message.isUnread ? Theme.textPrimary : Theme.textSecondary)
                    Text(message.displaySubject)
                        .font(Theme.subFont)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(message.isUnread ? Theme.textSecondary : Theme.textTertiary)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 7) {
                    Text(time)
                        .font(Theme.subFont)
                        .monospacedDigit()
                        .foregroundStyle(message.isUnread ? Theme.textSecondary : Theme.textTertiary)
                    StatusDot(size: 7)
                        .opacity(message.isUnread ? 1 : 0)
                }
            }
            .groupedRow(isLast: isLast)
        }
        .buttonStyle(PressableStyle())
    }
}

/// "14:05" today, "4 Sep" before.
@MainActor
private enum MailTime {
    private static let timeOfDay = formatter("HH:mm")
    private static let day = formatter("d MMM")

    static func string(from date: Date, today: Date = .now) -> String {
        (Calendar.current.isDate(date, inSameDayAs: today) ? timeOfDay : day).string(from: date)
    }

    /// Kept for the app's life, so it follows a change of region or time
    /// zone by itself.
    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter(format: format)
        formatter.locale = .autoupdatingCurrent
        formatter.timeZone = .autoupdatingCurrent
        return formatter
    }
}

/// "Sent", for a moment after a letter went out.
private struct MailSentLabel: View {
    var body: some View {
        Label(L10n.t(.mailSent), systemImage: "checkmark")
            .font(Theme.subFont)
            .foregroundStyle(Theme.accent)
            .transition(.opacity)
    }
}

/// The query field grabs focus the moment the search row appears.
private struct SearchQueryField: View {
    var service: EmailService
    @FocusState private var focused: Bool

    var body: some View {
        TextField(L10n.t(.mailSearchPlaceholder), text: Bindable(service).searchQuery)
            .textFieldStyle(.plain)
            .font(Theme.bodyFont)
            .foregroundStyle(Theme.textPrimary)
            .focused($focused)
            .onSubmit { service.runSearch() }
            .onAppear { focused = true }
    }
}

/// One opened message: sender/subject block, the body, and Reply / Reply
/// all / Forward buttons that open the reply sheet. Back, archive and
/// open-in-Mail live in the panel header.
private struct EmailMessageView: View {
    var service: EmailService
    var avatars: SenderAvatarStore
    let message: EmailMessage

    /// Remote content stays off until the user asks for it, per message —
    /// a tracking pixel must not fire just because the mail was opened.
    @State private var showImages = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    SenderAvatarView(name: message.fromName, address: message.fromAddress, size: 38, store: avatars)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(message.fromName)
                            .font(Theme.headlineFont)
                            .lineLimit(1)
                            .foregroundStyle(Theme.textPrimary)
                        Text(message.fromAddress)
                            .font(Theme.captionFont)
                            .lineLimit(1)
                            .foregroundStyle(Theme.textQuaternary)
                    }
                    Spacer(minLength: 0)
                    Text(MailTime.string(from: message.date))
                        .font(Theme.subFont)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textTertiary)
                }
                Text(message.displaySubject)
                    .font(Theme.heroFont)
                    .lineLimit(2)
                    .foregroundStyle(Theme.textPrimary)
            }
            .padding(.horizontal, 4)
            Group {
                if service.isLoadingBody, message.bodyPlain == nil {
                    Text("…")
                        .font(Theme.bodyFont)
                        .foregroundStyle(Theme.textTertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if let html = message.bodyHTML {
                    // HTML mail goes through a real web engine, like Mail.app.
                    EmailBodyWebView(html: html, loadImages: showImages)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                        .overlay(alignment: .bottomTrailing) {
                            GlassCapsuleButton(
                                label: L10n.t(showImages ? .mailHideImages : .mailShowImages),
                                systemName: showImages ? "photo.slash" : "photo"
                            ) {
                                showImages.toggle()
                            }
                            .padding(6)
                        }
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        Text(displayBody)
                            .font(Theme.bodyFont)
                            .foregroundStyle(Theme.textSecondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(12)
            .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous)
                    .stroke(Theme.hairlineSoft, lineWidth: 1)
            )
            if !service.isComposeOpen {
                HStack(spacing: 6) {
                    ModuleButton(label: L10n.t(.mailReplyAll), systemName: "arrowshape.turn.up.left.2") {
                        service.startReply(.replyAll)
                    }
                    ModuleButton(label: L10n.t(.mailForward), systemName: "arrowshape.turn.up.right") {
                        service.startReply(.forward)
                    }
                    Spacer(minLength: 0)
                    if service.didSend {
                        MailSentLabel()
                    }
                }
                .animation(Theme.stateSpring, value: service.didSend)
                replyBar
            }
        }
        .onChange(of: message.key) { showImages = false }
    }

    /// Reads like an input, opens the reply form: the whole bar is the
    /// Reply button.
    private var replyBar: some View {
        Button {
            service.startReply(.reply)
        } label: {
            ComposerBar {
                Text(L10n.f(.mailReplyTo, firstName))
                    .font(Theme.bodyFont)
                    .lineLimit(1)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.leading, 9)
                Spacer(minLength: 0)
                Text(L10n.t(.mailReply))
                    .font(Theme.subFont)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.inkOnAccent)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(Theme.lightFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }

    private var firstName: String {
        let name = message.fromName.isEmpty ? message.fromAddress : message.fromName
        return name.split(separator: " ").first.map(String.init) ?? name
    }

    private var displayBody: String {
        let text = message.bodyPlain?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? L10n.t(.mailNoBody) : text
    }
}

/// Compact reply/forward form shown as a bottom sheet over the open
/// message: the mode's title with a close button over the compose form.
/// Close keeps the draft, Cancel discards it.
private struct EmailReplySheet: View {
    var service: EmailService
    var speech: SpeechCaptureService
    /// Rounded top when the sheet sits under the message; square when it
    /// fills the panel.
    var roundedTop: Bool

    private var title: String {
        switch service.composeMode {
        case .replyAll: L10n.t(.mailReplyAll)
        case .forward: L10n.t(.mailForward)
        case .reply, nil: L10n.t(.mailReply)
        }
    }

    var body: some View {
        let radius = roundedTop ? Theme.cardRadius : 0
        let shape = UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title)
                    .font(Theme.headlineFont)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                HeaderIconButton("xmark", help: L10n.t(.mailCancel)) {
                    service.closeCompose()
                }
            }
            EmailComposeForm(service: service, speech: speech, isReply: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Opaque on purpose: text being typed must never compete with the
        // message underneath — that one is scrolled in its own half.
        .background(shape.fill(Theme.sheetFill))
        .overlay(alignment: .top) {
            Hairline(color: Theme.hairline)
        }
        .clipShape(shape)
    }
}

/// Gmail-style compose form: To / Subject rows over a body editor, the send
/// error, dictation, Cancel / Send. New mail has it as the whole module,
/// where back in the panel header keeps the draft and Cancel discards it;
/// a reply comes prefilled and threaded, in the sheet's tighter metrics and
/// with a Cc row.
private struct EmailComposeForm: View {
    var service: EmailService
    var speech: SpeechCaptureService
    var isReply = false

    @FocusState private var toFocused: Bool
    @FocusState private var bodyFocused: Bool
    /// Cc stays hidden until asked for or already filled (Reply all).
    @State private var showCc = false

    private var ccVisible: Bool {
        isReply && (showCc || !service.composeCc.isEmpty)
    }

    var body: some View {
        @Bindable var service = service
        VStack(alignment: .leading, spacing: isReply ? 6 : 8) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    fieldRow(.mailToField) {
                        TextField("", text: $service.composeTo).focused($toFocused)
                    }
                    if isReply, !ccVisible {
                        ccButton
                    }
                }
                if ccVisible {
                    Hairline()
                    fieldRow(.mailCc) { TextField("", text: $service.composeCc) }
                }
                Hairline()
                fieldRow(.mailSubjectField) { TextField("", text: $service.composeSubject) }
            }
            .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            MailDraftBody(service: service, speech: speech, isReply: isReply, focus: $bodyFocused)
        }
        .animation(Theme.stateSpring, value: speech.isRecording)
        .animation(Theme.stateSpring, value: ccVisible)
        .onAppear {
            showCc = !service.composeCc.isEmpty
            if service.composeTo.isEmpty {
                toFocused = true
            } else {
                bodyFocused = true
            }
        }
        .onChange(of: service.composeMode) {
            if !service.composeCc.isEmpty { showCc = true }
        }
    }

    private func fieldRow(_ label: L10nKey, @ViewBuilder field: () -> some View) -> some View {
        HStack(spacing: isReply ? 8 : 10) {
            Text(L10n.t(label))
                .font(Theme.captionFont)
                .foregroundStyle(Theme.textQuaternary)
                .frame(width: isReply ? 44 : 52, alignment: .leading)
            field()
                .textFieldStyle(.plain)
                .font(Theme.bodyFont)
                .foregroundStyle(Theme.textPrimary)
        }
        .padding(.horizontal, isReply ? 10 : 12)
        .padding(.vertical, isReply ? 7 : 9)
    }

    private var ccButton: some View {
        Button {
            showCc = true
        } label: {
            Text(L10n.t(.mailCc))
                .font(Theme.captionFont)
                .foregroundStyle(Theme.textTertiary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Theme.raisedFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .padding(.trailing, 10)
    }
}

/// The lower half of the compose form. A view of its own, so typing redraws
/// this much and not the address rows; multi-child, so the form's spacing
/// still applies between the pieces.
private struct MailDraftBody: View {
    var service: EmailService
    var speech: SpeechCaptureService
    let isReply: Bool
    let focus: FocusState<Bool>.Binding

    var body: some View {
        let inset: CGFloat = isReply ? 6 : 8
        TextEditor(text: Bindable(service).draft)
            .scrollContentBackground(.hidden)
            .font(Theme.bodyFont)
            .foregroundStyle(Theme.textPrimary)
            .focused(focus)
            .padding(inset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.cardFill, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(alignment: .topLeading) {
                if service.draft.isEmpty {
                    Text(L10n.t(isReply ? .mailReplyPlaceholder : .mailBodyPlaceholder))
                        .font(Theme.bodyFont)
                        .foregroundStyle(Theme.textQuaternary)
                        .padding(.horizontal, inset + 5)
                        .padding(.vertical, inset + 8)
                        .allowsHitTesting(false)
                }
            }
        if let error = service.sendError {
            Text(error)
                .font(Theme.subFont)
                .lineLimit(2)
                .foregroundStyle(Theme.critical)
        }
        SpeechStatusRow(speech: speech)
        HStack(spacing: 8) {
            SpeechMicControl(speech: speech) { text in
                service.draft = service.draft.isEmpty ? text : service.draft + " " + text
            }
            Spacer(minLength: 0)
            ModuleButton(label: L10n.t(.mailCancel)) {
                service.discardCompose()
            }
            ModuleButton(
                label: L10n.t(service.isSending ? .mailSending : .mailSend),
                kind: .light,
                enabled: service.canSendCompose
            ) {
                service.sendCompose()
            }
        }
    }
}

/// A signed-in mailbox whose access is gone: one button to sign in again,
/// above the letters already loaded. The wait for the browser and the
/// reasons are the setup flow's, as in setup.
private struct MailSignInAgainCard: View {
    var service: EmailService

    var body: some View {
        let flow = service.setup
        VStack(alignment: .leading, spacing: 8) {
            if flow.phase == .waitingForBrowser {
                MailSignInWaitingCard(flow: flow)
            } else {
                Text(L10n.t(.mailSignedOut))
                    .font(Theme.subFont)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                MailSetupFailureNote(flow: flow, passwordOffered: false)
                if service.canSignInAgain {
                    MailSignInButton(
                        label: L10n.t(.mailSignInAgain),
                        busy: flow.phase == .connecting,
                        enabled: flow.phase != .connecting
                    ) {
                        service.signInAgain()
                    }
                } else {
                    // A build without the provider's identifier: a plain
                    // line, not a button that cannot work.
                    MailSetupNote(text: L10n.t(.mailSignInNotAvailable))
                }
            }
        }
        .animation(Theme.stateSpring, value: flow.phase)
    }
}
