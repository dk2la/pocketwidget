// Translation tables keep one key per line across ten languages.
// swiftlint:disable line_length
import Foundation

/// Strings of calendar accounts (sign-in, the picker's account groups,
/// Settings, onboarding). Kept in their own table, as Chats does, so
/// `L10nKey` does not grow past its file; read with `L10n.t(.calAcc…)` like
/// any other key. Row order matches `L10nKey`: en, ru, fr, es, zh, pt, de,
/// it, ja, ko.
enum CalAccKey: CaseIterable {
    case calAccSection, calAccSettingsSub, calAccNoAccounts, calAccEmptyHint
    case calAccSignInWith, calAccAddAccount, calAccRemoveAccount, calAccRemoveConfirm, calAccSignInAgain
    case calAccWaiting, calAccCancel, calAccTryAgain
    case calAccNeedsSignInAgain, calAccSignedOutNote, calAccUnreachable, calAccUnreachableNote
    case calAccAllowMacCalendars, calAccOpenIn
    case calAccErrorWrongAccount, calAccErrorCalendarsNotLoaded, calAccErrorNotSaved
    case calAccConnected, calAccMacCalendarsOff

    var row: [String] {
        switch self {
        case .calAccSection: return ["Calendar accounts", "Аккаунты календарей", "Comptes de calendrier", "Cuentas de calendario", "日历账户", "Contas de calendário", "Kalenderkonten", "Account di calendario", "カレンダーアカウント", "캘린더 계정"]
        case .calAccSettingsSub: return ["Google, Microsoft and Yandex calendars next to the Mac's", "Календари Google, Microsoft и Яндекс рядом с календарями Mac", "Calendriers Google, Microsoft et Yandex à côté de ceux du Mac", "Calendarios de Google, Microsoft y Yandex junto a los del Mac", "Google、Microsoft 和 Yandex 日历与 Mac 日历并列显示", "Calendários Google, Microsoft e Yandex ao lado dos do Mac", "Google-, Microsoft- und Yandex-Kalender neben denen des Macs", "Calendari Google, Microsoft e Yandex accanto a quelli del Mac", "Mac のカレンダーと並べて Google、Microsoft、Yandex のカレンダーを表示", "Mac 캘린더 옆에 Google, Microsoft 및 Yandex 캘린더 표시"]
        case .calAccNoAccounts: return ["No calendar accounts yet", "Аккаунтов календарей пока нет", "Aucun compte de calendrier pour l'instant", "Aún no hay cuentas de calendario", "还没有日历账户", "Ainda não há contas de calendário", "Noch keine Kalenderkonten", "Nessun account di calendario per ora", "カレンダーアカウントはまだありません", "아직 캘린더 계정이 없습니다"]
        case .calAccEmptyHint: return ["Show the Mac's calendars, or sign in to an online calendar", "Покажите календари Mac или войдите в онлайн-календарь", "Affichez les calendriers du Mac ou connectez-vous à un calendrier en ligne", "Muestra los calendarios del Mac o inicia sesión en un calendario en línea", "显示 Mac 上的日历，或登录在线日历", "Mostre os calendários do Mac ou inicie sessão num calendário online", "Zeige die Kalender des Macs oder melde dich bei einem Online-Kalender an", "Mostra i calendari del Mac o accedi a un calendario online", "Mac のカレンダーを表示するか、オンラインカレンダーにサインインしてください", "Mac 캘린더를 표시하거나 온라인 캘린더에 로그인하세요"]
        case .calAccSignInWith: return ["Sign in with %@", "Войти через %@", "Se connecter avec %@", "Iniciar sesión con %@", "使用 %@ 登录", "Iniciar sessão com %@", "Mit %@ anmelden", "Accedi con %@", "%@ でサインイン", "%@(으)로 로그인"]
        case .calAccAddAccount: return ["Add account", "Добавить аккаунт", "Ajouter un compte", "Añadir cuenta", "添加账户", "Adicionar conta", "Konto hinzufügen", "Aggiungi account", "アカウントを追加", "계정 추가"]
        case .calAccRemoveAccount: return ["Remove account", "Удалить аккаунт", "Supprimer le compte", "Eliminar cuenta", "移除账户", "Remover conta", "Konto entfernen", "Rimuovi account", "アカウントを削除", "계정 제거"]
        case .calAccRemoveConfirm: return ["Remove %@? Its calendars disappear from Pocket.", "Удалить %@? Его календари исчезнут из Pocket.", "Supprimer %@ ? Ses calendriers disparaissent de Pocket.", "¿Eliminar %@? Sus calendarios desaparecerán de Pocket.", "移除 %@？其日历将从 Pocket 中消失。", "Remover %@? Os calendários desaparecem do Pocket.", "%@ entfernen? Seine Kalender verschwinden aus Pocket.", "Rimuovere %@? I suoi calendari spariranno da Pocket.", "%@ を削除しますか？そのカレンダーは Pocket から消えます。", "%@을(를) 제거할까요? 해당 캘린더가 Pocket에서 사라집니다."]
        case .calAccSignInAgain: return ["Sign in again", "Войти снова", "Se reconnecter", "Volver a iniciar sesión", "重新登录", "Iniciar sessão novamente", "Erneut anmelden", "Accedi di nuovo", "再度サインイン", "다시 로그인"]
        case .calAccWaiting: return ["Waiting for the browser…", "Ждём браузер…", "En attente du navigateur…", "Esperando al navegador…", "正在等待浏览器…", "A aguardar o navegador…", "Warte auf den Browser …", "In attesa del browser…", "ブラウザを待っています…", "브라우저를 기다리는 중…"]
        case .calAccCancel: return ["Cancel", "Отмена", "Annuler", "Cancelar", "取消", "Cancelar", "Abbrechen", "Annulla", "キャンセル", "취소"]
        case .calAccTryAgain: return ["Try again", "Попробовать снова", "Réessayer", "Reintentar", "重试", "Tentar novamente", "Erneut versuchen", "Riprova", "もう一度試す", "다시 시도"]
        case .calAccNeedsSignInAgain: return ["Needs sign-in again", "Нужно войти снова", "Reconnexion nécessaire", "Hay que volver a iniciar sesión", "需要重新登录", "É preciso iniciar sessão novamente", "Erneute Anmeldung nötig", "Serve un nuovo accesso", "再サインインが必要です", "다시 로그인해야 합니다"]
        case .calAccSignedOutNote: return ["Access has ended — sign in again to update these calendars", "Доступ закончился — войдите снова, чтобы обновлять эти календари", "L'accès a pris fin — reconnectez-vous pour mettre à jour ces calendriers", "El acceso ha terminado — vuelve a iniciar sesión para actualizar estos calendarios", "访问已结束 — 请重新登录以更新这些日历", "O acesso terminou — inicie sessão novamente para atualizar estes calendários", "Der Zugriff ist abgelaufen — melde dich erneut an, um diese Kalender zu aktualisieren", "L'accesso è scaduto — accedi di nuovo per aggiornare questi calendari", "アクセスが終了しました — これらのカレンダーを更新するには再度サインインしてください", "액세스가 종료되었습니다 — 이 캘린더를 업데이트하려면 다시 로그인하세요"]
        case .calAccUnreachable: return ["Unreachable", "Нет связи", "Injoignable", "Sin conexión", "无法连接", "Sem ligação", "Nicht erreichbar", "Non raggiungibile", "接続できません", "연결할 수 없음"]
        case .calAccUnreachableNote: return ["Can't reach the account — showing the last loaded events", "Нет связи с аккаунтом — показаны последние загруженные события", "Compte injoignable — affichage des derniers événements chargés", "No se puede conectar con la cuenta — se muestran los últimos eventos cargados", "无法连接账户 — 显示最近加载的日程", "Não é possível contactar a conta — a mostrar os últimos eventos carregados", "Konto nicht erreichbar — die zuletzt geladenen Termine werden angezeigt", "Account non raggiungibile — mostro gli ultimi eventi caricati", "アカウントに接続できません — 最後に読み込んだ予定を表示しています", "계정에 연결할 수 없습니다 — 마지막으로 불러온 일정을 표시합니다"]
        case .calAccAllowMacCalendars: return ["Allow access to Mac calendars", "Разрешить доступ к календарям Mac", "Autoriser l'accès aux calendriers du Mac", "Permitir acceso a los calendarios del Mac", "允许访问 Mac 日历", "Permitir acesso aos calendários do Mac", "Zugriff auf die Kalender des Macs erlauben", "Consenti l'accesso ai calendari del Mac", "Mac のカレンダーへのアクセスを許可", "Mac 캘린더 접근 허용"]
        case .calAccOpenIn: return ["Open in %@", "Открыть в %@", "Ouvrir dans %@", "Abrir en %@", "在 %@ 中打开", "Abrir em %@", "In %@ öffnen", "Apri in %@", "%@ で開く", "%@에서 열기"]
        case .calAccErrorWrongAccount: return ["That is another account — sign in as %@", "Это другой аккаунт — войдите как %@", "C'est un autre compte — connectez-vous en tant que %@", "Es otra cuenta — inicia sesión como %@", "这是另一个账户 — 请以 %@ 登录", "É outra conta — inicie sessão como %@", "Das ist ein anderes Konto — melde dich als %@ an", "È un altro account — accedi come %@", "別のアカウントです — %@ でサインインしてください", "다른 계정입니다 — %@(으)로 로그인하세요"]
        case .calAccErrorCalendarsNotLoaded: return ["Signed in, but the calendars did not load. Try again.", "Вход выполнен, но календари не загрузились. Попробуйте ещё раз.", "Connecté, mais les calendriers ne se sont pas chargés. Réessayez.", "Sesión iniciada, pero los calendarios no se cargaron. Inténtalo de nuevo.", "已登录，但日历未能加载。请重试。", "Sessão iniciada, mas os calendários não carregaram. Tente novamente.", "Angemeldet, aber die Kalender wurden nicht geladen. Versuche es erneut.", "Accesso eseguito, ma i calendari non si sono caricati. Riprova.", "サインインしましたが、カレンダーを読み込めませんでした。もう一度お試しください。", "로그인했지만 캘린더를 불러오지 못했습니다. 다시 시도하세요."]
        case .calAccErrorNotSaved: return ["The account could not be saved to the Keychain.", "Не удалось сохранить аккаунт в Связке ключей.", "Impossible d'enregistrer le compte dans le trousseau.", "No se pudo guardar la cuenta en el llavero.", "无法将账户保存到钥匙串。", "Não foi possível guardar a conta no porta-chaves.", "Das Konto konnte nicht im Schlüsselbund gesichert werden.", "Impossibile salvare l'account nel portachiavi.", "アカウントをキーチェーンに保存できませんでした。", "계정을 키체인에 저장할 수 없습니다."]
        case .calAccConnected: return ["Connected", "Подключён", "Connecté", "Conectada", "已连接", "Ligada", "Verbunden", "Collegato", "接続済み", "연결됨"]
        case .calAccMacCalendarsOff: return ["Access to Mac calendars is off", "Доступ к календарям Mac выключен", "L'accès aux calendriers du Mac est désactivé", "El acceso a los calendarios del Mac está desactivado", "Mac 日历的访问权限已关闭", "O acesso aos calendários do Mac está desligado", "Der Zugriff auf die Kalender des Macs ist aus", "L'accesso ai calendari del Mac è disattivato", "Mac のカレンダーへのアクセスはオフです", "Mac 캘린더 접근이 꺼져 있습니다"]
        }
    }
}

extension L10n {
    static func t(_ key: CalAccKey) -> String {
        let row = key.row
        let index = shared.language.index
        return index < row.count ? row[index] : row[0]
    }

    static func f(_ key: CalAccKey, _ args: CVarArg...) -> String {
        String(format: t(key), arguments: args)
    }
}
// swiftlint:enable line_length
