// Translation tables keep one key per line across ten languages.
// swiftlint:disable line_length
import Foundation

/// Strings of the week-by-hours grid. Kept in their own table, as calendar
/// accounts do, so `L10nKey` does not grow past its file; read with
/// `L10n.t(.weekGrid…)` like any other key. Row order matches `L10nKey`:
/// en, ru, fr, es, zh, pt, de, it, ja, ko.
enum WeekGridKey: CaseIterable {
    case weekGridPreviousWeek, weekGridNextWeek, weekGridPreviousDay, weekGridNextDay, weekGridBackToToday

    var row: [String] {
        switch self {
        case .weekGridPreviousWeek: return ["Previous week", "Предыдущая неделя", "Semaine précédente", "Semana anterior", "上一周", "Semana anterior", "Vorherige Woche", "Settimana precedente", "前の週", "이전 주"]
        case .weekGridNextWeek: return ["Next week", "Следующая неделя", "Semaine suivante", "Semana siguiente", "下一周", "Próxima semana", "Nächste Woche", "Settimana successiva", "次の週", "다음 주"]
        case .weekGridPreviousDay: return ["Previous day", "Предыдущий день", "Jour précédent", "Día anterior", "前一天", "Dia anterior", "Vorheriger Tag", "Giorno precedente", "前の日", "이전 날"]
        case .weekGridNextDay: return ["Next day", "Следующий день", "Jour suivant", "Día siguiente", "后一天", "Próximo dia", "Nächster Tag", "Giorno successivo", "次の日", "다음 날"]
        case .weekGridBackToToday: return ["Back to today", "Вернуться к сегодня", "Revenir à aujourd'hui", "Volver a hoy", "回到今天", "Voltar para hoje", "Zurück zu heute", "Torna a oggi", "今日に戻る", "오늘로 돌아가기"]
        }
    }
}

extension L10n {
    static func t(_ key: WeekGridKey) -> String {
        let row = key.row
        let index = shared.language.index
        return index < row.count ? row[index] : row[0]
    }
}
// swiftlint:enable line_length
