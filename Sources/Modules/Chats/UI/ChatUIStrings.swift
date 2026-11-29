// Translation tables keep one row per string across ten languages.
// swiftlint:disable line_length
import Foundation

/// Strings of the Chats picker and header. The module keeps its own table
/// (see `ChatsL10n`) so parallel work never collides in `L10nKey`. Row order
/// is the app's: en, ru, fr, es, zh, pt, de, it, ja, ko.
@MainActor
enum ChatUIText {
    private static func pick(_ row: [String]) -> String { ChatsL10n.pick(row) }
    private static func format(_ row: [String], _ args: CVarArg...) -> String {
        String(format: ChatsL10n.pick(row), arguments: args)
    }

    static var pickerTitle: String { pick(["Add a messenger", "Добавьте мессенджер", "Ajoutez une messagerie", "Añade una mensajería", "添加聊天应用", "Adicione um mensageiro", "Messenger hinzufügen", "Aggiungi un messenger", "メッセンジャーを追加", "메신저 추가"]) }
    static var pickerSub: String { pick(["Read and answer your chats without leaving the widget.", "Читайте и отвечайте в чатах, не выходя из виджета.", "Lisez vos conversations et répondez sans quitter le widget.", "Lee y responde tus chats sin salir del widget.", "无需离开小组件，即可查看和回复聊天。", "Leia e responda aos seus chats sem sair do widget.", "Chats lesen und beantworten, ohne das Widget zu verlassen.", "Leggi e rispondi alle chat senza uscire dal widget.", "ウィジェットを離れずにチャットを読んで返信できます。", "위젯을 벗어나지 않고 채팅을 읽고 답장하세요."]) }
    static var messengerHelp: String { pick(["Messenger", "Мессенджер", "Messagerie", "Mensajería", "聊天应用", "Mensageiro", "Messenger", "Messenger", "メッセンジャー", "메신저"]) }
    static var accountHelp: String { pick(["Account", "Аккаунт", "Compte", "Cuenta", "账户", "Conta", "Konto", "Account", "アカウント", "계정"]) }
    static var addAccount: String { pick(["Add…", "Добавить…", "Ajouter…", "Añadir…", "添加…", "Adicionar…", "Hinzufügen…", "Aggiungi…", "追加…", "추가…"]) }
    static func removeAccount(_ title: String) -> String { format(["Remove “%@”", "Удалить «%@»", "Supprimer « %@ »", "Eliminar «%@»", "移除“%@”", "Remover “%@”", "„%@“ entfernen", "Rimuovi “%@”", "「%@」を削除", "‘%@’ 삭제"], title) }
    static var addMessenger: String { pick(["Add messenger…", "Добавить мессенджер…", "Ajouter une messagerie…", "Añadir mensajería…", "添加聊天应用…", "Adicionar mensageiro…", "Messenger hinzufügen…", "Aggiungi messenger…", "メッセンジャーを追加…", "메신저 추가…"]) }
}
// swiftlint:enable line_length
