import XCTest

/// When a live event may slide out of the strip: never over an open module
/// panel or the lock screen; folding the widget away does not hide events.
/// Which modules are enabled is not an input for system events — "timer
/// finished" shows even with the Timer module off. A chat message is the
/// exception: its pill opens the Chats panel, so it needs the module on.
final class LiveEventGateTests: XCTestCase {
    private let chat = LiveEvent.chatMessage(ChatNotification(
        target: ChatTarget(accountID: "account"),
        messenger: .telegram, senderName: "Anna", preview: "Are you around?"
    ))

    private var events: [LiveEvent] {
        [
            .charging(percent: 100, plugged: true),
            .audioDevice(name: "AirPods Pro"),
            .volume(level: 0.4),
            .timerFinished,
            .playbookRan(name: "Morning"),
            chat,
        ]
    }

    func testShowsEveryEventOnAnIdleStrip() {
        for event in events {
            XCTAssertTrue(LiveEventGate.shouldShow(event, panelOpen: false, locked: false, minimized: false), "\(event)")
        }
    }

    func testShowsWhenMinimized() {
        for event in events {
            XCTAssertTrue(LiveEventGate.shouldShow(event, panelOpen: false, locked: false, minimized: true), "\(event)")
        }
    }

    func testSkipsWhileAPanelIsOpen() {
        for event in events {
            XCTAssertFalse(LiveEventGate.shouldShow(event, panelOpen: true, locked: false, minimized: false), "\(event)")
        }
    }

    func testSkipsWhileLocked() {
        for event in events {
            XCTAssertFalse(LiveEventGate.shouldShow(event, panelOpen: false, locked: true, minimized: false), "\(event)")
            XCTAssertFalse(LiveEventGate.shouldShow(event, panelOpen: false, locked: true, minimized: true), "\(event)")
        }
    }

    // MARK: - Chat messages

    func testChatMessagesSkipWhenTheChatsModuleIsOff() {
        XCTAssertFalse(LiveEventGate.shouldShow(
            chat, panelOpen: false, locked: false, minimized: false, chatsEnabled: false
        ))
        XCTAssertFalse(LiveEventGate.shouldShow(
            chat, panelOpen: false, locked: false, minimized: true, chatsEnabled: false
        ))
    }

    func testChatsModuleBeingOffDoesNotHideSystemEvents() {
        for event in events where event != chat {
            XCTAssertTrue(
                LiveEventGate.shouldShow(event, panelOpen: false, locked: false, minimized: false, chatsEnabled: false),
                "\(event)"
            )
        }
    }

    // MARK: - Interaction and timing

    func testOnlyChatPillsTakeClicks() {
        for event in events {
            XCTAssertEqual(event.isInteractive, event == chat, "\(event)")
        }
    }

    func testChatPillsStayLongerThanSystemEvents() {
        for event in events where event != chat {
            XCTAssertLessThan(event.displayDuration, chat.displayDuration, "\(event)")
        }
        XCTAssertEqual(chat.displayDuration, .seconds(4))
    }
}
