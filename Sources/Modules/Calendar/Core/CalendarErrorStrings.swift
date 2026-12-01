// Translation tables keep one key per line across ten languages.
// swiftlint:disable line_length
import Foundation

/// Why a calendar save or delete failed, as the form and the detail card
/// show it. Kept in their own table so `L10nKey` does not grow past its
/// file; read with `L10n.t(.calErr…)` like any other key. Row order matches
/// `L10nKey`: en, ru, fr, es, zh, pt, de, it, ja, ko.
enum CalErrKey: CaseIterable {
    case calErrEventGone, calErrNoWritableCalendar, calErrCalendarUnreachable
    case calErrRefused, calErrChangedElsewhere

    var row: [String] {
        switch self {
        case .calErrEventGone: return ["The event no longer exists.", "Событие больше не существует.", "L'événement n'existe plus.", "El evento ya no existe.", "该日程已不存在。", "O evento já não existe.", "Der Termin existiert nicht mehr.", "L'evento non esiste più.", "この予定はもう存在しません。", "이 일정은 더 이상 존재하지 않습니다."]
        case .calErrNoWritableCalendar: return ["No calendar accepts new events.", "Нет календаря, в который можно добавить событие.", "Aucun calendrier n'accepte de nouveaux événements.", "Ningún calendario acepta eventos nuevos.", "没有可添加日程的日历。", "Nenhum calendário aceita novos eventos.", "Kein Kalender nimmt neue Termine an.", "Nessun calendario accetta nuovi eventi.", "新しい予定を追加できるカレンダーがありません。", "새 일정을 추가할 수 있는 캘린더가 없습니다."]
        case .calErrCalendarUnreachable: return ["Can't reach the calendar. Check the connection and try again.", "Не удаётся связаться с календарём. Проверьте подключение и попробуйте ещё раз.", "Impossible de joindre le calendrier. Vérifiez la connexion et réessayez.", "No se puede conectar con el calendario. Comprueba la conexión e inténtalo de nuevo.", "无法连接日历。请检查网络后重试。", "Não é possível contactar o calendário. Verifique a ligação e tente novamente.", "Der Kalender ist nicht erreichbar. Prüfe die Verbindung und versuche es erneut.", "Impossibile raggiungere il calendario. Controlla la connessione e riprova.", "カレンダーに接続できません。接続を確認して、もう一度お試しください。", "캘린더에 연결할 수 없습니다. 연결을 확인하고 다시 시도하세요."]
        case .calErrRefused: return ["The calendar refused the change.", "Календарь отклонил изменение.", "Le calendrier a refusé la modification.", "El calendario rechazó el cambio.", "日历拒绝了此更改。", "O calendário recusou a alteração.", "Der Kalender hat die Änderung abgelehnt.", "Il calendario ha rifiutato la modifica.", "カレンダーが変更を拒否しました。", "캘린더가 변경을 거부했습니다."]
        case .calErrChangedElsewhere: return ["The event was changed elsewhere. Close it and try again.", "Событие изменили в другом месте. Закройте его и попробуйте ещё раз.", "L'événement a été modifié ailleurs. Fermez-le et réessayez.", "El evento se cambió en otro lugar. Ciérralo e inténtalo de nuevo.", "该日程已在别处被更改。请关闭后重试。", "O evento foi alterado noutro lugar. Feche-o e tente novamente.", "Der Termin wurde woanders geändert. Schließe ihn und versuche es erneut.", "L'evento è stato modificato altrove. Chiudilo e riprova.", "この予定は別の場所で変更されました。閉じてから、もう一度お試しください。", "이 일정이 다른 곳에서 변경되었습니다. 닫은 후 다시 시도하세요."]
        }
    }
}

extension L10n {
    static func t(_ key: CalErrKey) -> String {
        let row = key.row
        let index = shared.language.index
        return index < row.count ? row[index] : row[0]
    }
}
// swiftlint:enable line_length
