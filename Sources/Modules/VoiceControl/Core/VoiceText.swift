import Foundation

/// The capsule's words: progress ("Opening Telegram"), step summaries
/// ("Opened Telegram"), the confirm prompt and the final line. Pure: the
/// language is passed in; the `@MainActor` helpers read `L10n.shared`.
enum VoiceText {
    static func performing(_ action: VoiceAction, in language: AppLanguage) -> String {
        let words = Words.of(language)
        return phrase(action, words.performing)
    }

    static func performed(_ action: VoiceAction, in language: AppLanguage) -> String {
        let words = Words.of(language)
        return phrase(action, words.performed)
    }

    /// Stuck reason when a step did not take effect.
    static func failed(_ action: VoiceAction, in language: AppLanguage) -> String {
        fill(Words.of(language).didntWork, performing(action, in: language))
    }

    static func confirmPrompt(_ risk: RiskKind, in language: AppLanguage) -> String {
        let words = Words.of(language)
        let question = switch risk {
        case .send: words.confirmSend
        case .delete: words.confirmDelete
        case .discard: words.confirmDiscard
        }
        return question + " ⏎ / Esc"
    }

    static func unsure(in language: AppLanguage) -> String { Words.of(language).unsure }
    static func noCommand(in language: AppLanguage) -> String { Words.of(language).noCommand }

    static func summaryLine(_ outcome: VoiceRunOutcome, in language: AppLanguage) -> String {
        let words = Words.of(language)
        func line(_ steps: [VoiceStepRecord], keep: Int, then tail: String?) -> String {
            var parts = steps.filter(\.succeeded).suffix(keep).map(\.summary)
            if let tail { parts.append(tail) }
            return parts.joined(separator: " · ")
        }
        switch outcome {
        case .done(let steps):
            let text = line(steps, keep: 3, then: nil)
            return text.isEmpty ? words.done : text
        case let .stuck(steps, reason): return line(steps, keep: 2, then: reason)
        case .stepLimit(let steps): return line(steps, keep: 2, then: words.stepLimit)
        case .cancelled(let steps): return line(steps, keep: 2, then: words.cancelled)
        case let .failed(steps, message): return line(steps, keep: 2, then: message)
        }
    }

    // MARK: - Main-actor conveniences

    @MainActor static var language: AppLanguage { L10n.shared.language }
    @MainActor static func performing(_ action: VoiceAction) -> String { performing(action, in: language) }
    @MainActor static func performed(_ action: VoiceAction) -> String { performed(action, in: language) }
    @MainActor static func failed(_ action: VoiceAction) -> String { failed(action, in: language) }
    @MainActor static func confirmPrompt(_ risk: RiskKind) -> String { confirmPrompt(risk, in: language) }

    // MARK: - Building

    private static func phrase(_ action: VoiceAction, _ verbs: Verbs) -> String {
        switch action {
        case .launch(let app): fill(verbs.open, app.name)
        case .activate(let name): fill(verbs.switchTo, name)
        case .quit(let name): fill(verbs.quit, name)
        case .press(let element): fill(verbs.press, quoted(element.label.isEmpty ? element.role : element.label))
        case .fill(_, let text), .type(let text): fill(verbs.type, quoted(text))
        case .key(let key): fill(verbs.press, symbol(key))
        }
    }

    private static func quoted(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        let short = flat.count > 30 ? String(flat.prefix(29)) + "…" : flat
        return "“\(short)”"
    }

    private static func symbol(_ key: VoiceKey) -> String {
        switch key {
        case .returnKey: "⏎"
        case .tab: "⇥"
        case .escape: "Esc"
        case .down: "↓"
        case .up: "↑"
        }
    }

    private static func fill(_ format: String, _ value: String) -> String {
        format.replacingOccurrences(of: "%@", with: value)
    }

    struct Verbs {
        var open, switchTo, quit, press, type: String
    }

    // swiftlint:disable line_length
    private struct Words {
        var performing: Verbs
        var performed: Verbs
        var didntWork, unsure, noCommand, stepLimit, cancelled, done: String
        var confirmSend, confirmDelete, confirmDiscard: String

        static func of(_ language: AppLanguage) -> Words {
            switch language {
            case .en: Words(
                performing: Verbs(open: "Opening %@", switchTo: "Switching to %@", quit: "Quitting %@", press: "Pressing %@", type: "Typing %@"),
                performed: Verbs(open: "Opened %@", switchTo: "Switched to %@", quit: "Quit %@", press: "Pressed %@", type: "Typed %@"),
                didntWork: "%@ — didn't work", unsure: "not sure what to do next", noCommand: "didn't catch the command",
                stepLimit: "step limit reached", cancelled: "stopped", done: "Done",
                confirmSend: "Send?", confirmDelete: "Delete?", confirmDiscard: "Close without saving?")
            case .ru: Words(
                performing: Verbs(open: "Открываю %@", switchTo: "Переключаюсь на %@", quit: "Закрываю %@", press: "Нажимаю %@", type: "Печатаю %@"),
                performed: Verbs(open: "Открыл %@", switchTo: "Переключился на %@", quit: "Закрыл %@", press: "Нажал %@", type: "Напечатал %@"),
                didntWork: "%@ — не получилось", unsure: "не понял, что делать дальше", noCommand: "не расслышал команду",
                stepLimit: "слишком много шагов", cancelled: "остановлено", done: "Готово",
                confirmSend: "Отправить?", confirmDelete: "Удалить?", confirmDiscard: "Закрыть без сохранения?")
            case .fr: Words(
                performing: Verbs(open: "Ouverture de %@", switchTo: "Passage à %@", quit: "Fermeture de %@", press: "Appui sur %@", type: "Saisie de %@"),
                performed: Verbs(open: "%@ ouvert", switchTo: "Passé à %@", quit: "%@ quitté", press: "Appuyé sur %@", type: "%@ saisi"),
                didntWork: "%@ — échec", unsure: "je ne sais pas quoi faire ensuite", noCommand: "commande non comprise",
                stepLimit: "trop d'étapes", cancelled: "arrêté", done: "Terminé",
                confirmSend: "Envoyer ?", confirmDelete: "Supprimer ?", confirmDiscard: "Fermer sans enregistrer ?")
            case .es: Words(
                performing: Verbs(open: "Abriendo %@", switchTo: "Cambiando a %@", quit: "Cerrando %@", press: "Pulsando %@", type: "Escribiendo %@"),
                performed: Verbs(open: "Abierto %@", switchTo: "Cambiado a %@", quit: "Cerrado %@", press: "Pulsado %@", type: "Escrito %@"),
                didntWork: "%@ — no funcionó", unsure: "no sé qué hacer ahora", noCommand: "no entendí la orden",
                stepLimit: "demasiados pasos", cancelled: "detenido", done: "Hecho",
                confirmSend: "¿Enviar?", confirmDelete: "¿Eliminar?", confirmDiscard: "¿Cerrar sin guardar?")
            case .zh: Words(
                performing: Verbs(open: "正在打开 %@", switchTo: "正在切换到 %@", quit: "正在退出 %@", press: "正在点按 %@", type: "正在输入 %@"),
                performed: Verbs(open: "已打开 %@", switchTo: "已切换到 %@", quit: "已退出 %@", press: "已点按 %@", type: "已输入 %@"),
                didntWork: "%@ — 失败", unsure: "不确定下一步", noCommand: "没听清指令",
                stepLimit: "步骤过多", cancelled: "已停止", done: "完成",
                confirmSend: "发送？", confirmDelete: "删除？", confirmDiscard: "不保存就关闭？")
            case .pt: Words(
                performing: Verbs(open: "Abrindo %@", switchTo: "Mudando para %@", quit: "Fechando %@", press: "Pressionando %@", type: "Digitando %@"),
                performed: Verbs(open: "Abri %@", switchTo: "Mudei para %@", quit: "Fechei %@", press: "Pressionei %@", type: "Digitei %@"),
                didntWork: "%@ — não deu certo", unsure: "não sei o que fazer a seguir", noCommand: "não entendi o comando",
                stepLimit: "passos demais", cancelled: "interrompido", done: "Feito",
                confirmSend: "Enviar?", confirmDelete: "Apagar?", confirmDiscard: "Fechar sem salvar?")
            case .de: Words(
                performing: Verbs(open: "Öffne %@", switchTo: "Wechsle zu %@", quit: "Beende %@", press: "Drücke %@", type: "Tippe %@"),
                performed: Verbs(open: "%@ geöffnet", switchTo: "Zu %@ gewechselt", quit: "%@ beendet", press: "%@ gedrückt", type: "%@ getippt"),
                didntWork: "%@ — hat nicht geklappt", unsure: "unklar, was als Nächstes", noCommand: "Befehl nicht verstanden",
                stepLimit: "zu viele Schritte", cancelled: "gestoppt", done: "Fertig",
                confirmSend: "Senden?", confirmDelete: "Löschen?", confirmDiscard: "Ohne Sichern schließen?")
            case .it: Words(
                performing: Verbs(open: "Apro %@", switchTo: "Passo a %@", quit: "Chiudo %@", press: "Premo %@", type: "Scrivo %@"),
                performed: Verbs(open: "Aperto %@", switchTo: "Passato a %@", quit: "Chiuso %@", press: "Premuto %@", type: "Scritto %@"),
                didntWork: "%@ — non riuscito", unsure: "non so cosa fare ora", noCommand: "comando non capito",
                stepLimit: "troppi passaggi", cancelled: "interrotto", done: "Fatto",
                confirmSend: "Inviare?", confirmDelete: "Eliminare?", confirmDiscard: "Chiudere senza salvare?")
            case .ja: Words(
                performing: Verbs(open: "%@を開いています", switchTo: "%@に切り替え中", quit: "%@を終了中", press: "%@を押しています", type: "%@を入力中"),
                performed: Verbs(open: "%@を開きました", switchTo: "%@に切り替えました", quit: "%@を終了しました", press: "%@を押しました", type: "%@を入力しました"),
                didntWork: "%@ — 失敗", unsure: "次の操作が分かりません", noCommand: "コマンドが聞き取れませんでした",
                stepLimit: "ステップが多すぎます", cancelled: "停止しました", done: "完了",
                confirmSend: "送信しますか？", confirmDelete: "削除しますか？", confirmDiscard: "保存せずに閉じますか？")
            case .ko: Words(
                performing: Verbs(open: "%@ 여는 중", switchTo: "%@(으)로 전환 중", quit: "%@ 종료 중", press: "%@ 누르는 중", type: "%@ 입력 중"),
                performed: Verbs(open: "%@ 열었음", switchTo: "%@(으)로 전환함", quit: "%@ 종료함", press: "%@ 누름", type: "%@ 입력함"),
                didntWork: "%@ — 실패", unsure: "다음 단계를 모르겠어요", noCommand: "명령을 못 들었어요",
                stepLimit: "단계가 너무 많아요", cancelled: "중지됨", done: "완료",
                confirmSend: "보낼까요?", confirmDelete: "삭제할까요?", confirmDiscard: "저장하지 않고 닫을까요?")
            }
        }
    }
    // swiftlint:enable line_length
}

extension VoiceRunOutcome {
    func summaryLine(in language: AppLanguage) -> String {
        VoiceText.summaryLine(self, in: language)
    }

    /// The capsule's last line in the interface language.
    @MainActor var summaryLine: String { summaryLine(in: VoiceText.language) }
}
