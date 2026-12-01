// Translation tables keep one key per line across ten languages.
// swiftlint:disable line_length
import Foundation

/// Strings of Settings → Calendar and the onboarding calendar step, which
/// point to macOS Internet Accounts instead of signing in (#246). Kept in
/// their own table like `CalErrKey`; read with `L10n.t(.calSet…)`. Row
/// order matches `L10nKey`: en, ru, fr, es, zh, pt, de, it, ja, ko.
enum CalSetKey: CaseIterable {
    case calSetAddCalendar, calSetOpenInternetAccounts, calSetAllowAccess, calSetAddedInSystemSettings

    var row: [String] {
        switch self {
        case .calSetAddCalendar: return ["Add calendar", "Добавить календарь", "Ajouter un calendrier", "Añadir calendario", "添加日历", "Adicionar calendário", "Kalender hinzufügen", "Aggiungi calendario", "カレンダーを追加", "캘린더 추가"]
        case .calSetOpenInternetAccounts: return ["Open Internet Accounts", "Открыть «Учётные записи интернета»", "Ouvrir Comptes Internet", "Abrir Cuentas de internet", "打开“互联网账户”", "Abrir Contas da Internet", "Internetaccounts öffnen", "Apri Account internet", "インターネットアカウントを開く", "인터넷 계정 열기"]
        case .calSetAllowAccess: return ["Allow access to calendars", "Разрешить доступ к календарям", "Autoriser l'accès aux calendriers", "Permitir acceso a los calendarios", "允许访问日历", "Permitir acesso aos calendários", "Zugriff auf Kalender erlauben", "Consenti l'accesso ai calendari", "カレンダーへのアクセスを許可", "캘린더 접근 허용"]
        case .calSetAddedInSystemSettings: return ["Google, Yandex and others are added in System Settings; Pocket picks them up by itself", "Google, Яндекс и другие добавляются в Системных настройках — Pocket подхватит их сам", "Google, Yandex et les autres s'ajoutent dans Réglages Système ; Pocket les récupère tout seul", "Google, Yandex y otros se añaden en Ajustes del Sistema; Pocket los detecta por sí solo", "Google、Yandex 等日历在“系统设置”中添加，Pocket 会自动识别", "Google, Yandex e outros são adicionados nas Definições do Sistema; o Pocket deteta-os sozinho", "Google, Yandex und andere fügst du in den Systemeinstellungen hinzu; Pocket übernimmt sie von selbst", "Google, Yandex e altri si aggiungono in Impostazioni di Sistema; Pocket li rileva da solo", "Google、Yandex などはシステム設定で追加します。Pocket が自動で読み込みます", "Google, Yandex 등은 시스템 설정에서 추가하며, Pocket이 알아서 가져옵니다"]
        }
    }
}

extension L10n {
    static func t(_ key: CalSetKey) -> String {
        let row = key.row
        let index = shared.language.index
        return index < row.count ? row[index] : row[0]
    }
}
// swiftlint:enable line_length
