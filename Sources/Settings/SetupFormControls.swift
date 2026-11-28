import SwiftUI

/// A SettingRow whose control is a fixed-width "input box" of text fields,
/// for the account forms on the Settings → Accounts page.
struct SetupFieldRow<Fields: View>: View {
    let title: String
    var subtitle: String?
    var width: CGFloat = 260
    @ViewBuilder var fields: () -> Fields

    var body: some View {
        SettingRow(title: title, subtitle: subtitle) {
            HStack(spacing: 6) {
                fields()
            }
            .textFieldStyle(.plain)
            .font(Theme.bodyFont)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(width: width)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }
}
