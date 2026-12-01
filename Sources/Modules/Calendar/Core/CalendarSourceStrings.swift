// Translation tables keep one key per line across ten languages.
// swiftlint:disable line_length
import Foundation

/// Strings of the Calendar header's source switcher. Kept in their own
/// table, as `CalErrKey` is; read with `L10n.t(.calSrc…)`. Row order
/// matches `L10nKey`: en, ru, fr, es, zh, pt, de, it, ja, ko.
enum CalSrcKey: CaseIterable {
    case calSrcAll, calSrcAddCalendar, calSrcChooseCalendars, calSrcHelp

    var row: [String] {
        switch self {
        case .calSrcAll: return ["All calendars", "Все календари", "Tous les calendriers", "Todos los calendarios", "所有日历", "Todos os calendários", "Alle Kalender", "Tutti i calendari", "すべてのカレンダー", "모든 캘린더"]
        case .calSrcAddCalendar: return ["Add calendar…", "Добавить календарь…", "Ajouter un calendrier…", "Añadir calendario…", "添加日历…", "Adicionar calendário…", "Kalender hinzufügen…", "Aggiungi calendario…", "カレンダーを追加…", "캘린더 추가…"]
        case .calSrcChooseCalendars: return ["Choose calendars…", "Выбрать календари…", "Choisir les calendriers…", "Elegir calendarios…", "选择日历…", "Escolher calendários…", "Kalender auswählen…", "Scegli calendari…", "カレンダーを選択…", "캘린더 선택…"]
        case .calSrcHelp: return ["Show calendars of one account", "Показывать календари одного аккаунта", "Afficher les calendriers d'un compte", "Mostrar los calendarios de una cuenta", "显示某个账户的日历", "Mostrar os calendários de uma conta", "Kalender eines Accounts anzeigen", "Mostra i calendari di un account", "1つのアカウントのカレンダーを表示", "한 계정의 캘린더 표시"]
        }
    }
}

extension L10n {
    static func t(_ key: CalSrcKey) -> String {
        let row = key.row
        let index = shared.language.index
        return index < row.count ? row[index] : row[0]
    }
}
// swiftlint:enable line_length
