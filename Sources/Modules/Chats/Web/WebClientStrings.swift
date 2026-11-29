import Foundation

/// The web clients' own strings. `%@` is the messenger's name. Row order
/// matches `L10nKey`: en, ru, fr, es, zh, pt, de, it, ja, ko.
@MainActor
enum WebClientStrings {
    static var backgroundTitle: String {
        ChatsL10n.pick([
            "Notifications in background",
            "Уведомления в фоне",
            "Notifications en arrière-plan",
            "Notificaciones en segundo plano",
            "后台通知",
            "Notificações em segundo plano",
            "Benachrichtigungen im Hintergrund",
            "Notifiche in background",
            "バックグラウンド通知",
            "백그라운드 알림"
        ])
    }

    static func backgroundSubtitle(_ messenger: Messenger) -> String {
        ChatsL10n.format([
            "Keeps %@ loaded so messages reach you while the panel is closed. Uses more memory.",
            "Держит %@ загруженным, чтобы сообщения приходили при закрытой панели. Расходует больше памяти.",
            "Garde %@ chargé pour recevoir les messages panneau fermé. Utilise plus de mémoire.",
            "Mantiene %@ cargado para recibir mensajes con el panel cerrado. Usa más memoria.",
            "保持 %@ 加载，面板关闭时也能收到消息。占用更多内存。",
            "Mantém o %@ carregado para receber mensagens com o painel fechado. Usa mais memória.",
            "Hält %@ geladen, damit Nachrichten auch bei geschlossenem Panel ankommen. Braucht mehr Speicher.",
            "Mantiene %@ caricato per ricevere i messaggi a pannello chiuso. Usa più memoria.",
            "パネルを閉じていてもメッセージが届くよう、%@ を読み込んだままにします。メモリを多く使います。",
            "패널이 닫혀 있어도 메시지를 받을 수 있도록 %@을(를) 계속 로드합니다. 메모리를 더 사용합니다."
        ], messenger.title)
    }

    static func loading(_ messenger: Messenger) -> String {
        ChatsL10n.format([
            "Loading %@…",
            "Загружаю %@…",
            "Chargement de %@…",
            "Cargando %@…",
            "正在加载 %@…",
            "Carregando o %@…",
            "%@ wird geladen …",
            "Caricamento di %@…",
            "%@ を読み込み中…",
            "%@ 불러오는 중…"
        ], messenger.title)
    }

    static func loadFailed(_ messenger: Messenger) -> String {
        ChatsL10n.format([
            "Couldn't load %@",
            "Не удалось загрузить %@",
            "Impossible de charger %@",
            "No se pudo cargar %@",
            "无法加载 %@",
            "Não foi possível carregar o %@",
            "%@ konnte nicht geladen werden",
            "Impossibile caricare %@",
            "%@ を読み込めませんでした",
            "%@을(를) 불러오지 못했습니다"
        ], messenger.title)
    }

    static var tryAgain: String {
        ChatsL10n.pick([
            "Try again",
            "Повторить",
            "Réessayer",
            "Reintentar",
            "重试",
            "Tentar novamente",
            "Erneut versuchen",
            "Riprova",
            "再試行",
            "다시 시도"
        ])
    }

    /// Slack only: Google may refuse to sign in inside an embedded page.
    static var slackSignInHint: String {
        ChatsL10n.pick([
            "If Google sign-in is refused here, sign in with your email: Slack sends a code.",
            "Если вход через Google здесь не пускает, войдите по почте: Slack пришлёт код.",
            "Si la connexion Google est refusée ici, connectez-vous par e-mail : Slack envoie un code.",
            "Si aquí se rechaza el acceso con Google, entra con tu correo: Slack te envía un código.",
            "如果此处无法使用 Google 登录，请用邮箱登录：Slack 会发送验证码。",
            "Se o login com Google for recusado aqui, entre com seu e-mail: o Slack envia um código.",
            "Wird die Google-Anmeldung hier abgelehnt, melde dich per E-Mail an: Slack schickt einen Code.",
            "Se l'accesso con Google viene rifiutato qui, accedi con l'email: Slack invia un codice.",
            "ここで Google ログインが拒否された場合は、メールでサインインしてください。Slack がコードを送ります。",
            "여기서 Google 로그인이 거부되면 이메일로 로그인하세요. Slack이 코드를 보냅니다."
        ])
    }

    static var storageTitle: String {
        ChatsL10n.pick([
            "Storage",
            "Хранилище",
            "Stockage",
            "Almacenamiento",
            "存储空间",
            "Armazenamento",
            "Speicher",
            "Spazio",
            "ストレージ",
            "저장 공간"
        ])
    }

    /// `%@` is a size such as "52 MB".
    static func storageSubtitle(_ size: String) -> String {
        ChatsL10n.format([
            "%@ on this Mac. Clearing the cache keeps your sign-in and chats.",
            "%@ на этом Mac. Очистка кэша не трогает вход и чаты.",
            "%@ sur ce Mac. Vider le cache conserve la connexion et les discussions.",
            "%@ en este Mac. Vaciar la caché conserva el inicio de sesión y los chats.",
            "在此 Mac 上占用 %@。清除缓存不会影响登录和聊天。",
            "%@ neste Mac. Limpar o cache mantém o login e as conversas.",
            "%@ auf diesem Mac. Das Leeren des Caches behält Anmeldung und Chats.",
            "%@ su questo Mac. Svuotare la cache mantiene l'accesso e le chat.",
            "この Mac で %@ 使用中。キャッシュを消去してもログインとチャットは残ります。",
            "이 Mac에서 %@ 사용 중. 캐시를 지워도 로그인과 채팅은 유지됩니다."
        ], size)
    }

    static var storageEmpty: String {
        ChatsL10n.pick([
            "Nothing on this Mac yet.",
            "На этом Mac пока ничего нет.",
            "Rien sur ce Mac pour l'instant.",
            "Aún no hay nada en este Mac.",
            "此 Mac 上暂无数据。",
            "Ainda nada neste Mac.",
            "Noch nichts auf diesem Mac.",
            "Ancora niente su questo Mac.",
            "この Mac にはまだ何もありません。",
            "아직 이 Mac에 저장된 것이 없습니다."
        ])
    }

    static var clearCache: String {
        ChatsL10n.pick([
            "Clear cache",
            "Очистить кэш",
            "Vider le cache",
            "Vaciar caché",
            "清除缓存",
            "Limpar cache",
            "Cache leeren",
            "Svuota cache",
            "キャッシュを消去",
            "캐시 지우기"
        ])
    }
}
