import SwiftUI

/// The Chats module in the widget panel: routes `ChatsService.screen` to
/// its view. The header's messenger and account dropdowns live in
/// `PanelHeaderView` like every module's header actions
/// (`ChatsHeaderAccessories`).
struct ChatsModuleView: View {
    var service: ChatsService

    var body: some View {
        switch service.screen {
        case .picker:
            ChatsMessengerPicker(service: service)
        case .signIn:
            // Mattermost is the only messenger with a step before its page.
            MattermostSignInView(service: service)
        case .web:
            if let account = service.selectedAccount {
                WebClientWebContent(account: account, service: service)
                    .id(account.id)
            } else {
                Color.clear
            }
        }
    }
}
