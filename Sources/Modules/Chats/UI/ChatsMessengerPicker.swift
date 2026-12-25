import SwiftUI

/// The empty module, and "Add messenger…": one tile per messenger.
/// Picking one goes to its sign-in (or to its account, when it has one).
struct ChatsMessengerPicker: View {
    var service: ChatsService

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text(ChatUIText.pickerTitle)
                    .font(Theme.headlineFont)
                    .foregroundStyle(Theme.textSecondary)
                Text(ChatUIText.pickerSub)
                    .font(Theme.subFont)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, 16)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(Messenger.allCases) { messenger in
                    PickerTile(icon: messenger.icon, spacing: 10) {
                        service.select(messenger: messenger)
                    } label: {
                        Text(messenger.title)
                            .font(Theme.headlineFont)
                            .lineLimit(1)
                            .foregroundStyle(Theme.textPrimary)
                    }
                }
            }
            .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
