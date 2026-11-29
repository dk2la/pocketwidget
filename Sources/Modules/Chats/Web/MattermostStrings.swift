import Foundation

/// Strings of Mattermost's one native screen, the server address. Rows are
/// en, ru, fr, es, zh, pt, de, it, ja, ko.
@MainActor
enum MattermostStrings {
    static var serverPlaceholder: String {
        ChatsL10n.pick([
            "Server address, e.g. chat.example.com",
            "Адрес сервера, например chat.example.com",
            "Adresse du serveur, p. ex. chat.example.com",
            "Dirección del servidor, p. ej. chat.example.com",
            "服务器地址，例如 chat.example.com",
            "Endereço do servidor, p. ex. chat.example.com",
            "Serveradresse, z. B. chat.example.com",
            "Indirizzo del server, ad es. chat.example.com",
            "サーバーのアドレス（例: chat.example.com）",
            "서버 주소 (예: chat.example.com)"
        ])
    }

    static var cancel: String {
        ChatsL10n.pick([
            "Cancel", "Отмена", "Annuler", "Cancelar", "取消",
            "Cancelar", "Abbrechen", "Annulla", "キャンセル", "취소"
        ])
    }

    static var invalidAddress: String {
        ChatsL10n.pick([
            "Enter the server address, like chat.example.com.",
            "Введите адрес сервера, например chat.example.com.",
            "Saisissez l’adresse du serveur, par exemple chat.example.com.",
            "Introduce la dirección del servidor, por ejemplo chat.example.com.",
            "请输入服务器地址，例如 chat.example.com。",
            "Digite o endereço do servidor, por exemplo chat.example.com.",
            "Gib die Serveradresse ein, z. B. chat.example.com.",
            "Inserisci l’indirizzo del server, ad esempio chat.example.com.",
            "サーバーのアドレスを入力してください（例: chat.example.com）。",
            "서버 주소를 입력하세요. 예: chat.example.com."
        ])
    }

    static var open: String {
        ChatsL10n.pick([
            "Open", "Открыть", "Ouvrir", "Abrir", "打开",
            "Abrir", "Öffnen", "Apri", "開く", "열기"
        ])
    }

    static var serverHint: String {
        ChatsL10n.pick([
            "Your team's Mattermost opens here; sign in on its page.",
            "Здесь откроется Mattermost вашей команды; войдите на его странице.",
            "Le Mattermost de votre équipe s’ouvre ici ; connectez-vous sur sa page.",
            "Aquí se abre el Mattermost de tu equipo; inicia sesión en su página.",
            "你团队的 Mattermost 会在这里打开，请在其页面上登录。",
            "O Mattermost da sua equipe abre aqui; entre na página dele.",
            "Hier öffnet sich das Mattermost deines Teams; melde dich auf seiner Seite an.",
            "Qui si apre il Mattermost del tuo team; accedi dalla sua pagina.",
            "チームの Mattermost がここで開きます。そのページでサインインしてください。",
            "팀의 Mattermost가 여기에서 열립니다. 해당 페이지에서 로그인하세요."
        ])
    }
}
