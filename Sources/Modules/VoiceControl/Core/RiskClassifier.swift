import Foundation

/// Decides which steps need a ⏎ / Esc first: sending, deleting, closing
/// without saving. Everything else runs right away.
enum RiskClassifier {
    static func risk(of action: VoiceAction, history: [VoiceStepRecord]) -> RiskKind? {
        switch action {
        case .press(let element):
            return risk(ofPressing: element)
        case .key(.returnKey):
            guard let last = history.last, last.succeeded else { return nil }
            switch last.action {
            case .type: return last.field.map(isSearch) == true ? nil : .send
            case .fill(let field, _) where field.isTextInput && !isSearch(field): return .send
            default: return nil
            }
        default:
            return nil
        }
    }

    /// Return in a search field runs the search; it sends nothing.
    private static func isSearch(_ field: ScreenElement) -> Bool {
        field.role == "SearchField" || matches(field.label, searchWords)
    }

    /// Roles that navigate rather than act (a "Trash" mailbox row, a link).
    private static let navigationRoles: Set<String> = [
        "Row", "Cell", "Link", "Tab", "RadioButton", "MenuBarItem", "StaticText", "Outline", "TabGroup",
    ]

    private static func risk(ofPressing element: ScreenElement) -> RiskKind? {
        guard !element.isTextInput, !navigationRoles.contains(element.role) else { return nil }
        if matches(element.label, discardWords) { return .discard }
        if matches(element.label, deleteWords) { return .delete }
        if matches(element.label, sendWords) { return .send }
        return nil
    }

    // MARK: - Vocabulary (en ru fr es pt de it zh ja ko)

    static let discardWords = [
        "don't save", "dont save", "do not save", "discard", "discard changes",
        "не сохранять", "не сохранить", "ne pas enregistrer", "no guardar", "não salvar", "não guardar",
        "nicht sichern", "nicht speichern", "verwerfen", "non salvare", "scarta",
        "不保存", "放弃", "保存しない", "破棄", "저장 안 함", "저장하지 않음", "버리기",
    ]

    static let deleteWords = [
        "delete", "remove", "trash", "move to trash", "erase",
        "удалить", "удали", "в корзину", "стереть", "supprimer", "effacer", "corbeille",
        "eliminar", "borrar", "papelera", "excluir", "apagar", "lixo", "löschen", "entfernen", "papierkorb",
        "elimina", "cancella", "rimuovi", "cestino",
        "删除", "移除", "废纸篓", "削除", "ゴミ箱", "삭제", "휴지통",
    ]

    static let sendWords = [
        "send", "send message", "send now", "post",
        "отправить", "отправь", "envoyer", "enviar", "senden", "absenden", "invia", "inviare",
        "发送", "送信", "보내기", "전송",
    ]

    static let searchWords = [
        "search", "find", "filter", "поиск", "найти", "искать", "rechercher", "buscar", "pesquisar",
        "suche", "suchen", "cerca", "搜索", "検索", "검색",
    ]

    /// Whole-word match for spaced scripts (so "Sender" is not "send" and
    /// "Deleted Messages" is not "delete"); substring for CJK.
    static func matches(_ label: String, _ vocabulary: [String]) -> Bool {
        let normalized = label.lowercased().replacingOccurrences(of: "’", with: "'")
        let words = " " + normalized.split { !($0.isLetter || $0.isNumber || $0 == "'") }.joined(separator: " ") + " "
        for term in vocabulary {
            if term.unicodeScalars.contains(where: { $0.value < 0x2E80 }) {
                if words.contains(" " + term + " ") { return true }
            } else if normalized.contains(term) {
                return true
            }
        }
        return false
    }
}
