import Foundation

/// Strings of the Chats module. Each backend and view keeps its own table
/// in its own file (so parallel work never collides in `L10nKey`) and picks
/// a row with `ChatsL10n.pick`. Row order matches `L10nKey`: en, ru, fr,
/// es, zh, pt, de, it, ja, ko.
@MainActor
enum ChatsL10n {
    static func pick(_ row: [String]) -> String {
        let index = L10n.shared.language.index
        return index < row.count ? row[index] : row[0]
    }

    static func format(_ row: [String], _ args: CVarArg...) -> String {
        String(format: pick(row), arguments: args)
    }
}
