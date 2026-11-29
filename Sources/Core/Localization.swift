// Translation tables keep one key per line across ten languages.
// swiftlint:disable line_length
import Foundation
import Observation

/// Interface languages. The chosen language translates the whole widget
/// and settings UI at once.
enum AppLanguage: String, CaseIterable, Identifiable {
    case en, ru, fr, es, zh, pt, de, it, ja, ko

    var id: String { rawValue }

    /// Native display name for the language picker.
    var title: String {
        switch self {
        case .en: "English"
        case .ru: "Русский"
        case .fr: "Français"
        case .es: "Español"
        case .zh: "中文"
        case .pt: "Português"
        case .de: "Deutsch"
        case .it: "Italiano"
        case .ja: "日本語"
        case .ko: "한국어"
        }
    }

    var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    /// Locale used for on-device dictation in this interface language.
    var speechLocale: Locale {
        switch self {
        case .en: Locale(identifier: "en_US")
        case .ru: Locale(identifier: "ru_RU")
        case .fr: Locale(identifier: "fr_FR")
        case .es: Locale(identifier: "es_ES")
        case .zh: Locale(identifier: "zh_CN")
        case .pt: Locale(identifier: "pt_BR")
        case .de: Locale(identifier: "de_DE")
        case .it: Locale(identifier: "it_IT")
        case .ja: Locale(identifier: "ja_JP")
        case .ko: Locale(identifier: "ko_KR")
        }
    }

    /// Best match for the user's system languages; falls back to English.
    static var system: AppLanguage {
        for pref in Locale.preferredLanguages {
            let code = String(pref.prefix(2)).lowercased()
            if let match = AppLanguage(rawValue: code) { return match }
        }
        return .en
    }
}

/// Observable language holder — any view that reads `L10n.t(...)` during
/// body evaluation re-renders when the language changes.
@Observable
@MainActor
final class L10n {
    static let shared = L10n()
    var language: AppLanguage = .en

    static func t(_ key: L10nKey) -> String {
        key.text(in: shared.language)
    }

    static func f(_ key: L10nKey, _ args: CVarArg...) -> String {
        String(format: t(key), arguments: args)
    }

    /// "now" / "5 min" / "3 h"; past a day the formatter takes over, when given.
    static func age(since date: Date, olderThanADay formatter: DateFormatter? = nil) -> String {
        let minutes = Int(Date().timeIntervalSince(date) / 60)
        if minutes < 1 { return t(.ageNow) }
        if minutes < 60 { return f(.ageMin, minutes) }
        if let formatter, minutes >= 60 * 24 { return formatter.string(from: date) }
        return f(.ageHour, minutes / 60)
    }
}

/// String table. Order per row: en, ru, fr, es, zh, pt, de, it, ja, ko.
enum L10nKey {
    // Module titles
    case modPlaybooks, modCalendar, modEmail, modClipboard, modNotes, modChats
    case modMusic, modTimer, modShelf, modSystem, modAssistant, modKeys

    // Widget chrome
    case menuSettings, menuQuit

    // Timer
    case focusReady, focusRunning, timerStart, timerPause, timerReset, timerDoneNote
    case timerLeftOf, timerAlarm, timerSet, timerEndsAt

    // Media
    case mediaIdle, mediaSilent, mediaNoSignal
    case mediaPlay, mediaPlaying, mediaPaused, mediaPlayers, mediaControlNote
    case mediaRecent, mediaOnRepeat, mediaPlays
    case mediaProviders, mediaProvidersHint, mediaProviderOpen, mediaProviderConnect
    case mediaProviderPermission, mediaProviderGet, mediaProviderMissing

    // Clipboard
    case clipCopied, clipClear, clipEmptyTitle, clipEmptySub, clipMemoryNote, clipLatest, clipCopy
    case ageNow, ageMin, ageHour, kindLink, kindText

    // Shelf
    case shelfEmpty, shelfLinksNote, shelfEmptySub, shelfSection, shelfReveal, shelfAdd

    // Calendar
    case calAllDay, calJoin, calNow, calNoEvents, calToday, calTomorrow
    case calStartsInMinutes, calStartsInHours, calUpNext, calNewEventAt
    case calNewEvent, calEditEvent, calTitleField, calStarts, calEnds
    case calLocationField, calURLField, calNotesField, calAttendees, calOrganizer
    case calOpenInCalendar, calInviteesHint, calDelete, calConfirmDelete, calSave, calEdit

    // Notes
    case notesEmptyTitle, notesEmptySub, notesQuickPlaceholder, notesNew
    case notesFolder, notesChange, notesContinue
    case notesDeleteFailed, notesUndoFailed, notesRestoreFailed, notesSystemTrashFailed, notesShowInFinder
    case notesMovedToTrash, notesMovedCountToTrash, notesMovedCountToGroup, notesUndo
    case notesNewGroup, notesGroupFailed, notesSelect, notesSelectedCount, notesGroup, notesDone, notesGroupName
    case notesTrash, notesRestore, notesDeleteForever, notesEmptyTrash, notesTrashEmpty, notesDeletedAgo

    // Speech
    case speechListening, speechDenied, speechOpenSettings

    // Email
    case setAccounts
    case mailSetupTitle, mailSetupSub
    case mailInboxEmpty, mailOpenInApp, mailNoBody, mailNoSubject
    case mailProvider, mailAddress, mailPassword, mailPasswordHint
    case mailImapHost, mailSmtpHost
    case mailChecking, mailCheckOk, mailRemove
    case mailSignedInWith, mailPasswordAccount, mailChangeAccount
    case mailReply, mailReplyPlaceholder, mailSend, mailSending, mailSent, mailCancel, mailShowImages, mailHideImages
    case mailReplyAll, mailForward, mailCc, mailForwardedHeader
    case mailSearchPlaceholder, mailNoResults, mailArchive, mailRefresh, mailSearch
    case mailToField, mailSubjectField, mailNewMessage, mailBodyPlaceholder
    case mailboxPrimary, mailboxStarred, mailboxImportant, mailboxSent, mailboxSpam
    case mailSectionNew, mailSectionEarlier, mailReplyTo
    case mailAddAction, mailGetAppPassword, mailAppPasswordStep, mailPasswordPickedUp, mailConnect
    case mailErrorRejected, mailErrorUnreachable, mailErrorNotSaved
    case mailSignInWith, mailConnectWithPassword, mailGoogleUnverifiedNote, mailSignInWaiting, mailErrorSignInDenied, mailErrorSignInTimedOut, mailErrorSignInUnreachable, mailErrorSignInRefused, mailErrorSignInOrPassword, mailSignedOut, mailSignInAgain, mailErrorSignInWrongAccount, mailSignInNotAvailable
    case mailErrorYandexMailClientsOff, mailOpenYandexMailSettings
    case mailErrorSignInPortInUse, mailErrorSignInBrowserUnavailable, mailSignInReturnPage

    // Assistant
    case asstHint, asstPlaceholder, asstThinking
    case asstBaseURL, asstModel, asstKey, asstKeyHint
    case asstProviderClaude, asstProviderCodex, asstProviderAPI
    case asstVoiceHint, asstEmptyTitle
    case asstPlaybookConfirm, asstPlaybookRun
    case asstChoose, asstFound, asstSignedOut, asstSignIn, asstInstallSignIn
    case asstAppFound, asstMissing, asstWaiting, asstWaitingSub
    case asstFailed, asstTimedOut, asstTerminalFailed
    case asstManualIntro, asstManualNode, asstManualRun, asstManualDone
    case asstOwnKey, asstSetUp, asstDisconnect, asstChangeProvider
    case asstChatSignedOut, asstChatMissing, asstChatFailed
    case asstSuggestCalendar, asstSuggestMail, asstSuggestTimer, asstSuggestPlaying

    // Playbooks
    case playNew, playEmpty, playDone, playClosed, playOpened, playErrors, playAdd
    case playNoneTitle, playNoneSub, playBack
    case playApps, playCloseRest, playFocus
    case playStepOpenApps, playStepCloseOthers, playStepShortcut, playStepFocus, playStepTimer, playStepURLs
    case playAddStep, playLayout, playGrantAccess, playLayoutHint
    case playLayoutNone, playLayoutLeftRight, playLayoutTopBottom, playLayoutLeftQuarters, playLayoutGrid2x2, playLayoutFullscreen
    case playName, playIcon, playSteps, playNoSteps, playSearchApps, playAddBundleID, playSelectedCount
    case playChooseShortcut, playShortcutName, playMinutes, playURLsHint, playLinks, playLastRun

    // Metrics
    case sysMemory, sysNetwork, sysBattery, sysCharging, sysVolume, sysNow, sysLiveNote
    case sysAverage, sysPeak, sysLowest, sysLastMinutes, sysDownload, sysUpload, sysMetricsSection
    case sysProcessesSection, sysProcessesLoading

    // Settings
    case setTitle, setGeneral, setAppearance, setModules, setHotkeys
    case setCheckUpdates
    case setBehavior, setLaunch, setLaunchSub
    case setLanguage, setLanguageSub
    case setWidgetMaterial, setWidgetMaterialSub
    case setLight, setDark, setAuto
    case setModulesHint, setDefaultTag
    case setOpenSettings
    case setOutsideClick, setOutsideClickSub
    case setHideWidget, setHideWidgetSub, setPinPanel, setPinPanelSub
    case setModeToggle, setModeToggleSub
    case setDemoSection, setDemo, setDemoSub, setDemoEvents, setDemoEventsSub
    case setGeneralSub, setAppearanceSub, setModulesSub, setAccountsSub, setPlaybooksSub, setHotkeysSub
    case hkBuiltIn, hkGlobal, hkRecord, hkReset, hkNeedsModifier, hkTaken, hkRefused, hkHint

    // App hotkeys module
    case keysSearch, keysPinned, keysMine, keysCount, keysReading, keysAccessSub
    case keysNoApp, keysNoAppSub, keysNone, keysNoneSub, keysNotRunning, keysAddOwn
    case keysNew, keysKeys, keysName, keysTags, keysTagsHint, keysEditTags
    case keysPin, keysUnpin, keysHoldApp, keysFollowApp, keysRefresh
    case keysImport, keysUseBuiltIn, keysImportFailed, keysFromFile, keysBuiltInSet

    // Welcome tour
    case setSenderPictures, setSenderPicturesSub
    case obTour, obTourSub, obShow, obShowAtLaunch, obShowAtLaunchSub
    case obNext, obBack, obStart, obConnect
    case obAllowAccess, obAccessGranted, obOpenPrivacy, obSaved
    case obWelcomeKicker, obReadyKicker
    case obCalendarTitle, obMailTitle, obPlaybooksTitle, obNotesTitle, obAssistantTitle, obFinishTitle
    case obWelcomeBody, obCalendarBody, obMailBody, obPlaybooksBody, obNotesBody, obAssistantBody, obFinishBody
    case obMockEvent1, obMockEvent2, obMockEvent3, obMockEvent4
    case obMockMail1, obMockMail2, obMockMail3, obMockReply
    case obMockPlaybook1, obMockPlaybook2
    case obMockNoteTitle, obMockNoteBody, obMockNoteDictation
    case obMockAsk, obMockAnswer
    case permDragHint, permToggleHint, permAccessibility, permCalendars
    case playAccessNeeded

    // Licensing
    case licSection, licStatus, licTrial, licTrialDaysLeft, licLicensed
    case licKeyLabel, licBuy, licEnterKey, licKeyPlaceholder
    case licActivate, licActivating, licChecking, licTryAgain, licLockedTooltip
    case licTrialEndedTitle, licTrialEndedSub
    case licNeedsConnectionTitle, licNeedsConnectionSub
    case licOfflineTitle, licOfflineSub, licInvalidTitle, licInvalidSub
    case licErrInvalidKey, licErrLimit, licErrWrongProduct, licErrNoConnection
    case licDeactivate, licDeactivateSub, licDeactivateConfirm, licDeactivateFailed
    case licManage, licManageSub, licManageOpen
    case setLicense, setLicenseSub

    // Voice control
    case voiceKeyNotSaved
    case setVoice, setVoiceSub, voiceEnableSub, voiceHotkey, voiceHotkeySub, voiceLanguage
    case voiceLanguageSub, voiceLanguageSame, voiceKey, voiceKeySub, voiceKeyPlaceholder, voiceKeySaved
    case voiceKeyRemove, voiceKeyGet, voiceAccess, voiceMic, voiceMicSub, voiceSpeech
    case voiceSpeechSub, voiceAXSub, voiceAllowed, voiceAllow, voiceThinking, voiceNotHeard
    case voiceStopped, voiceBusy, voiceNeedsKey, voiceNeedsSpeech, voiceNeedsAX, voiceMicFailed
    // Voice control: step progress and summaries (%@ = app, label or text), the command's last line
    case voiceOpening, voiceSwitching, voiceQuitting, voicePressing, voiceTyping
    case voiceOpened, voiceSwitched, voiceQuitted, voicePressed, voiceTyped
    case voiceDidntWork, voiceUnsure, voiceStepLimit, voiceDone, voiceStuckAt
    case voiceConfirmSend, voiceConfirmDelete, voiceConfirmDiscard
    // Voice control: decision request errors (%@ = "status: details")
    case voiceErrBadKey, voiceErrNoCredits, voiceErrRateLimited, voiceErrServer, voiceErrBadResponse

    // Chats accounts (Settings → Accounts)
    case chatsAccountsEmpty, chatsAddAccount, chatsSignOut
    case chatsStateOnline, chatsStateConnecting, chatsStateIdle
    case chatsStateRetrying

    /// The string in `language`; English when the row lacks it. Pure, for
    /// code that is handed the language instead of reading `L10n.shared`.
    func text(in language: AppLanguage) -> String {
        let row = row
        let index = language.index
        return index < row.count ? row[index] : row[0]
    }

    var row: [String] {
        switch self {
        case .modPlaybooks: return ["Playbooks", "Плейбуки", "Playbooks", "Playbooks", "行动手册", "Playbooks", "Playbooks", "Playbook", "プレイブック", "플레이북"]
        case .modCalendar: return ["Calendar", "Календарь", "Calendrier", "Calendario", "日历", "Calendário", "Kalender", "Calendario", "カレンダー", "캘린더"]
        case .modEmail: return ["Email", "Почта", "E-mail", "Correo", "邮件", "E-mail", "E-Mail", "E-mail", "メール", "메일"]
        case .modClipboard: return ["Clipboard", "Буфер", "Presse-papiers", "Portapapeles", "剪贴板", "Área de transferência", "Zwischenablage", "Appunti", "クリップボード", "클립보드"]
        case .modNotes: return ["Notes", "Заметки", "Notes", "Notas", "备忘录", "Notas", "Notizen", "Note", "メモ", "메모"]
        case .modChats: return ["Chats", "Чаты", "Discussions", "Chats", "聊天", "Conversas", "Chats", "Chat", "チャット", "채팅"]
        case .modMusic: return ["Music", "Музыка", "Musique", "Música", "音乐", "Música", "Musik", "Musica", "ミュージック", "음악"]
        case .modTimer: return ["Timer", "Таймер", "Minuteur", "Temporizador", "计时器", "Temporizador", "Timer", "Timer", "タイマー", "타이머"]
        case .modShelf: return ["Shelf", "Полка", "Étagère", "Estante", "暂存架", "Prateleira", "Ablage", "Mensola", "シェルフ", "선반"]
        case .modKeys: return ["Hotkeys", "Шорткаты", "Raccourcis", "Atajos", "快捷键", "Atalhos", "Tastenkürzel", "Scorciatoie", "ショートカット", "단축키"]
        case .modSystem: return ["System", "Система", "Système", "Sistema", "系统", "Sistema", "System", "Sistema", "システム", "시스템"]
        case .modAssistant: return ["Assistant", "Ассистент", "Assistant", "Asistente", "助手", "Assistente", "Assistent", "Assistente", "アシスタント", "어시스턴트"]

        case .menuSettings: return ["Settings…", "Настройки…", "Réglages…", "Ajustes…", "设置…", "Ajustes…", "Einstellungen…", "Impostazioni…", "設定…", "설정…"]
        case .menuQuit: return ["Quit Pocket", "Завершить Pocket", "Quitter Pocket", "Salir de Pocket", "退出 Pocket", "Sair do Pocket", "Pocket beenden", "Esci da Pocket", "Pocketを終了", "Pocket 종료"]

        case .focusReady: return ["focus · ready", "фокус · готов", "focus · prêt", "foco · listo", "专注 · 就绪", "foco · pronto", "Fokus · bereit", "focus · pronto", "フォーカス · 準備完了", "집중 · 준비"]
        case .focusRunning: return ["focus · running", "фокус · идёт", "focus · en cours", "foco · en curso", "专注 · 进行中", "foco · em curso", "Fokus · läuft", "focus · in corso", "フォーカス · 実行中", "집중 · 진행 중"]
        case .timerStart: return ["Start", "Старт", "Démarrer", "Iniciar", "开始", "Iniciar", "Start", "Avvia", "開始", "시작"]
        case .timerPause: return ["Pause", "Пауза", "Pause", "Pausa", "暂停", "Pausa", "Pause", "Pausa", "一時停止", "일시정지"]
        case .timerReset: return ["Reset", "Сброс", "Réinitialiser", "Reiniciar", "重置", "Repor", "Zurücksetzen", "Azzera", "リセット", "재설정"]
        case .timerDoneNote: return ["Sound and a notice when it ends", "Звук и уведомление по окончании", "Son et notification à la fin", "Sonido y aviso al terminar", "结束时播放声音并提示", "Som e aviso no fim", "Ton und Hinweis am Ende", "Suono e avviso alla fine", "終了時に音と通知", "끝나면 소리와 알림"]
        case .timerLeftOf: return ["left of %d min", "осталось из %d мин", "restant sur %d min", "restan de %d min", "剩余 · 共 %d 分钟", "restam de %d min", "übrig von %d Min", "rimasti su %d min", "残り · 全 %d 分", "남음 · 총 %d분"]
        case .timerAlarm: return ["Alarm", "Будильник", "Alarme", "Alarma", "闹钟", "Alarme", "Wecker", "Sveglia", "アラーム", "알람"]
        case .timerSet: return ["Set", "Завести", "Régler", "Fijar", "设定", "Definir", "Stellen", "Imposta", "セット", "설정"]
        case .timerEndsAt: return ["Ends at %@", "Закончится в %@", "Fin à %@", "Termina a las %@", "%@ 结束", "Termina às %@", "Endet um %@", "Finisce alle %@", "%@ に終了", "%@에 종료"]

        case .mediaIdle: return ["Nothing is playing", "Ничего не играет", "Rien ne joue", "Nada suena", "没有播放内容", "Nada a tocar", "Nichts spielt", "Niente in riproduzione", "再生中の曲はありません", "재생 중인 항목 없음"]
        case .mediaSilent: return ["%@ is silent", "%@ молчит", "%@ est muet", "%@ está en silencio", "%@ 无声", "%@ está em silêncio", "%@ ist stumm", "%@ è muto", "%@ は無音です", "%@ 무음"]
        case .mediaNoSignal: return ["no signal", "нет сигнала", "pas de signal", "sin señal", "无信号", "sem sinal", "kein Signal", "nessun segnale", "信号なし", "신호 없음"]
        case .mediaPlay: return ["Play", "Играть", "Lire", "Reproducir", "播放", "Reproduzir", "Abspielen", "Riproduci", "再生", "재생"]
        case .mediaPlaying: return ["Playing", "Играет", "Lecture", "Reproduciendo", "正在播放", "A reproduzir", "Läuft", "In riproduzione", "再生中", "재생 중"]
        case .mediaPaused: return ["Paused", "На паузе", "En pause", "En pausa", "已暂停", "Em pausa", "Pausiert", "In pausa", "一時停止中", "일시정지됨"]
        case .mediaPlayers: return ["Players", "Плееры", "Lecteurs", "Reproductores", "播放器", "Leitores", "Player", "Lettori", "プレーヤー", "플레이어"]
        case .mediaControlNote: return ["Buttons control the selected player", "Кнопки управляют выбранным плеером", "Les boutons pilotent le lecteur choisi", "Los botones controlan el reproductor elegido", "按钮控制所选播放器", "Os botões controlam o leitor escolhido", "Die Tasten steuern den gewählten Player", "I pulsanti controllano il lettore scelto", "ボタンは選択中のプレーヤーを操作します", "버튼은 선택한 플레이어를 제어합니다"]
        case .mediaRecent: return ["Recently played", "Недавно играли", "Écoutés récemment", "Escuchado recientemente", "最近播放", "Ouvidas recentemente", "Zuletzt gespielt", "Ascoltati di recente", "最近再生した曲", "최근 재생"]
        case .mediaOnRepeat: return ["On repeat", "На повторе", "En boucle", "En bucle", "单曲循环", "Em repetição", "Auf Dauerschleife", "In loop", "リピート中", "반복 재생 중"]
        case .mediaPlays: return ["Plays: %@", "Прослушиваний: %@", "Écoutes : %@", "Reproducciones: %@", "播放次数：%@", "Reproduções: %@", "Wiedergaben: %@", "Ascolti: %@", "再生回数：%@", "재생 횟수: %@"]
        case .mediaProviders: return ["Choose a music app", "Выбери музыкальное приложение", "Choisis une app de musique", "Elige una app de música", "选择音乐应用", "Escolhe uma app de música", "Wähle eine Musik-App", "Scegli un'app musicale", "音楽アプリを選択", "음악 앱 선택"]
        case .mediaProvidersHint: return ["Pocket plays and controls music in these apps", "Pocket включает музыку и управляет ей в этих приложениях", "Pocket lance et contrôle la musique dans ces apps", "Pocket reproduce y controla la música en estas apps", "Pocket 可在这些应用中播放和控制音乐", "O Pocket toca e controla música nestas apps", "Pocket spielt und steuert Musik in diesen Apps", "Pocket riproduce e controlla la musica in queste app", "Pocket はこれらのアプリで音楽を再生・操作できます", "Pocket은 이 앱에서 음악을 재생하고 제어합니다"]
        case .mediaProviderOpen: return ["Open and connect", "Открыть и подключить", "Ouvrir et connecter", "Abrir y conectar", "打开并连接", "Abrir e ligar", "Öffnen und verbinden", "Apri e collega", "開いて接続", "열고 연결"]
        case .mediaProviderConnect: return ["Running · connect", "Запущено · подключить", "Ouvert · connecter", "Abierto · conectar", "已运行 · 连接", "Aberto · ligar", "Läuft · verbinden", "Aperto · collega", "起動中 · 接続", "실행 중 · 연결"]
        case .mediaProviderPermission: return ["Allow control in System Settings", "Разреши управление в Системных настройках", "Autorise le contrôle dans Réglages Système", "Permite el control en Ajustes del Sistema", "在系统设置中允许控制", "Permite o controlo nas Definições do Sistema", "Steuerung in den Systemeinstellungen erlauben", "Consenti il controllo in Impostazioni di Sistema", "システム設定で操作を許可", "시스템 설정에서 제어 허용"]
        case .mediaProviderGet: return ["Not installed · get it", "Не установлено · скачать", "Non installée · l'obtenir", "No instalada · obtener", "未安装 · 获取", "Não instalada · obter", "Nicht installiert · laden", "Non installata · scaricala", "未インストール · 入手", "설치되지 않음 · 받기"]
        case .mediaProviderMissing: return ["Not installed", "Не установлено", "Non installée", "No instalada", "未安装", "Não instalada", "Nicht installiert", "Non installata", "未インストール", "설치되지 않음"]

        case .clipCopied: return ["Copied", "Готово", "Copié", "Copiado", "已复制", "Copiado", "Kopiert", "Copiato", "コピー済み", "복사됨"]
        case .clipLatest: return ["Latest", "Последнее", "Dernier", "Lo último", "最新", "Mais recente", "Neueste", "Ultimo", "最新", "최근"]
        case .clipCopy: return ["Copy", "Копировать", "Copier", "Copiar", "复制", "Copiar", "Kopieren", "Copia", "コピー", "복사"]
        case .clipClear: return ["Clear", "Очистить", "Effacer", "Limpiar", "清除", "Limpar", "Leeren", "Svuota", "クリア", "지우기"]
        case .clipEmptyTitle: return ["empty", "пусто", "vide", "vacío", "空", "vazio", "leer", "vuoto", "空", "비어 있음"]
        case .clipEmptySub: return ["Copied text will appear here", "Скопированный текст появится здесь", "Le texte copié apparaîtra ici", "El texto copiado aparecerá aquí", "复制的文本会显示在这里", "O texto copiado aparecerá aqui", "Kopierter Text erscheint hier", "Il testo copiato apparirà qui", "コピーしたテキストがここに表示されます", "복사한 텍스트가 여기에 표시됩니다"]
        case .clipMemoryNote: return ["In memory · secrets skipped", "В памяти · секреты не сохраняются", "En mémoire · secrets ignorés", "En memoria · secretos omitidos", "仅内存 · 跳过密码", "Em memória · segredos ignorados", "Im Speicher · Geheimnisse ausgelassen", "In memoria · segreti esclusi", "メモリ内 · 機密は除外", "메모리 저장 · 비밀 제외"]
        case .ageNow: return ["now", "сейчас", "à l'instant", "ahora", "刚刚", "agora", "jetzt", "adesso", "たった今", "방금"]
        case .ageMin: return ["%d min", "%d мин", "%d min", "%d min", "%d 分钟", "%d min", "%d Min.", "%d min", "%d分", "%d분"]
        case .ageHour: return ["%d h", "%d ч", "%d h", "%d h", "%d 小时", "%d h", "%d Std.", "%d h", "%d時間", "%d시간"]
        case .kindLink: return ["link", "ссылка", "lien", "enlace", "链接", "ligação", "Link", "link", "リンク", "링크"]
        case .kindText: return ["text", "текст", "texte", "texto", "文本", "texto", "Text", "testo", "テキスト", "텍스트"]

        case .shelfEmpty: return ["Add files to the shelf", "Добавьте файлы на полку", "Ajoutez des fichiers à l'étagère", "Añade archivos al estante", "把文件添加到暂存架", "Adicione ficheiros à prateleira", "Dateien zur Ablage hinzufügen", "Aggiungi file alla mensola", "シェルフにファイルを追加", "선반에 파일을 추가하세요"]
        case .shelfLinksNote: return ["Links only — originals stay in place", "Только ссылки — оригиналы остаются на месте", "Liens seulement — les originaux restent en place", "Solo enlaces — los originales no se mueven", "仅链接 — 原文件保持原位", "Só ligações — os originais ficam no lugar", "Nur Links — Originale bleiben am Ort", "Solo link — gli originali restano al loro posto", "リンクのみ — 元ファイルは移動しません", "링크만 — 원본은 그대로"]
        case .shelfEmptySub: return ["Then drag them out anywhere", "Потом перетащите их куда угодно", "Faites-les ensuite glisser où vous voulez", "Luego arrástralos adonde quieras", "之后可拖到任何地方", "Depois arraste-os para onde quiser", "Später überallhin herausziehen", "Poi trascinali dove vuoi", "あとでどこへでもドラッグできます", "나중에 어디로든 끌어다 놓으세요"]
        case .shelfSection: return ["On the shelf", "На полке", "Sur l'étagère", "En la estantería", "架上文件", "Na prateleira", "Im Regal", "Sullo scaffale", "シェルフ内", "선반에 있음"]
        case .shelfReveal: return ["Show in Finder", "Показать в Finder", "Afficher dans le Finder", "Mostrar en Finder", "在访达中显示", "Mostrar no Finder", "Im Finder zeigen", "Mostra nel Finder", "Finderに表示", "Finder에서 보기"]
        case .shelfAdd: return ["Add file…", "Добавить файл…", "Ajouter un fichier…", "Añadir archivo…", "添加文件…", "Adicionar ficheiro…", "Datei hinzufügen…", "Aggiungi file…", "ファイルを追加…", "파일 추가…"]

        case .calAllDay: return ["all day", "весь день", "toute la journée", "todo el día", "全天", "o dia todo", "ganztägig", "tutto il giorno", "終日", "종일"]
        case .calJoin: return ["Join", "Войти", "Rejoindre", "Unirse", "加入", "Entrar", "Beitreten", "Entra", "参加", "참여"]
        case .calNow: return ["now", "сейчас", "maintenant", "ahora", "现在", "agora", "jetzt", "ora", "今", "지금"]
        case .calStartsInMinutes: return ["in %d min", "через %d мин", "dans %d min", "en %d min", "%d 分钟后", "em %d min", "in %d Min.", "tra %d min", "%d分後", "%d분 후"]
        case .calUpNext: return ["Up next", "Далее", "À suivre", "A continuación", "接下来", "A seguir", "Als Nächstes", "A seguire", "次の予定", "다음 일정"]
        case .calNewEventAt: return ["New event at %@", "Новое событие в %@", "Nouvel événement à %@", "Nuevo evento a las %@", "%@ 新建日程", "Novo evento às %@", "Neuer Termin um %@", "Nuovo evento alle %@", "%@ に新規予定", "%@에 새 일정"]
        case .calStartsInHours: return ["in %dh %02dm", "через %dч %02dм", "dans %dh %02dm", "en %dh %02dm", "%d小时%02d分后", "em %dh %02dm", "in %dh %02dm", "tra %dh %02dm", "%d時間%02d分後", "%d시간 %02d분 후"]
        case .calNoEvents: return ["no events", "нет событий", "aucun événement", "sin eventos", "没有日程", "sem eventos", "keine Termine", "nessun evento", "予定なし", "일정 없음"]
        case .calToday: return ["Today", "Сегодня", "Aujourd'hui", "Hoy", "今天", "Hoje", "Heute", "Oggi", "今日", "오늘"]
        case .calTomorrow: return ["Tomorrow", "Завтра", "Demain", "Mañana", "明天", "Amanhã", "Morgen", "Domani", "明日", "내일"]
        case .calNewEvent: return ["New event", "Новое событие", "Nouvel événement", "Nuevo evento", "新建日程", "Novo evento", "Neuer Termin", "Nuovo evento", "新規イベント", "새 일정"]
        case .calEditEvent: return ["Edit event", "Изменить событие", "Modifier l'événement", "Editar evento", "编辑日程", "Editar evento", "Termin bearbeiten", "Modifica evento", "イベントを編集", "일정 편집"]
        case .calTitleField: return ["Title", "Название", "Titre", "Título", "标题", "Título", "Titel", "Titolo", "タイトル", "제목"]
        case .calStarts: return ["Starts", "Начало", "Début", "Inicio", "开始", "Início", "Beginn", "Inizio", "開始", "시작"]
        case .calEnds: return ["Ends", "Конец", "Fin", "Fin", "结束", "Fim", "Ende", "Fine", "終了", "종료"]
        case .calLocationField: return ["Location", "Место", "Lieu", "Ubicación", "地点", "Local", "Ort", "Luogo", "場所", "위치"]
        case .calURLField: return ["URL", "Ссылка", "URL", "URL", "网址", "URL", "URL", "URL", "URL", "URL"]
        case .calNotesField: return ["Notes", "Заметки", "Notes", "Notas", "备注", "Notas", "Notizen", "Note", "メモ", "메모"]
        case .calAttendees: return ["Attendees", "Участники", "Participants", "Asistentes", "参与者", "Participantes", "Teilnehmer", "Partecipanti", "参加者", "참석자"]
        case .calOrganizer: return ["Organizer", "Организатор", "Organisateur", "Organizador", "组织者", "Organizador", "Organisator", "Organizzatore", "主催者", "주최자"]
        case .calOpenInCalendar: return ["Open in Calendar", "Открыть в Календаре", "Ouvrir dans Calendrier", "Abrir en Calendario", "在日历中打开", "Abrir no Calendário", "In Kalender öffnen", "Apri in Calendario", "カレンダーで開く", "캘린더에서 열기"]
        case .calInviteesHint: return ["Invitees are added in Calendar", "Участники добавляются в Календаре", "Les invités s'ajoutent dans Calendrier", "Los invitados se añaden en Calendario", "邀请对象在日历中添加", "Os convidados são adicionados no Calendário", "Eingeladene werden im Kalender hinzugefügt", "Gli invitati si aggiungono in Calendario", "参加者はカレンダーで追加します", "초대 대상은 캘린더에서 추가합니다"]
        case .calDelete: return ["Delete", "Удалить", "Supprimer", "Eliminar", "删除", "Apagar", "Löschen", "Elimina", "削除", "삭제"]
        case .calConfirmDelete: return ["Confirm delete", "Подтвердить удаление", "Confirmer la suppression", "Confirmar eliminación", "确认删除", "Confirmar exclusão", "Löschen bestätigen", "Conferma eliminazione", "削除を確認", "삭제 확인"]
        case .calSave: return ["Save", "Сохранить", "Enregistrer", "Guardar", "保存", "Guardar", "Sichern", "Salva", "保存", "저장"]
        case .calEdit: return ["Edit", "Изменить", "Modifier", "Editar", "编辑", "Editar", "Bearbeiten", "Modifica", "編集", "편집"]

        case .notesEmptyTitle: return ["no notes", "нет заметок", "aucune note", "sin notas", "没有备忘录", "sem notas", "keine Notizen", "nessuna nota", "メモなし", "메모 없음"]
        case .notesContinue: return ["Continue", "Продолжить", "Reprendre", "Continuar", "继续", "Continuar", "Weiter", "Continua", "続ける", "이어서"]
        case .notesEmptySub: return ["Type below — Enter saves a note", "Напишите ниже — Enter сохранит заметку", "Écrivez ci-dessous — Entrée enregistre", "Escribe abajo — Enter guarda la nota", "在下方输入 — 回车保存", "Escreva abaixo — Enter guarda a nota", "Unten tippen — Enter speichert", "Scrivi sotto — Invio salva la nota", "下に入力 — Enterで保存", "아래에 입력 — Enter로 저장"]
        case .notesQuickPlaceholder: return ["Quick note…", "Быстрая заметка…", "Note rapide…", "Nota rápida…", "快速记录…", "Nota rápida…", "Schnellnotiz…", "Nota rapida…", "クイックメモ…", "빠른 메모…"]
        case .notesNew: return ["New", "Новая", "Nouvelle", "Nueva", "新建", "Nova", "Neu", "Nuova", "新規", "새로 만들기"]
        case .notesFolder: return ["Notes folder", "Папка заметок", "Dossier des notes", "Carpeta de notas", "备忘录文件夹", "Pasta de notas", "Notizen-Ordner", "Cartella note", "メモフォルダ", "메모 폴더"]
        case .notesDeleteFailed: return ["Could not delete: %@", "Не удалось удалить: %@", "Suppression impossible : %@", "No se pudo eliminar: %@", "无法删除：%@", "Não foi possível apagar: %@", "Löschen nicht möglich: %@", "Impossibile eliminare: %@", "削除できませんでした：%@", "삭제할 수 없음: %@"]
        case .notesSystemTrashFailed: return ["macOS would not move %@ to its Trash — use Show in Finder", "macOS не перенёс %@ в Корзину — откройте в Finder", "macOS n'a pas placé %@ dans sa corbeille — ouvrez-la dans le Finder", "macOS no movió %@ a su Papelera: ábrela en el Finder", "macOS 未能将 %@ 移到废纸篓 — 请在访达中打开", "O macOS não moveu %@ para o Lixo — abra no Finder", "macOS hat %@ nicht in den Papierkorb gelegt — im Finder öffnen", "macOS non ha spostato %@ nel Cestino: aprilo nel Finder", "macOS が %@ をゴミ箱に移動できませんでした — Finderで開いてください", "macOS가 %@을(를) 휴지통으로 옮기지 못함 — Finder에서 여세요"]
        case .notesShowInFinder: return ["Show in Finder", "Показать в Finder", "Afficher dans le Finder", "Mostrar en el Finder", "在访达中显示", "Mostrar no Finder", "Im Finder zeigen", "Mostra nel Finder", "Finderで表示", "Finder에서 보기"]
        case .notesUndoFailed: return ["Could not undo — some notes are still in the trash", "Не удалось отменить — часть заметок осталась в корзине", "Annulation impossible — des notes sont encore dans la corbeille", "No se pudo deshacer: algunas notas siguen en la papelera", "无法撤销 — 部分笔记仍在废纸篓中", "Não foi possível anular — algumas notas continuam no lixo", "Rückgängig nicht möglich — einige Notizen liegen noch im Papierkorb", "Impossibile annullare: alcune note sono ancora nel cestino", "取り消せませんでした — 一部のメモはゴミ箱に残っています", "실행 취소할 수 없음 — 일부 메모가 휴지통에 남아 있습니다"]
        case .notesRestoreFailed: return ["Could not restore: %@", "Не удалось восстановить: %@", "Restauration impossible : %@", "No se pudo restaurar: %@", "无法恢复：%@", "Não foi possível restaurar: %@", "Wiederherstellen nicht möglich: %@", "Impossibile ripristinare: %@", "復元できませんでした：%@", "복원할 수 없음: %@"]
        case .notesMovedToTrash: return ["Moved to trash", "Перемещено в корзину", "Placée dans la corbeille", "Movida a la papelera", "已移到废纸篓", "Movida para o lixo", "In den Papierkorb gelegt", "Spostata nel cestino", "ゴミ箱に移動しました", "휴지통으로 이동함"]
        case .notesMovedCountToTrash: return ["Moved %d to trash", "В корзину: %d", "%d placée(s) dans la corbeille", "%d movidas a la papelera", "已将 %d 条移到废纸篓", "%d movidas para o lixo", "%d in den Papierkorb gelegt", "%d spostate nel cestino", "%d件をゴミ箱に移動しました", "%d개를 휴지통으로 이동함"]
        case .notesMovedCountToGroup: return ["Grouped %d", "В группе: %d", "%d regroupée(s)", "%d agrupadas", "已归组 %d 条", "%d agrupadas", "%d gruppiert", "%d raggruppate", "%d件をグループ化しました", "%d개를 그룹으로 묶음"]
        case .notesNewGroup: return ["New group", "Новая группа", "Nouveau groupe", "Nuevo grupo", "新建组", "Novo grupo", "Neue Gruppe", "Nuovo gruppo", "新規グループ", "새 그룹"]
        case .notesGroupFailed: return ["Could not move to the group: %@", "Не удалось переместить в группу: %@", "Déplacement dans le groupe impossible : %@", "No se pudo mover al grupo: %@", "无法移入组：%@", "Não foi possível mover para o grupo: %@", "Verschieben in die Gruppe nicht möglich: %@", "Impossibile spostare nel gruppo: %@", "グループに移動できませんでした：%@", "그룹으로 옮길 수 없음: %@"]
        case .notesSelect: return ["Select", "Выбрать", "Sélectionner", "Seleccionar", "选择", "Selecionar", "Auswählen", "Seleziona", "選択", "선택"]
        case .notesSelectedCount: return ["%d selected", "выбрано %d", "%d sélectionnée(s)", "%d seleccionadas", "已选 %d", "%d selecionadas", "%d ausgewählt", "%d selezionate", "%d件を選択", "%d개 선택됨"]
        case .notesGroup: return ["Group", "Сгруппировать", "Regrouper", "Agrupar", "归组", "Agrupar", "Gruppieren", "Raggruppa", "グループ化", "그룹으로 묶기"]
        case .notesDone: return ["Done", "Готово", "Terminé", "Listo", "完成", "Concluído", "Fertig", "Fine", "完了", "완료"]
        case .notesGroupName: return ["Group name", "Название группы", "Nom du groupe", "Nombre del grupo", "组名称", "Nome do grupo", "Gruppenname", "Nome del gruppo", "グループ名", "그룹 이름"]
        case .notesUndo: return ["Undo", "Отменить", "Annuler", "Deshacer", "撤销", "Anular", "Widerrufen", "Annulla", "取り消す", "실행 취소"]
        case .notesTrash: return ["Trash", "Корзина", "Corbeille", "Papelera", "废纸篓", "Lixo", "Papierkorb", "Cestino", "ゴミ箱", "휴지통"]
        case .notesRestore: return ["Restore", "Восстановить", "Restaurer", "Restaurar", "恢复", "Restaurar", "Wiederherstellen", "Ripristina", "復元", "복원"]
        case .notesDeleteForever: return ["Delete forever", "Удалить навсегда", "Supprimer définitivement", "Eliminar para siempre", "永久删除", "Apagar para sempre", "Endgültig löschen", "Elimina per sempre", "完全に削除", "영구 삭제"]
        case .notesEmptyTrash: return ["Empty trash", "Очистить корзину", "Vider la corbeille", "Vaciar papelera", "清空废纸篓", "Esvaziar lixo", "Papierkorb leeren", "Svuota cestino", "ゴミ箱を空にする", "휴지통 비우기"]
        case .notesTrashEmpty: return ["trash is empty", "корзина пуста", "corbeille vide", "papelera vacía", "废纸篓为空", "lixo vazio", "Papierkorb ist leer", "cestino vuoto", "ゴミ箱は空です", "휴지통이 비어 있음"]
        case .notesDeletedAgo: return ["deleted %@", "удалено %@", "supprimée %@", "eliminada %@", "删除于 %@", "apagada %@", "gelöscht %@", "eliminata %@", "%@ に削除", "%@ 삭제됨"]
        case .notesChange: return ["Change…", "Изменить…", "Modifier…", "Cambiar…", "更改…", "Alterar…", "Ändern…", "Cambia…", "変更…", "변경…"]

        case .speechListening: return ["Listening…", "Слушаю…", "J'écoute…", "Escuchando…", "正在聆听…", "A ouvir…", "Höre zu…", "In ascolto…", "聞き取り中…", "듣는 중…"]
        case .speechDenied: return ["Microphone or speech recognition is not allowed", "Нет доступа к микрофону или распознаванию речи", "Micro ou reconnaissance vocale non autorisés", "Micrófono o reconocimiento de voz no permitidos", "麦克风或语音识别未授权", "Microfone ou reconhecimento de voz não autorizados", "Mikrofon oder Spracherkennung nicht erlaubt", "Microfono o riconoscimento vocale non consentiti", "マイクまたは音声認識が許可されていません", "마이크 또는 음성 인식이 허용되지 않음"]
        case .speechOpenSettings: return ["Open System Settings", "Открыть настройки системы", "Ouvrir Réglages Système", "Abrir Ajustes del Sistema", "打开系统设置", "Abrir Definições do Sistema", "Systemeinstellungen öffnen", "Apri Impostazioni di Sistema", "システム設定を開く", "시스템 설정 열기"]

        case .setAccounts: return ["Accounts", "Аккаунты", "Comptes", "Cuentas", "账户", "Contas", "Konten", "Account", "アカウント", "계정"]
        case .mailSetupTitle: return ["no account", "нет аккаунта", "aucun compte", "sin cuenta", "未设置账户", "sem conta", "kein Konto", "nessun account", "アカウントなし", "계정 없음"]
        case .mailSetupSub: return ["Connect your mailbox — it stays between your Mac and your provider", "Подключите ящик — данные ходят только между Mac и вашим провайдером", "Connectez votre boîte — tout reste entre votre Mac et votre fournisseur", "Conecta tu buzón — todo queda entre tu Mac y tu proveedor", "连接邮箱 — 数据仅在您的 Mac 与邮件服务商之间传输", "Ligue a sua caixa — tudo fica entre o Mac e o fornecedor", "Postfach verbinden — alles bleibt zwischen Mac und Anbieter", "Collega la casella — resta tra il tuo Mac e il provider", "メールボックスを接続 — データはMacとプロバイダ間のみ", "메일함 연결 — 데이터는 Mac과 제공업체 사이에만"]
        case .mailAddAction: return ["Add mail", "Добавить почту", "Ajouter une boîte mail", "Añadir correo", "添加邮箱", "Adicionar e-mail", "Mail hinzufügen", "Aggiungi posta", "メールを追加", "메일 추가"]
        case .mailGetAppPassword: return ["Get app password", "Получить пароль приложения", "Obtenir un mot de passe d'application", "Obtener contraseña de aplicación", "获取应用专用密码", "Obter palavra-passe de aplicação", "App-Passwort holen", "Ottieni password per le app", "アプリパスワードを取得", "앱 암호 받기"]
        case .mailAppPasswordStep: return ["Create a password for Pocket there and copy it — it appears here by itself", "Создайте там пароль для Pocket и скопируйте — он появится здесь сам", "Créez-y un mot de passe pour Pocket et copiez-le — il apparaîtra ici tout seul", "Crea allí una contraseña para Pocket y cópiala — aparecerá aquí sola", "在那里为 Pocket 创建密码并复制 — 它会自动出现在这里", "Crie lá uma palavra-passe para o Pocket e copie-a — ela aparece aqui sozinha", "Dort ein Passwort für Pocket erstellen und kopieren — es erscheint hier von selbst", "Crea lì una password per Pocket e copiala — comparirà qui da sola", "そこでPocket用のパスワードを作成してコピー — ここに自動で入ります", "거기서 Pocket용 암호를 만들어 복사하세요 — 여기에 자동으로 입력됩니다"]
        case .mailPasswordPickedUp: return ["Password picked up from the clipboard", "Пароль взят из буфера обмена", "Mot de passe récupéré du presse-papiers", "Contraseña tomada del portapapeles", "已从剪贴板获取密码", "Palavra-passe obtida da área de transferência", "Passwort aus der Zwischenablage übernommen", "Password presa dagli appunti", "クリップボードからパスワードを取得しました", "클립보드에서 암호를 가져왔습니다"]
        case .mailConnect: return ["Connect", "Подключить", "Connecter", "Conectar", "连接", "Ligar", "Verbinden", "Connetti", "接続", "연결"]
        case .mailErrorRejected: return ["The provider did not accept this address and password", "Провайдер не принял этот адрес и пароль", "Le fournisseur a refusé cette adresse et ce mot de passe", "El proveedor no aceptó esta dirección y contraseña", "服务商未接受此地址和密码", "O fornecedor não aceitou este endereço e palavra-passe", "Der Anbieter hat Adresse und Passwort nicht akzeptiert", "Il provider non ha accettato indirizzo e password", "プロバイダがこのアドレスとパスワードを受け付けませんでした", "제공업체가 이 주소와 암호를 받아들이지 않았습니다"]
        case .mailErrorUnreachable: return ["Could not reach the mail server — check the internet connection and the address", "Не удалось связаться с почтовым сервером — проверьте интернет и адрес", "Serveur de messagerie injoignable — vérifiez la connexion internet et l'adresse", "No se pudo conectar con el servidor de correo — revisa internet y la dirección", "无法连接邮件服务器 — 请检查网络和地址", "Não foi possível contactar o servidor de e-mail — verifique a internet e o endereço", "Mailserver nicht erreichbar — Internetverbindung und Adresse prüfen", "Impossibile raggiungere il server di posta — controlla internet e l'indirizzo", "メールサーバに接続できません — ネット接続とアドレスを確認してください", "메일 서버에 연결할 수 없습니다 — 인터넷과 주소를 확인하세요"]
        case .mailErrorNotSaved: return ["Could not save the password to the Keychain", "Не удалось сохранить пароль в Связке ключей", "Impossible d'enregistrer le mot de passe dans le trousseau", "No se pudo guardar la contraseña en el llavero", "无法将密码保存到钥匙串", "Não foi possível guardar a palavra-passe no Porta-chaves", "Passwort konnte nicht im Schlüsselbund gespeichert werden", "Impossibile salvare la password nel Portachiavi", "パスワードをキーチェーンに保存できませんでした", "암호를 키체인에 저장할 수 없습니다"]
        case .mailSignInWith: return ["Sign in with %@", "Войти через %@", "Se connecter avec %@", "Iniciar sesión con %@", "使用 %@ 登录", "Iniciar sessão com %@", "Mit %@ anmelden", "Accedi con %@", "%@ でサインイン", "%@(으)로 로그인"]
        case .mailConnectWithPassword: return ["Connect with a password", "Подключить по паролю", "Connecter avec un mot de passe", "Conectar con contraseña", "使用密码连接", "Ligar com palavra-passe", "Mit Passwort verbinden", "Connetti con una password", "パスワードで接続", "비밀번호로 연결"]
        case .mailSignInNotAvailable: return ["Sign-in is not available in this build.", "В этой сборке вход недоступен.", "La connexion n'est pas disponible dans cette version.", "El inicio de sesión no está disponible en esta versión.", "此版本不支持登录。", "O início de sessão não está disponível nesta versão.", "Die Anmeldung ist in dieser Version nicht verfügbar.", "L'accesso non è disponibile in questa versione.", "このビルドではサインインを利用できません。", "이 빌드에서는 로그인을 사용할 수 없습니다."]
        case .mailGoogleUnverifiedNote: return ["Google may warn that it hasn't verified Pocket: choose “Advanced”, then “Go to Pocket”. If Google won't let you through, connect with an app password instead.", "Google может предупредить, что не проверил Pocket: нажмите «Дополнительные настройки», затем «Перейти на страницу Pocket». Если Google не пускает дальше, подключите почту по паролю приложения.", "Google peut avertir qu'il n'a pas validé Pocket : choisissez « Paramètres avancés », puis « Accéder à Pocket ». Si Google bloque, connectez-vous avec un mot de passe d'application.", "Google puede avisar de que no ha verificado Pocket: elige «Configuración avanzada» y luego «Ir a Pocket». Si Google no te deja continuar, conecta con una contraseña de aplicación.", "Google 可能提示尚未验证 Pocket：点击“高级”，再点击“转至 Pocket”。如果 Google 不允许继续，请改用应用专用密码连接。", "A Google pode avisar que não verificou o Pocket: escolha «Avançadas» e depois «Aceder a Pocket». Se a Google não deixar continuar, ligue com uma palavra-passe de aplicação.", "Google warnt eventuell, dass Pocket nicht überprüft wurde: „Erweitert“ und dann „Weiter zu Pocket“ wählen. Lässt Google dich nicht weiter, verbinde dich mit einem App-Passwort.", "Google potrebbe avvisare che non ha verificato Pocket: scegli «Avanzate», poi «Vai a Pocket». Se Google non ti fa proseguire, connettiti con una password per le app.", "Google が「Pocket は確認されていません」と表示することがあります。「詳細」→「Pocket に移動」で続行できます。先へ進めない場合はアプリ パスワードで接続してください。", "Google에서 Pocket이 확인되지 않았다고 경고할 수 있습니다. ‘고급’을 누른 뒤 ‘Pocket(으)로 이동’을 선택하세요. 계속할 수 없다면 앱 비밀번호로 연결하세요."]
        case .mailSignInWaiting: return ["Finish signing in in the browser…", "Завершите вход в браузере…", "Terminez la connexion dans le navigateur…", "Termina de iniciar sesión en el navegador…", "请在浏览器中完成登录…", "Termine o início de sessão no navegador…", "Anmeldung im Browser abschließen…", "Completa l'accesso nel browser…", "ブラウザでサインインを完了してください…", "브라우저에서 로그인을 완료하세요…"]
        case .mailErrorSignInDenied: return ["Sign-in was cancelled on the provider's page", "Вход отменён на странице провайдера", "Connexion annulée sur la page du fournisseur", "Se canceló el inicio de sesión en la página del proveedor", "已在服务商页面取消登录", "O início de sessão foi cancelado na página do fornecedor", "Anmeldung auf der Seite des Anbieters abgebrochen", "Accesso annullato sulla pagina del provider", "プロバイダのページでサインインがキャンセルされました", "제공업체 페이지에서 로그인이 취소되었습니다"]
        case .mailErrorSignInTimedOut: return ["Sign-in took too long — try again", "Вход занял слишком много времени — попробуйте ещё раз", "La connexion a pris trop de temps — réessayez", "El inicio de sesión tardó demasiado — inténtalo de nuevo", "登录超时 — 请重试", "O início de sessão demorou demasiado — tente novamente", "Anmeldung hat zu lange gedauert — erneut versuchen", "L'accesso ha richiesto troppo tempo — riprova", "サインインに時間がかかりすぎました — もう一度お試しください", "로그인 시간이 초과되었습니다 — 다시 시도하세요"]
        case .mailErrorSignInUnreachable: return ["Could not reach the provider — check the internet connection", "Не удалось связаться с провайдером — проверьте интернет", "Fournisseur injoignable — vérifiez la connexion internet", "No se pudo conectar con el proveedor — revisa internet", "无法连接服务商 — 请检查网络", "Não foi possível contactar o fornecedor — verifique a internet", "Anbieter nicht erreichbar — Internetverbindung prüfen", "Impossibile raggiungere il provider — controlla internet", "プロバイダに接続できません — ネット接続を確認してください", "제공업체에 연결할 수 없습니다 — 인터넷을 확인하세요"]
        case .mailErrorSignInRefused: return ["Sign-in did not go through.", "Вход не удался.", "La connexion n'a pas abouti.", "No se pudo iniciar sesión.", "登录未成功。", "O início de sessão não foi concluído.", "Die Anmeldung hat nicht geklappt.", "L'accesso non è riuscito.", "サインインできませんでした。", "로그인하지 못했습니다."]
        case .mailErrorSignInOrPassword: return ["You can connect with a password instead.", "Можно подключить почту по паролю.", "Vous pouvez vous connecter avec un mot de passe.", "Puedes conectar con una contraseña.", "也可以改用密码连接。", "Pode ligar com uma palavra-passe.", "Du kannst dich stattdessen mit einem Passwort verbinden.", "Puoi connetterti con una password.", "代わりにパスワードで接続できます。", "대신 비밀번호로 연결할 수 있습니다."]
        case .mailSignedOut: return ["Signed out: access to this mailbox has ended", "Вы вышли: доступ к этому ящику закончился", "Déconnecté : l'accès à cette boîte a pris fin", "Sesión cerrada: el acceso a este buzón ha terminado", "已退出：对此邮箱的访问已结束", "Sessão terminada: o acesso a esta caixa acabou", "Abgemeldet: Der Zugriff auf dieses Postfach ist abgelaufen", "Disconnesso: l'accesso a questa casella è terminato", "サインアウトしました：このメールボックスへのアクセスが終了しました", "로그아웃됨: 이 메일함에 대한 접근이 종료되었습니다"]
        case .mailSignInAgain: return ["Sign in again", "Войти снова", "Se reconnecter", "Volver a iniciar sesión", "重新登录", "Iniciar sessão novamente", "Erneut anmelden", "Accedi di nuovo", "もう一度サインイン", "다시 로그인"]
        case .mailErrorSignInWrongAccount: return ["That is another mailbox — sign in as %@", "Это другой ящик — войдите как %@", "C'est une autre boîte — connectez-vous en tant que %@", "Es otro buzón — inicia sesión como %@", "这是另一个邮箱 — 请以 %@ 登录", "É outra caixa — inicie sessão como %@", "Das ist ein anderes Postfach — melde dich als %@ an", "È un'altra casella — accedi come %@", "別のメールボックスです — %@ でサインインしてください", "다른 메일함입니다 — %@(으)로 로그인하세요"]
        case .mailErrorYandexMailClientsOff: return ["Yandex did not open this mailbox. In Yandex Mail settings, under “Email clients”, turn on IMAP and “App passwords and OAuth tokens”, then sign in again. Also check that you signed in as this address.", "Яндекс не открыл этот ящик. В настройках Яндекс Почты, в разделе «Почтовые программы», включите IMAP и «Пароли приложений и OAuth-токены», затем войдите снова. И проверьте, что вошли именно под этим адресом.", "Yandex n'a pas ouvert cette boîte. Dans les réglages de Yandex Mail, section « Email clients », activez IMAP et « App passwords and OAuth tokens », puis reconnectez-vous. Vérifiez aussi que vous vous êtes connecté avec cette adresse.", "Yandex no abrió este buzón. En los ajustes de Yandex Mail, sección «Email clients», activa IMAP y «App passwords and OAuth tokens», y vuelve a iniciar sesión. Comprueba también que iniciaste sesión con esta dirección.", "Yandex 未能打开此邮箱。请在 Yandex Mail 设置的“Email clients”中开启 IMAP 和“App passwords and OAuth tokens”，然后重新登录。另请确认登录的是这个地址。", "A Yandex não abriu esta caixa. Nas definições do Yandex Mail, secção «Email clients», ative o IMAP e «App passwords and OAuth tokens» e inicie sessão novamente. Confirme também que iniciou sessão com este endereço.", "Yandex hat dieses Postfach nicht geöffnet. In den Yandex-Mail-Einstellungen unter „Email clients“ IMAP und „App passwords and OAuth tokens“ einschalten und erneut anmelden. Prüfe auch, ob du dich mit dieser Adresse angemeldet hast.", "Yandex non ha aperto questa casella. Nelle impostazioni di Yandex Mail, sezione «Email clients», attiva IMAP e «App passwords and OAuth tokens», poi accedi di nuovo. Controlla anche di aver effettuato l'accesso con questo indirizzo.", "Yandex がこのメールボックスを開けませんでした。Yandex Mail の設定の「Email clients」で IMAP と「App passwords and OAuth tokens」をオンにして、もう一度サインインしてください。このアドレスでサインインしたかも確認してください。", "Yandex가 이 메일함을 열지 못했습니다. Yandex Mail 설정의 ‘Email clients’에서 IMAP과 ‘App passwords and OAuth tokens’를 켠 뒤 다시 로그인하세요. 이 주소로 로그인했는지도 확인하세요."]
        case .mailOpenYandexMailSettings: return ["Open Yandex Mail settings", "Открыть настройки Яндекс Почты", "Ouvrir les réglages de Yandex Mail", "Abrir los ajustes de Yandex Mail", "打开 Yandex Mail 设置", "Abrir as definições do Yandex Mail", "Yandex-Mail-Einstellungen öffnen", "Apri le impostazioni di Yandex Mail", "Yandex Mail の設定を開く", "Yandex Mail 설정 열기"]
        case .mailErrorSignInPortInUse: return ["Another app is using the port Pocket needs to finish signing in. Quit that app and try again.", "Другое приложение занимает порт, нужный Pocket для входа. Закройте его и попробуйте ещё раз.", "Une autre app utilise le port dont Pocket a besoin pour la connexion. Quittez-la et réessayez.", "Otra app está usando el puerto que Pocket necesita para iniciar sesión. Ciérrala e inténtalo de nuevo.", "另一个应用正在占用 Pocket 登录所需的端口。请退出该应用后重试。", "Outra app está a usar a porta de que o Pocket precisa para iniciar sessão. Feche-a e tente novamente.", "Eine andere App belegt den Port, den Pocket für die Anmeldung braucht. Beende sie und versuche es erneut.", "Un'altra app sta usando la porta che serve a Pocket per l'accesso. Chiudila e riprova.", "Pocket のサインインに必要なポートを別のアプリが使用しています。そのアプリを終了して、もう一度お試しください。", "다른 앱이 Pocket 로그인에 필요한 포트를 사용 중입니다. 그 앱을 종료하고 다시 시도하세요."]
        case .mailErrorSignInBrowserUnavailable: return ["Could not open the browser — check that a default browser is set", "Не удалось открыть браузер — проверьте, что выбран браузер по умолчанию", "Impossible d'ouvrir le navigateur — vérifiez qu'un navigateur par défaut est choisi", "No se pudo abrir el navegador — comprueba que hay un navegador predeterminado", "无法打开浏览器 — 请检查是否设置了默认浏览器", "Não foi possível abrir o navegador — verifique se há um navegador predefinido", "Browser konnte nicht geöffnet werden — prüfe, ob ein Standardbrowser festgelegt ist", "Impossibile aprire il browser — controlla che sia impostato un browser predefinito", "ブラウザを開けませんでした — デフォルトのブラウザが設定されているか確認してください", "브라우저를 열 수 없습니다 — 기본 브라우저가 설정되어 있는지 확인하세요"]
        case .mailSignInReturnPage: return ["You can close this tab and return to Pocket.", "Можно закрыть эту вкладку и вернуться в Pocket.", "Vous pouvez fermer cet onglet et revenir à Pocket.", "Puedes cerrar esta pestaña y volver a Pocket.", "可以关闭此标签页并返回 Pocket。", "Pode fechar este separador e voltar ao Pocket.", "Du kannst diesen Tab schließen und zu Pocket zurückkehren.", "Puoi chiudere questa scheda e tornare a Pocket.", "このタブを閉じて Pocket に戻ってください。", "이 탭을 닫고 Pocket으로 돌아가세요."]
        case .mailInboxEmpty: return ["inbox is empty", "входящие пусты", "boîte vide", "bandeja vacía", "收件箱为空", "caixa vazia", "Posteingang leer", "posta vuota", "受信トレイは空", "받은편지함 비어 있음"]
        case .mailSectionNew: return ["New", "Новые", "Nouveaux", "Nuevos", "新邮件", "Novos", "Neu", "Nuovi", "新着", "새 메일"]
        case .mailSectionEarlier: return ["Earlier", "Ранее", "Plus tôt", "Anteriores", "更早", "Anteriores", "Früher", "Precedenti", "以前", "이전"]
        case .mailReplyTo: return ["Reply to %@…", "Ответить: %@…", "Répondre à %@…", "Responder a %@…", "回复 %@…", "Responder a %@…", "%@ antworten…", "Rispondi a %@…", "%@ に返信…", "%@에게 답장…"]
        case .mailOpenInApp: return ["Open in Mail", "Открыть в почте", "Ouvrir dans Mail", "Abrir en Mail", "在邮件App中打开", "Abrir no Mail", "In Mail öffnen", "Apri in Mail", "メールで開く", "Mail에서 열기"]
        case .mailNoBody: return ["(no text)", "(нет текста)", "(pas de texte)", "(sin texto)", "（无正文）", "(sem texto)", "(kein Text)", "(nessun testo)", "（本文なし）", "(본문 없음)"]
        case .mailNoSubject: return ["(no subject)", "(без темы)", "(sans objet)", "(sin asunto)", "（无主题）", "(sem assunto)", "(kein Betreff)", "(nessun oggetto)", "（件名なし）", "(제목 없음)"]
        case .mailReply: return ["Reply", "Ответить", "Répondre", "Responder", "回复", "Responder", "Antworten", "Rispondi", "返信", "답장"]
        case .mailReplyAll: return ["Reply all", "Ответить всем", "Répondre à tous", "Responder a todos", "全部回复", "Responder a todos", "Allen antworten", "Rispondi a tutti", "全員に返信", "전체 답장"]
        case .mailForward: return ["Forward", "Переслать", "Transférer", "Reenviar", "转发", "Reencaminhar", "Weiterleiten", "Inoltra", "転送", "전달"]
        case .mailCc: return ["Cc", "Копия", "Cc", "Cc", "抄送", "Cc", "Cc", "Cc", "Cc", "참조"]
        case .mailForwardedHeader: return ["Forwarded message", "Пересланное сообщение", "Message transféré", "Mensaje reenviado", "转发的邮件", "Mensagem reencaminhada", "Weitergeleitete Nachricht", "Messaggio inoltrato", "転送メッセージ", "전달된 메시지"]
        case .mailReplyPlaceholder: return ["Your reply…", "Ваш ответ…", "Votre réponse…", "Tu respuesta…", "你的回复…", "A sua resposta…", "Ihre Antwort…", "La tua risposta…", "返信を入力…", "답장 입력…"]
        case .mailSend: return ["Send", "Отправить", "Envoyer", "Enviar", "发送", "Enviar", "Senden", "Invia", "送信", "보내기"]
        case .mailSending: return ["Sending…", "Отправка…", "Envoi…", "Enviando…", "发送中…", "A enviar…", "Senden…", "Invio…", "送信中…", "보내는 중…"]
        case .mailSent: return ["Sent", "Отправлено", "Envoyé", "Enviado", "已发送", "Enviado", "Gesendet", "Inviato", "送信済み", "보냄"]
        case .mailCancel: return ["Cancel", "Отмена", "Annuler", "Cancelar", "取消", "Cancelar", "Abbrechen", "Annulla", "キャンセル", "취소"]
        case .mailShowImages: return ["Show images", "Показать картинки", "Afficher les images", "Mostrar imágenes", "显示图片", "Mostrar imagens", "Bilder anzeigen", "Mostra immagini", "画像を表示", "이미지 표시"]
        case .mailHideImages: return ["Hide images", "Скрыть картинки", "Masquer les images", "Ocultar imágenes", "隐藏图片", "Ocultar imagens", "Bilder ausblenden", "Nascondi immagini", "画像を隠す", "이미지 숨기기"]
        case .mailSearchPlaceholder: return ["Search mail…", "Поиск по почте…", "Rechercher…", "Buscar…", "搜索邮件…", "Pesquisar…", "Mail durchsuchen…", "Cerca…", "メールを検索…", "메일 검색…"]
        case .mailNoResults: return ["nothing found", "ничего не найдено", "aucun résultat", "sin resultados", "未找到", "nada encontrado", "nichts gefunden", "nessun risultato", "見つかりません", "결과 없음"]
        case .mailArchive: return ["Archive", "В архив", "Archiver", "Archivar", "归档", "Arquivar", "Archivieren", "Archivia", "アーカイブ", "보관"]
        case .mailRefresh: return ["Refresh", "Обновить", "Actualiser", "Actualizar", "刷新", "Atualizar", "Aktualisieren", "Aggiorna", "更新", "새로 고침"]
        case .mailSearch: return ["Search", "Поиск", "Rechercher", "Buscar", "搜索", "Pesquisar", "Suchen", "Cerca", "検索", "검색"]
        case .mailToField: return ["To", "Кому", "À", "Para", "收件人", "Para", "An", "A", "宛先", "받는 사람"]
        case .mailSubjectField: return ["Subject", "Тема", "Objet", "Asunto", "主题", "Assunto", "Betreff", "Oggetto", "件名", "제목"]
        case .mailNewMessage: return ["New message", "Новое письмо", "Nouveau message", "Mensaje nuevo", "新邮件", "Nova mensagem", "Neue Nachricht", "Nuovo messaggio", "新規メッセージ", "새 메시지"]
        case .mailBodyPlaceholder: return ["Message…", "Сообщение…", "Message…", "Mensaje…", "正文…", "Mensagem…", "Nachricht…", "Messaggio…", "本文…", "메시지…"]
        case .mailboxPrimary: return ["Primary", "Основные", "Principale", "Principal", "主要", "Principal", "Allgemein", "Principale", "メイン", "기본"]
        case .mailboxStarred: return ["Starred", "Помеченные", "Suivis", "Destacados", "已加星标", "Com estrela", "Markiert", "Speciali", "スター付き", "별표"]
        case .mailboxImportant: return ["Important", "Важные", "Importants", "Importantes", "重要", "Importantes", "Wichtig", "Importanti", "重要", "중요"]
        case .mailboxSent: return ["Sent", "Отправленные", "Envoyés", "Enviados", "已发送", "Enviados", "Gesendet", "Inviati", "送信済み", "보낸편지함"]
        case .mailboxSpam: return ["Spam", "Спам", "Spam", "Spam", "垃圾邮件", "Spam", "Spam", "Spam", "迷惑メール", "스팸"]
        case .asstHint: return ["Ask, or pick a question below", "Спросите или выберите вопрос ниже", "Posez une question ou choisissez-en une", "Pregunta o elige una de abajo", "直接提问，或选择下面的问题", "Pergunte ou escolha uma abaixo", "Frag etwas oder wähle unten eine Frage", "Chiedi o scegli una domanda qui sotto", "質問するか、下から選んでください", "질문하거나 아래에서 고르세요"]
        case .asstPlaceholder: return ["Ask anything…", "Спросите что-нибудь…", "Demandez…", "Pregunta lo que sea…", "随便问…", "Pergunte algo…", "Frag etwas…", "Chiedi pure…", "何でも聞いて…", "무엇이든 물어보세요…"]
        case .asstThinking: return ["Thinking…", "Думаю…", "Réflexion…", "Pensando…", "思考中…", "A pensar…", "Denke nach…", "Sto pensando…", "考え中…", "생각 중…"]
        case .asstBaseURL: return ["Base URL", "Base URL", "URL de base", "URL base", "基础 URL", "URL base", "Basis-URL", "URL di base", "ベースURL", "기본 URL"]
        case .asstModel: return ["Model", "Модель", "Modèle", "Modelo", "模型", "Modelo", "Modell", "Modello", "モデル", "모델"]
        case .asstKey: return ["API key", "API-ключ", "Clé API", "Clave API", "API 密钥", "Chave de API", "API-Schlüssel", "Chiave API", "APIキー", "API 키"]
        case .asstProviderClaude: return ["Uses your Claude subscription", "Работает по вашей подписке Claude", "Utilise votre abonnement Claude", "Usa tu suscripción de Claude", "使用你的 Claude 订阅", "Usa a sua subscrição Claude", "Nutzt dein Claude-Abo", "Usa il tuo abbonamento Claude", "Claudeのサブスクリプションを使用", "Claude 구독을 사용합니다"]
        case .asstProviderCodex: return ["Uses your ChatGPT subscription", "Работает по вашей подписке ChatGPT", "Utilise votre abonnement ChatGPT", "Usa tu suscripción de ChatGPT", "使用你的 ChatGPT 订阅", "Usa a sua subscrição ChatGPT", "Nutzt dein ChatGPT-Abo", "Usa il tuo abbonamento ChatGPT", "ChatGPTのサブスクリプションを使用", "ChatGPT 구독을 사용합니다"]
        case .asstProviderAPI: return ["Any OpenAI-compatible service, paid per use", "Любой OpenAI-совместимый сервис, оплата по расходу", "Tout service compatible OpenAI, payé à l'usage", "Cualquier servicio compatible con OpenAI, pago por uso", "任意兼容 OpenAI 的服务，按用量付费", "Qualquer serviço compatível com OpenAI, pago por uso", "Jeder OpenAI-kompatible Dienst, Abrechnung nach Verbrauch", "Qualsiasi servizio compatibile OpenAI, a consumo", "OpenAI互換のサービス、従量課金", "OpenAI 호환 서비스, 사용량 과금"]
        case .asstVoiceHint: return ["Voice mode — tap the mic, speak, and the answer is read back", "Голосовой режим — нажмите микрофон, говорите, ответ прозвучит вслух", "Mode vocal — appuyez sur le micro, parlez, la réponse est lue", "Modo voz — toca el micro, habla y la respuesta se lee en voz alta", "语音模式 — 点击麦克风说话，答案会朗读出来", "Modo de voz — toque no micro, fale e a resposta é lida", "Sprachmodus — Mikro antippen, sprechen, die Antwort wird vorgelesen", "Modalità vocale — tocca il microfono, parla, la risposta viene letta", "音声モード — マイクをタップして話すと、回答が読み上げられます", "음성 모드 — 마이크를 누르고 말하면 답변을 읽어 줍니다"]
        case .asstEmptyTitle: return ["no messages", "нет сообщений", "aucun message", "sin mensajes", "没有消息", "sem mensagens", "keine Nachrichten", "nessun messaggio", "メッセージなし", "메시지 없음"]
        case .asstPlaybookConfirm: return ["Run playbook “%@”?", "Запустить плейбук «%@»?", "Lancer le playbook « %@ » ?", "¿Iniciar el playbook «%@»?", "运行行动手册“%@”？", "Iniciar o playbook “%@”?", "Playbook „%@“ starten?", "Avviare il playbook “%@”?", "プレイブック「%@」を実行しますか？", "플레이북 “%@”을(를) 실행할까요?"]
        case .asstPlaybookRun: return ["Run", "Запустить", "Lancer", "Iniciar", "运行", "Iniciar", "Starten", "Avvia", "実行", "실행"]
        case .asstKeyHint: return ["Stored in the Keychain; leave empty for a local Ollama", "Хранится в Keychain; для локальной Ollama оставьте пустым", "Stockée dans le trousseau ; vide pour Ollama local", "Se guarda en el llavero; vacía para Ollama local", "保存在钥匙串；本地 Ollama 可留空", "Guardada nas Chaves; vazia para Ollama local", "Im Schlüsselbund gespeichert; für lokales Ollama leer lassen", "Salvata nel portachiavi; vuota per Ollama locale", "キーチェーンに保存。ローカルのOllamaは空欄でOK", "키체인에 저장. 로컬 Ollama는 비워 두세요"]
        case .asstChoose: return ["Who answers", "Кто отвечает", "Qui répond", "Quién responde", "由谁回答", "Quem responde", "Wer antwortet", "Chi risponde", "回答するのは", "누가 답할까요"]
        case .asstFound: return ["Found on this Mac", "Найден на этом Mac", "Trouvé sur ce Mac", "Encontrado en este Mac", "已在这台 Mac 上找到", "Encontrado neste Mac", "Auf diesem Mac gefunden", "Trovato su questo Mac", "このMacにあります", "이 Mac에 있습니다"]
        case .asstSignedOut: return ["Not signed in yet", "Вход ещё не выполнен", "Pas encore connecté", "Aún sin iniciar sesión", "尚未登录", "Sessão ainda não iniciada", "Noch nicht angemeldet", "Accesso non ancora eseguito", "まだサインインしていません", "아직 로그인하지 않았습니다"]
        case .asstSignIn: return ["Sign in", "Войти", "Se connecter", "Iniciar sesión", "登录", "Iniciar sessão", "Anmelden", "Accedi", "サインイン", "로그인"]
        case .asstInstallSignIn: return ["Install and sign in", "Установить и войти", "Installer et se connecter", "Instalar e iniciar sesión", "安装并登录", "Instalar e iniciar sessão", "Installieren und anmelden", "Installa e accedi", "インストールしてサインイン", "설치 후 로그인"]
        case .asstAppFound: return ["The %@ app is here. Pocket needs one more component.", "Приложение %@ найдено. Pocket нужен ещё один компонент.", "L'app %@ est là. Pocket a besoin d'un composant de plus.", "La app %@ está aquí. Pocket necesita un componente más.", "已找到 %@ 应用。Pocket 还需要一个组件。", "A app %@ está aqui. O Pocket precisa de mais um componente.", "Die %@-App ist da. Pocket braucht noch eine Komponente.", "L'app %@ c'è. A Pocket serve un altro componente.", "%@アプリがあります。Pocketにはもう1つコンポーネントが必要です。", "%@ 앱이 있습니다. Pocket에는 구성 요소가 하나 더 필요합니다."]
        case .asstMissing: return ["Not on this Mac yet", "Пока нет на этом Mac", "Pas encore sur ce Mac", "Aún no está en este Mac", "这台 Mac 上还没有", "Ainda não está neste Mac", "Noch nicht auf diesem Mac", "Non ancora su questo Mac", "このMacにはまだありません", "아직 이 Mac에 없습니다"]
        case .asstWaiting: return ["Waiting for sign-in…", "Жду входа…", "En attente de connexion…", "Esperando el inicio de sesión…", "等待登录…", "A aguardar o início de sessão…", "Warte auf Anmeldung…", "In attesa dell'accesso…", "サインインを待っています…", "로그인을 기다리는 중…"]
        case .asstWaitingSub: return ["Finish in Terminal. Pocket connects by itself.", "Закончите в Терминале. Pocket подключится сам.", "Terminez dans Terminal. Pocket se connecte tout seul.", "Termina en Terminal. Pocket se conecta solo.", "请在终端中完成。Pocket 会自动连接。", "Termine no Terminal. O Pocket liga-se sozinho.", "Schließe es im Terminal ab. Pocket verbindet sich selbst.", "Completa nel Terminale. Pocket si collega da solo.", "ターミナルで完了してください。Pocketが自動で接続します。", "터미널에서 마치면 Pocket이 알아서 연결합니다."]
        case .asstFailed: return ["Could not connect. Try again.", "Не удалось подключить. Попробуйте ещё раз.", "Connexion impossible. Réessayez.", "No se pudo conectar. Inténtalo de nuevo.", "无法连接。请重试。", "Não foi possível ligar. Tente novamente.", "Verbindung fehlgeschlagen. Versuch es noch einmal.", "Impossibile collegare. Riprova.", "接続できませんでした。もう一度お試しください。", "연결하지 못했습니다. 다시 시도하세요."]
        case .asstTimedOut: return ["No answer in time. Try again.", "Ответ не пришёл вовремя. Попробуйте ещё раз.", "Pas de réponse à temps. Réessayez.", "Sin respuesta a tiempo. Inténtalo de nuevo.", "未及时收到回答。请重试。", "Sem resposta a tempo. Tente novamente.", "Keine Antwort in der Zeit. Versuch es noch einmal.", "Nessuna risposta in tempo. Riprova.", "時間内に応答がありませんでした。もう一度お試しください。", "제때 답이 오지 않았습니다. 다시 시도하세요."]
        case .asstTerminalFailed: return ["Terminal did not open. Try again.", "Терминал не открылся. Попробуйте ещё раз.", "Terminal ne s'est pas ouvert. Réessayez.", "Terminal no se abrió. Inténtalo de nuevo.", "终端未能打开。请重试。", "O Terminal não abriu. Tente novamente.", "Terminal wurde nicht geöffnet. Versuch es noch einmal.", "Il Terminale non si è aperto. Riprova.", "ターミナルが開きませんでした。もう一度お試しください。", "터미널이 열리지 않았습니다. 다시 시도하세요."]
        case .asstManualIntro: return ["Pocket can't install this on this Mac. In Terminal:", "Pocket не может установить это на этом Mac. В Терминале:", "Pocket ne peut pas l'installer sur ce Mac. Dans Terminal :", "Pocket no puede instalarlo en este Mac. En Terminal:", "Pocket 无法在这台 Mac 上安装。请在终端中：", "O Pocket não consegue instalar isto neste Mac. No Terminal:", "Pocket kann das auf diesem Mac nicht installieren. Im Terminal:", "Pocket non può installarlo su questo Mac. Nel Terminale:", "このMacではPocketからインストールできません。ターミナルで：", "이 Mac에서는 Pocket이 설치할 수 없습니다. 터미널에서:"]
        case .asstManualNode: return ["Install Node.js from nodejs.org", "Установите Node.js с nodejs.org", "Installez Node.js depuis nodejs.org", "Instala Node.js desde nodejs.org", "从 nodejs.org 安装 Node.js", "Instale o Node.js a partir de nodejs.org", "Installiere Node.js von nodejs.org", "Installa Node.js da nodejs.org", "nodejs.org から Node.js をインストール", "nodejs.org에서 Node.js 설치"]
        case .asstManualRun: return ["Run: %@", "Выполните: %@", "Lancez : %@", "Ejecuta: %@", "运行：%@", "Execute: %@", "Führe aus: %@", "Esegui: %@", "実行：%@", "실행: %@"]
        case .asstManualDone: return ["Then open Assistant again.", "Потом снова откройте Ассистента.", "Puis rouvrez l'Assistant.", "Luego vuelve a abrir el Asistente.", "然后重新打开助手。", "Depois volte a abrir o Assistente.", "Öffne danach den Assistenten erneut.", "Poi riapri l'Assistente.", "その後、アシスタントを開き直してください。", "그런 다음 어시스턴트를 다시 여세요."]
        case .asstOwnKey: return ["Own key", "Свой ключ", "Ma clé", "Clave propia", "自己的密钥", "Chave própria", "Eigener Schlüssel", "Chiave propria", "自分のキー", "내 키"]
        case .asstSetUp: return ["Set up", "Настроить", "Configurer", "Configurar", "设置", "Configurar", "Einrichten", "Configura", "設定", "설정"]
        case .asstDisconnect: return ["Disconnect", "Отключить", "Déconnecter", "Desconectar", "断开", "Desligar", "Trennen", "Scollega", "接続解除", "연결 해제"]
        case .asstChangeProvider: return ["Change who answers", "Сменить, кто отвечает", "Changer qui répond", "Cambiar quién responde", "更换回答方", "Mudar quem responde", "Ändern, wer antwortet", "Cambia chi risponde", "回答する相手を変更", "답하는 쪽 바꾸기"]
        case .asstChatSignedOut: return ["%@ is signed out. Press its name at the top to sign in.", "%@: вход не выполнен. Нажмите на название вверху, чтобы войти.", "%@ est déconnecté. Cliquez sur son nom en haut pour vous connecter.", "%@ no tiene sesión iniciada. Pulsa su nombre arriba para entrar.", "%@ 未登录。点击顶部的名称即可登录。", "%@ sem sessão iniciada. Prima o nome no topo para entrar.", "%@ ist abgemeldet. Klick oben auf den Namen, um dich anzumelden.", "%@ non ha effettuato l'accesso. Premi il nome in alto per accedere.", "%@はサインアウトしています。上部の名前を押してサインインしてください。", "%@에 로그인되어 있지 않습니다. 위쪽 이름을 눌러 로그인하세요."]
        case .asstChatMissing: return ["%@ is no longer on this Mac. Press its name at the top.", "%@ больше нет на этом Mac. Нажмите на название вверху.", "%@ n'est plus sur ce Mac. Cliquez sur son nom en haut.", "%@ ya no está en este Mac. Pulsa su nombre arriba.", "这台 Mac 上已没有 %@。请点击顶部的名称。", "%@ já não está neste Mac. Prima o nome no topo.", "%@ ist nicht mehr auf diesem Mac. Klick oben auf den Namen.", "%@ non è più su questo Mac. Premi il nome in alto.", "%@はこのMacにもうありません。上部の名前を押してください。", "%@이(가) 이 Mac에 더 이상 없습니다. 위쪽 이름을 누르세요."]
        case .asstChatFailed: return ["No answer. Try again.", "Ответа нет. Попробуйте ещё раз.", "Pas de réponse. Réessayez.", "Sin respuesta. Inténtalo de nuevo.", "没有回答。请重试。", "Sem resposta. Tente novamente.", "Keine Antwort. Versuch es noch einmal.", "Nessuna risposta. Riprova.", "応答がありません。もう一度お試しください。", "답이 없습니다. 다시 시도하세요."]
        case .asstSuggestCalendar: return ["What's on my calendar today?", "Что у меня сегодня в календаре?", "Qu'ai-je au calendrier aujourd'hui ?", "¿Qué tengo hoy en el calendario?", "我今天的日程有什么？", "O que tenho hoje no calendário?", "Was steht heute in meinem Kalender?", "Cosa ho oggi in calendario?", "今日の予定は？", "오늘 일정이 뭐야?"]
        case .asstSuggestMail: return ["Any unread email?", "Есть непрочитанные письма?", "Des e-mails non lus ?", "¿Hay correos sin leer?", "有未读邮件吗？", "Há e-mails por ler?", "Gibt es ungelesene E-Mails?", "Ci sono email non lette?", "未読メールはある？", "안 읽은 메일 있어?"]
        case .asstSuggestTimer: return ["Set a 25-minute timer", "Поставь таймер на 25 минут", "Lance un minuteur de 25 minutes", "Pon un temporizador de 25 minutos", "设一个 25 分钟的计时器", "Define um temporizador de 25 minutos", "Stell einen Timer auf 25 Minuten", "Imposta un timer di 25 minuti", "25分のタイマーをセット", "25분 타이머 맞춰 줘"]
        case .asstSuggestPlaying: return ["What's playing?", "Что сейчас играет?", "Qu'est-ce qui joue ?", "¿Qué está sonando?", "现在在放什么？", "O que está a tocar?", "Was läuft gerade?", "Cosa sta suonando?", "今なにが流れてる？", "지금 뭐 재생 중이야?"]
        case .mailProvider: return ["Provider", "Провайдер", "Fournisseur", "Proveedor", "服务商", "Fornecedor", "Anbieter", "Provider", "プロバイダ", "제공업체"]
        case .mailAddress: return ["Email address", "Адрес почты", "Adresse e-mail", "Dirección de correo", "邮箱地址", "Endereço de e-mail", "E-Mail-Adresse", "Indirizzo e-mail", "メールアドレス", "이메일 주소"]
        case .mailPassword: return ["App password", "Пароль приложения", "Mot de passe d'application", "Contraseña de aplicación", "应用专用密码", "Palavra-passe de aplicação", "App-Passwort", "Password per le app", "アプリパスワード", "앱 암호"]
        case .mailPasswordHint: return ["Issued by your provider for mail apps (2FA required) — not your main password", "Выдаётся провайдером для почтовых программ (нужна 2FA) — не основной пароль", "Fourni par votre fournisseur pour les apps mail (2FA requise) — pas votre mot de passe principal", "Lo emite tu proveedor para apps de correo (requiere 2FA) — no es tu contraseña principal", "由服务商为邮件应用签发（需要两步验证）— 不是主密码", "Emitida pelo fornecedor para apps de e-mail (requer 2FA) — não é a palavra-passe principal", "Vom Anbieter für Mail-Apps ausgestellt (2FA nötig) — nicht das Hauptpasswort", "Rilasciata dal provider per le app di posta (serve 2FA) — non la password principale", "プロバイダがメールアプリ用に発行（2FA必須）— メインのパスワードではありません", "메일 앱용으로 제공업체가 발급 (2FA 필요) — 기본 비밀번호가 아님"]
        case .mailImapHost: return ["IMAP server", "IMAP-сервер", "Serveur IMAP", "Servidor IMAP", "IMAP 服务器", "Servidor IMAP", "IMAP-Server", "Server IMAP", "IMAPサーバ", "IMAP 서버"]
        case .mailSmtpHost: return ["SMTP server", "SMTP-сервер", "Serveur SMTP", "Servidor SMTP", "SMTP 服务器", "Servidor SMTP", "SMTP-Server", "Server SMTP", "SMTPサーバ", "SMTP 서버"]
        case .mailChecking: return ["Checking…", "Проверяю…", "Vérification…", "Comprobando…", "检查中…", "A verificar…", "Prüfe…", "Verifica…", "確認中…", "확인 중…"]
        case .mailCheckOk: return ["Connected", "Подключено", "Connecté", "Conectado", "已连接", "Ligado", "Verbunden", "Connesso", "接続済み", "연결됨"]
        case .mailRemove: return ["Remove account", "Удалить аккаунт", "Supprimer le compte", "Eliminar cuenta", "移除账户", "Remover conta", "Konto entfernen", "Rimuovi account", "アカウントを削除", "계정 제거"]
        case .mailSignedInWith: return ["Signed in with %@", "Вход через %@", "Connecté avec %@", "Sesión iniciada con %@", "已使用 %@ 登录", "Sessão iniciada com %@", "Mit %@ angemeldet", "Accesso con %@", "%@ でサインイン済み", "%@(으)로 로그인됨"]
        case .mailPasswordAccount: return ["Connected with a password", "Подключено по паролю", "Connecté avec un mot de passe", "Conectado con contraseña", "已使用密码连接", "Ligado com palavra-passe", "Mit Passwort verbunden", "Connesso con password", "パスワードで接続済み", "비밀번호로 연결됨"]
        case .mailChangeAccount: return ["Change", "Изменить", "Modifier", "Cambiar", "更改", "Alterar", "Ändern", "Modifica", "変更", "변경"]

        case .playNew: return ["+ new", "+ новый", "+ nouveau", "+ nuevo", "+ 新建", "+ novo", "+ neu", "+ nuovo", "+ 新規", "+ 새로 만들기"]
        case .playEmpty: return ["empty", "пустой", "vide", "vacío", "空", "vazio", "leer", "vuoto", "空", "비어 있음"]
        case .playApps: return ["%d apps", "%d прил.", "%d apps", "%d apps", "%d 个应用", "%d apps", "%d Apps", "%d app", "%d個のApp", "앱 %d개"]
        case .playCloseRest: return ["closes others", "закрывает прочие", "ferme le reste", "cierra el resto", "关闭其他", "fecha o resto", "schließt andere", "chiude il resto", "他を閉じる", "다른 앱 닫기"]
        case .playFocus: return ["focus", "фокус", "focus", "enfoque", "专注", "foco", "Fokus", "focus", "集中", "집중"]
        case .playDone: return ["done", "выполнен", "terminé", "hecho", "已完成", "concluído", "fertig", "fatto", "完了", "완료"]
        case .playLastRun: return ["Last run · %@", "Последний запуск · %@", "Dernier lancement · %@", "Última ejecución · %@", "上次运行 · %@", "Última execução · %@", "Zuletzt gestartet · %@", "Ultimo avvio · %@", "前回の実行 · %@", "마지막 실행 · %@"]
        case .playClosed: return ["closed %d", "закрыто %d", "fermé %d", "cerradas %d", "已关闭 %d", "fechadas %d", "geschlossen %d", "chiuse %d", "終了 %d", "닫음 %d"]
        case .playOpened: return ["opened %d", "открыто %d", "ouvert %d", "abiertas %d", "已打开 %d", "abertas %d", "geöffnet %d", "aperte %d", "起動 %d", "열림 %d"]
        case .playErrors: return ["errors %d", "ошибок %d", "erreurs %d", "errores %d", "错误 %d", "erros %d", "Fehler %d", "errori %d", "エラー %d", "오류 %d"]
        case .playStepOpenApps: return ["Open apps", "Открыть приложения", "Ouvrir des apps", "Abrir apps", "打开应用", "Abrir apps", "Apps öffnen", "Apri app", "Appを開く", "앱 열기"]
        case .playStepCloseOthers: return ["Close other apps", "Закрыть остальные приложения", "Fermer les autres apps", "Cerrar las demás apps", "关闭其他应用", "Fechar as outras apps", "Andere Apps schließen", "Chiudi le altre app", "他のAppを閉じる", "다른 앱 닫기"]
        case .playStepShortcut: return ["Run shortcut", "Запустить быструю команду", "Lancer un raccourci", "Ejecutar atajo", "运行快捷指令", "Executar atalho", "Kurzbefehl ausführen", "Esegui comando rapido", "ショートカットを実行", "단축어 실행"]
        case .playStepFocus: return ["Set Focus (via shortcut)", "Включить фокус (через команду)", "Définir Concentration (via raccourci)", "Activar Modo de concentración (vía atajo)", "设置专注模式（通过快捷指令）", "Definir Foco (via atalho)", "Fokus setzen (per Kurzbefehl)", "Imposta Full Immersion (via comando)", "集中モードを設定（ショートカット経由）", "집중 모드 설정 (단축어로)"]
        case .playStepTimer: return ["Start timer", "Запустить таймер", "Lancer le minuteur", "Iniciar temporizador", "启动计时器", "Iniciar temporizador", "Timer starten", "Avvia timer", "タイマーを開始", "타이머 시작"]
        case .playStepURLs: return ["Open links", "Открыть ссылки", "Ouvrir des liens", "Abrir enlaces", "打开链接", "Abrir links", "Links öffnen", "Apri link", "リンクを開く", "링크 열기"]
        case .playAddStep: return ["Add step", "Добавить шаг", "Ajouter une étape", "Añadir paso", "添加步骤", "Adicionar passo", "Schritt hinzufügen", "Aggiungi passaggio", "ステップを追加", "단계 추가"]
        case .playLayout: return ["Window layout", "Расположение окон", "Disposition des fenêtres", "Disposición de ventanas", "窗口布局", "Disposição das janelas", "Fensteranordnung", "Disposizione finestre", "ウインドウの配置", "창 배치"]
        case .playGrantAccess: return ["Grant access", "Дать доступ", "Autoriser l'accès", "Conceder acceso", "授予权限", "Conceder acesso", "Zugriff erlauben", "Concedi accesso", "アクセスを許可", "접근 허용"]
        case .playLayoutHint: return ["Arranging windows needs Accessibility access", "Для расстановки окон нужен доступ к Универсальному доступу", "Disposer les fenêtres requiert l'accès Accessibilité", "Ordenar ventanas requiere acceso de Accesibilidad", "排列窗口需要辅助功能权限", "Organizar janelas requer acesso de Acessibilidade", "Fensteranordnung braucht Bedienungshilfen-Zugriff", "Disporre le finestre richiede l'accesso Accessibilità", "ウインドウの配置にはアクセシビリティの許可が必要です", "창 배치에는 손쉬운 사용 접근 권한이 필요합니다"]
        case .playLayoutNone: return ["Leave as is", "Оставить как есть", "Laisser tel quel", "Dejar como está", "保持原样", "Deixar como está", "So lassen", "Lascia com'è", "そのまま", "그대로 두기"]
        case .playLayoutLeftRight: return ["Side by side", "Рядом", "Côte à côte", "Lado a lado", "并排", "Lado a lado", "Nebeneinander", "Affiancate", "左右に並べる", "나란히"]
        case .playLayoutTopBottom: return ["Top and bottom", "Сверху и снизу", "En haut et en bas", "Arriba y abajo", "上下排列", "Em cima e em baixo", "Oben und unten", "Sopra e sotto", "上下に並べる", "위아래로"]
        case .playLayoutLeftQuarters: return ["Left + quarters", "Слева + четверти", "Gauche + quarts", "Izquierda + cuartos", "左侧 + 四分之一", "Esquerda + quartos", "Links + Viertel", "Sinistra + quarti", "左 + 4分割", "왼쪽 + 4분할"]
        case .playLayoutGrid2x2: return ["2 × 2 grid", "Сетка 2 × 2", "Grille 2 × 2", "Cuadrícula 2 × 2", "2 × 2 网格", "Grelha 2 × 2", "2 × 2-Raster", "Griglia 2 × 2", "2 × 2 グリッド", "2 × 2 격자"]
        case .playLayoutFullscreen: return ["Fill the screen", "Во весь экран", "Remplir l'écran", "Llenar la pantalla", "填满屏幕", "Preencher o ecrã", "Bildschirm füllen", "Riempi lo schermo", "画面いっぱい", "화면 채우기"]
        case .playName: return ["Name", "Название", "Nom", "Nombre", "名称", "Nome", "Name", "Nome", "名前", "이름"]
        case .playIcon: return ["Icon", "Иконка", "Icône", "Icono", "图标", "Ícone", "Symbol", "Icona", "アイコン", "아이콘"]
        case .playSteps: return ["Steps", "Шаги", "Étapes", "Pasos", "步骤", "Passos", "Schritte", "Passaggi", "ステップ", "단계"]
        case .playNoSteps: return ["No steps yet — add the first one below", "Шагов пока нет — добавьте первый ниже", "Aucune étape — ajoutez la première ci-dessous", "Sin pasos aún — añade el primero abajo", "还没有步骤 — 在下方添加第一个", "Ainda sem passos — adicione o primeiro abaixo", "Noch keine Schritte — unten den ersten hinzufügen", "Nessun passaggio — aggiungi il primo qui sotto", "まだステップがありません — 下から追加", "아직 단계가 없습니다 — 아래에서 추가하세요"]
        case .playSearchApps: return ["Search all applications…", "Поиск по всем приложениям…", "Rechercher dans toutes les apps…", "Buscar en todas las apps…", "搜索所有应用…", "Procurar em todas as apps…", "Alle Apps durchsuchen…", "Cerca tra tutte le app…", "すべてのAppを検索…", "모든 앱 검색…"]
        case .playAddBundleID: return ["Add by bundle ID (e.g. com.figma.Desktop)", "Добавить по bundle ID (например, com.figma.Desktop)", "Ajouter par bundle ID (ex. com.figma.Desktop)", "Añadir por bundle ID (p. ej. com.figma.Desktop)", "按 bundle ID 添加（如 com.figma.Desktop）", "Adicionar por bundle ID (ex. com.figma.Desktop)", "Per Bundle-ID hinzufügen (z. B. com.figma.Desktop)", "Aggiungi per bundle ID (es. com.figma.Desktop)", "バンドルIDで追加（例: com.figma.Desktop）", "번들 ID로 추가 (예: com.figma.Desktop)"]
        case .playSelectedCount: return ["%d selected", "выбрано %d", "%d sélectionnée(s)", "%d seleccionadas", "已选 %d", "%d selecionadas", "%d ausgewählt", "%d selezionate", "%d個を選択", "%d개 선택됨"]
        case .playChooseShortcut: return ["Choose a shortcut…", "Выберите команду…", "Choisir un raccourci…", "Elegir un atajo…", "选择快捷指令…", "Escolher um atalho…", "Kurzbefehl wählen…", "Scegli un comando…", "ショートカットを選択…", "단축어 선택…"]
        case .playShortcutName: return ["Or type a shortcut name", "Или введите название команды", "Ou saisir un nom de raccourci", "O escribe el nombre del atajo", "或输入快捷指令名称", "Ou escreva o nome do atalho", "Oder Kurzbefehl-Namen eingeben", "O digita il nome del comando", "またはショートカット名を入力", "또는 단축어 이름 입력"]
        case .playMinutes: return ["Minutes", "Минуты", "Minutes", "Minutos", "分钟", "Minutos", "Minuten", "Minuti", "分", "분"]
        case .playURLsHint: return ["One link per line", "По одной ссылке на строку", "Un lien par ligne", "Un enlace por línea", "每行一个链接", "Um link por linha", "Ein Link pro Zeile", "Un link per riga", "1行に1リンク", "한 줄에 링크 하나"]
        case .playLinks: return ["%d links", "%d ссыл.", "%d liens", "%d enlaces", "%d 个链接", "%d links", "%d Links", "%d link", "%d件のリンク", "링크 %d개"]
        case .playAdd: return ["Add playbook…", "Добавить плейбук…", "Ajouter un playbook…", "Añadir playbook…", "添加行动手册…", "Adicionar playbook…", "Playbook hinzufügen…", "Aggiungi playbook…", "プレイブックを追加…", "플레이북 추가…"]
        case .playNoneSub: return ["Open your apps and windows in one click", "Откройте свои приложения и окна одним кликом", "Ouvrez vos apps et fenêtres en un clic", "Abre tus apps y ventanas con un clic", "一键打开你的应用和窗口", "Abra as suas apps e janelas com um clique", "Apps und Fenster mit einem Klick öffnen", "Apri app e finestre con un clic", "アプリとウインドウをワンクリックで開く", "앱과 창을 클릭 한 번으로 열기"]
        case .playNoneTitle: return ["no playbooks", "нет плейбуков", "aucun playbook", "sin playbooks", "没有行动手册", "sem playbooks", "keine Playbooks", "nessun playbook", "プレイブックなし", "플레이북 없음"]
        case .playBack: return ["Back", "Назад", "Retour", "Atrás", "返回", "Voltar", "Zurück", "Indietro", "戻る", "뒤로"]

        case .sysMemory: return ["Memory", "Память", "Mémoire", "Memoria", "内存", "Memória", "Speicher", "Memoria", "メモリ", "메모리"]
        case .sysNetwork: return ["Network", "Сеть", "Réseau", "Red", "网络", "Rede", "Netzwerk", "Rete", "ネットワーク", "네트워크"]
        case .sysBattery: return ["Battery", "Батарея", "Batterie", "Batería", "电池", "Bateria", "Batterie", "Batteria", "バッテリー", "배터리"]
        case .sysCharging: return ["charging", "заряжается", "en charge", "cargando", "充电中", "a carregar", "lädt", "in carica", "充電中", "충전 중"]
        case .sysVolume: return ["Volume", "Громкость", "Volume", "Volumen", "音量", "Volume", "Lautstärke", "Volume", "音量", "음량"]
        case .sysNow: return ["Now", "Сейчас", "Maintenant", "Ahora", "当前", "Agora", "Jetzt", "Ora", "現在", "지금"]
        case .sysLiveNote: return ["Measured only while this tab is open", "Замеры идут, только пока вкладка открыта", "Mesuré seulement quand cet onglet est ouvert", "Solo se mide con esta pestaña abierta", "仅在此标签页打开时测量", "Medido só com este separador aberto", "Nur gemessen, solange dieser Tab offen ist", "Misurato solo con questa scheda aperta", "このタブを開いている間だけ計測", "이 탭이 열려 있을 때만 측정"]
        case .sysAverage: return ["Average", "Среднее", "Moyenne", "Media", "平均", "Média", "Mittel", "Media", "平均", "평균"]
        case .sysPeak: return ["Peak", "Пик", "Pic", "Pico", "峰值", "Pico", "Spitze", "Picco", "ピーク", "최고"]
        case .sysLowest: return ["Lowest", "Минимум", "Minimum", "Mínimo", "最低", "Mínimo", "Minimum", "Minimo", "最低", "최저"]
        case .sysLastMinutes: return ["Last 2 min", "За 2 минуты", "2 dernières min", "Últimos 2 min", "最近 2 分钟", "Últimos 2 min", "Letzte 2 Min.", "Ultimi 2 min", "直近 2 分", "최근 2분"]
        case .sysDownload: return ["Download", "Загрузка", "Réception", "Descarga", "下载", "Download", "Empfang", "Download", "ダウンロード", "다운로드"]
        case .sysUpload: return ["Upload", "Отдача", "Envoi", "Subida", "上传", "Upload", "Senden", "Upload", "アップロード", "업로드"]
        case .sysMetricsSection: return ["Metrics", "Метрики", "Métriques", "Métricas", "指标", "Métricas", "Metriken", "Metriche", "メトリクス", "지표"]
        case .sysProcessesSection: return ["Top processes", "Самые активные процессы", "Processus les plus actifs", "Procesos más activos", "占用最高的进程", "Processos mais ativos", "Aktivste Prozesse", "Processi più attivi", "負荷の高いプロセス", "부하가 큰 프로세스"]
        case .sysProcessesLoading: return ["Reading processes…", "Читаем процессы…", "Lecture des processus…", "Leyendo procesos…", "正在读取进程…", "A ler processos…", "Prozesse werden gelesen…", "Lettura dei processi…", "プロセスを読み込み中…", "프로세스 읽는 중…"]

        case .setCheckUpdates: return ["Check for Updates", "Проверить обновления", "Rechercher des mises à jour", "Buscar actualizaciones", "检查更新", "Buscar atualizações", "Nach Updates suchen", "Verifica aggiornamenti", "アップデートを確認", "업데이트 확인"]
        case .setTitle: return ["Settings", "Настройки", "Réglages", "Ajustes", "设置", "Ajustes", "Einstellungen", "Impostazioni", "設定", "설정"]
        case .setGeneral: return ["General", "Общие", "Général", "General", "通用", "Geral", "Allgemein", "Generali", "一般", "일반"]
        case .setAppearance: return ["Appearance", "Вид", "Apparence", "Apariencia", "外观", "Aparência", "Aussehen", "Aspetto", "外観", "모양"]
        case .setModules: return ["Modules", "Модули", "Modules", "Módulos", "模块", "Módulos", "Module", "Moduli", "モジュール", "모듈"]
        case .setHotkeys: return ["Hotkeys", "Хоткеи", "Raccourcis", "Atajos", "快捷键", "Atalhos", "Kurzbefehle", "Scorciatoie", "ショートカット", "단축키"]
        case .setBehavior: return ["Behavior", "Поведение", "Comportement", "Comportamiento", "行为", "Comportamento", "Verhalten", "Comportamento", "動作", "동작"]
        case .setLaunch: return ["Launch at login", "Запускать при входе", "Lancer à l'ouverture de session", "Abrir al iniciar sesión", "登录时启动", "Abrir ao iniciar sessão", "Beim Anmelden starten", "Avvia all'accesso", "ログイン時に起動", "로그인 시 실행"]
        case .setLaunchSub: return ["Menu-bar agent, no Dock icon", "Агент меню-бара, без иконки в доке", "Agent de barre de menus, sans icône Dock", "Agente de barra de menús, sin icono en el Dock", "菜单栏代理，无 Dock 图标", "Agente da barra de menus, sem ícone na Dock", "Menüleisten-Agent, ohne Dock-Symbol", "Agente della barra dei menu, senza icona nel Dock", "メニューバー常駐、Dockアイコンなし", "메뉴 막대 에이전트, Dock 아이콘 없음"]
        case .setLanguage: return ["Language", "Язык", "Langue", "Idioma", "语言", "Idioma", "Sprache", "Lingua", "言語", "언어"]
        case .setLanguageSub: return ["Translates the widget and settings", "Переводит виджет и настройки", "Traduit le widget et les réglages", "Traduce el widget y los ajustes", "翻译小组件和设置", "Traduz o widget e os ajustes", "Übersetzt Widget und Einstellungen", "Traduce widget e impostazioni", "ウィジェットと設定を翻訳", "위젯과 설정을 번역"]
        case .setWidgetMaterial: return ["Widget material", "Материал виджета", "Matériau du widget", "Material del widget", "小组件材质", "Material do widget", "Widget-Material", "Materiale del widget", "ウィジェットの素材", "위젯 재질"]
        case .setWidgetMaterialSub: return ["Glass of the strip and its panels", "Стекло рейки и её панелей", "Verre de la barre et de ses panneaux", "Vidrio de la barra y sus paneles", "工具条及其面板的玻璃", "Vidro da barra e dos seus painéis", "Glas der Leiste und ihrer Panels", "Vetro della barra e dei suoi pannelli", "ストリップとパネルのガラス", "스트립과 패널의 유리"]
        case .setLight: return ["Light", "Светлый", "Clair", "Claro", "浅色", "Claro", "Hell", "Chiaro", "ライト", "라이트"]
        case .setDark: return ["Dark", "Тёмный", "Sombre", "Oscuro", "深色", "Escuro", "Dunkel", "Scuro", "ダーク", "다크"]
        case .setAuto: return ["Auto", "Авто", "Auto", "Auto", "自动", "Auto", "Auto", "Auto", "自動", "자동"]
        case .setModulesHint: return ["Everything is replaceable — the first six just ship enabled. Drag to reorder; the last enabled module cannot be turned off.", "Всё заменяемо — первые шесть просто включены из коробки. Порядок — перетаскиванием; последний включённый модуль выключить нельзя.", "Tout est remplaçable — les six premiers sont juste activés par défaut. Glissez pour réordonner ; le dernier module actif ne peut pas être désactivé.", "Todo es reemplazable — los seis primeros vienen activados. Arrastra para reordenar; el último módulo activo no se puede apagar.", "一切皆可替换 — 前六个只是默认启用。拖动排序；最后一个启用的模块无法关闭。", "Tudo é substituível — os seis primeiros vêm ativados. Arraste para reordenar; o último módulo ativo não pode ser desligado.", "Alles ist ersetzbar — die ersten sechs sind nur ab Werk aktiv. Ziehen zum Sortieren; das letzte aktive Modul lässt sich nicht abschalten.", "Tutto è sostituibile — i primi sei sono solo attivi di default. Trascina per riordinare; l'ultimo modulo attivo non si può spegnere.", "すべて入れ替え可能 — 最初の6つは初期状態で有効なだけです。ドラッグで並び替え。最後の有効モジュールはオフにできません。", "모두 교체 가능 — 처음 여섯 개는 기본 활성화일 뿐입니다. 드래그로 순서 변경, 마지막 활성 모듈은 끌 수 없습니다."]
        case .setDefaultTag: return ["default", "по умолчанию", "par défaut", "predeterminado", "默认", "padrão", "Standard", "predefinito", "デフォルト", "기본"]
        case .setOpenSettings: return ["Open settings", "Открыть настройки", "Ouvrir les réglages", "Abrir ajustes", "打开设置", "Abrir ajustes", "Einstellungen öffnen", "Apri impostazioni", "設定を開く", "설정 열기"]
        case .setOutsideClick: return ["Close panel on outside click", "Закрывать панель по клику вне виджета", "Fermer le panneau en cliquant à l'extérieur", "Cerrar el panel al hacer clic fuera", "点击外部时关闭面板", "Fechar o painel ao clicar fora", "Panel bei Klick außerhalb schließen", "Chiudi il pannello cliccando fuori", "外側をクリックでパネルを閉じる", "밖을 클릭하면 패널 닫기"]
        case .setOutsideClickSub: return ["Or when the cursor leaves it. Off = the panel stays pinned. ⌃⌥P toggles this anywhere.", "Или когда курсор уходит с него. Выкл = панель закреплена. ⌃⌥P переключает откуда угодно.", "Ou quand le curseur le quitte. Désactivé = panneau épinglé. ⌃⌥P bascule partout.", "O cuando el cursor sale de él. Desactivado = panel fijado. ⌃⌥P lo alterna en cualquier lugar.", "或光标离开时。关闭 = 面板固定。⌃⌥P 随处切换。", "Ou quando o cursor sai dele. Desligado = painel fixado. ⌃⌥P alterna em qualquer lugar.", "Oder wenn der Zeiger es verlässt. Aus = Panel bleibt angeheftet. ⌃⌥P schaltet überall um.", "O quando il cursore lo lascia. Off = pannello fissato. ⌃⌥P lo commuta ovunque.", "またはカーソルが離れたとき。オフ = パネルを固定。⌃⌥P でどこでも切替。", "또는 커서가 벗어나면. 끄면 패널 고정. ⌃⌥P로 어디서든 전환."]
        case .setHideWidget: return ["Hide / show the widget", "Скрыть / показать виджет", "Masquer / afficher le widget", "Ocultar / mostrar el widget", "隐藏 / 显示小组件", "Ocultar / mostrar o widget", "Widget aus- / einblenden", "Nascondi / mostra il widget", "ウィジェットを隠す / 表示", "위젯 숨기기 / 표시"]
        case .setHideWidgetSub: return ["Collapses the strip into a small square when it is in the way", "Сворачивает рейку в маленький квадрат, когда она мешает", "Réduit la barre en petit carré quand elle gêne", "Colapsa la barra en un cuadrito cuando estorba", "碍事时把工具条折叠成小方块", "Recolhe a barra num quadradinho quando atrapalha", "Faltet die Leiste zu einem kleinen Quadrat, wenn sie stört", "Riduce la barra a un quadratino quando è d'intralcio", "邪魔なときにストリップを小さな四角に畳みます", "방해될 때 스트립을 작은 사각형으로 접기"]
        case .setModeToggle: return ["Open / close Settings", "Открыть / закрыть настройки", "Ouvrir / fermer les réglages", "Abrir / cerrar ajustes", "打开 / 关闭设置", "Abrir / fechar ajustes", "Einstellungen öffnen / schließen", "Apri / chiudi impostazioni", "設定を開く / 閉じる", "설정 열기 / 닫기"]
        case .setModeToggleSub: return ["Opens Settings in the widget, even when it is minimized", "Открывает настройки в виджете, даже свёрнутом", "Ouvre les réglages dans le widget, même réduit", "Abre los ajustes en el widget, aunque esté minimizado", "在小组件中打开设置，即使已最小化", "Abre os ajustes no widget, mesmo minimizado", "Öffnet die Einstellungen im Widget, auch wenn es minimiert ist", "Apre le impostazioni nel widget, anche se ridotto", "最小化中でもウィジェットで設定を開きます", "최소화된 상태에서도 위젯에서 설정을 엽니다"]
        case .setPinPanel: return ["Pin the panel", "Закрепить панель", "Épingler le panneau", "Fijar el panel", "固定面板", "Fixar o painel", "Panel anheften", "Fissa il pannello", "パネルを固定", "패널 고정"]
        case .setPinPanelSub: return ["Toggles \"close on outside click\"", "Переключает «закрывать по клику вне виджета»", "Bascule « fermer au clic extérieur »", "Alterna «cerrar al hacer clic fuera»", "切换「点击外部关闭」", "Alterna «fechar ao clicar fora»", "Schaltet \"bei Klick außerhalb schließen\" um", "Commuta «chiudi al clic esterno»", "「外側クリックで閉じる」を切替", "\"밖 클릭 시 닫기\" 전환"]
        case .setDemoSection: return ["Demo", "Демо", "Démo", "Demo", "演示", "Demo", "Demo", "Demo", "デモ", "데모"]
        case .setDemo: return ["Demo mode", "Демо-режим", "Mode démo", "Modo demo", "演示模式", "Modo demo", "Demo-Modus", "Modalità demo", "デモモード", "데모 모드"]
        case .setDemoSub: return ["Sample data in every module for screenshots and videos. Nothing is saved; off again on restart.", "Пример данных во всех модулях для скриншотов и видео. Ничего не сохраняется; после перезапуска выключен.", "Données d'exemple dans chaque module pour captures et vidéos. Rien n'est enregistré ; désactivé au redémarrage.", "Datos de ejemplo en cada módulo para capturas y vídeos. No se guarda nada; se apaga al reiniciar.", "每个模块显示示例数据，用于截图和视频。不保存任何内容；重启后关闭。", "Dados de exemplo em cada módulo para capturas e vídeos. Nada é guardado; desliga ao reiniciar.", "Beispieldaten in jedem Modul für Screenshots und Videos. Nichts wird gespeichert; nach Neustart wieder aus.", "Dati di esempio in ogni modulo per screenshot e video. Nulla viene salvato; disattivo al riavvio.", "スクリーンショットや動画用にすべてのモジュールへサンプルデータを表示。何も保存されず、再起動でオフ。", "스크린샷과 영상용으로 모든 모듈에 샘플 데이터를 표시. 아무것도 저장되지 않으며 재시작 시 꺼짐."]
        case .setDemoEvents: return ["Sample events", "Примеры событий", "Événements d'exemple", "Eventos de ejemplo", "示例事件", "Eventos de exemplo", "Beispiel-Ereignisse", "Eventi di esempio", "サンプルイベント", "샘플 이벤트"]
        case .setDemoEventsSub: return ["Closes the settings and shows a sample event beside the strip", "Закрывает настройки и показывает пример события у рейки", "Ferme les réglages et affiche un événement d'exemple près de la barre", "Cierra los ajustes y muestra un evento de ejemplo junto a la barra", "关闭设置并在工具条旁显示示例事件", "Fecha os ajustes e mostra um evento de exemplo junto à barra", "Schließt die Einstellungen und zeigt ein Beispiel-Ereignis neben der Leiste", "Chiude le impostazioni e mostra un evento di esempio accanto alla barra", "設定を閉じてストリップの横にサンプルイベントを表示", "설정을 닫고 스트립 옆에 샘플 이벤트를 표시"]
        case .hkBuiltIn: return ["Built in", "Встроенные", "Intégrés", "Integrados", "内置", "Integrados", "Eingebaut", "Integrate", "組み込み", "기본 제공"]
        case .hkGlobal: return ["Global shortcuts", "Глобальные сочетания", "Raccourcis globaux", "Atajos globales", "全局快捷键", "Atalhos globais", "Globale Kurzbefehle", "Scorciatoie globali", "グローバルショートカット", "전역 단축키"]
        case .hkRecord: return ["Type shortcut…", "Нажмите сочетание…", "Tapez le raccourci…", "Pulsa el atajo…", "按下快捷键…", "Prima o atalho…", "Kurzbefehl drücken…", "Premi la scorciatoia…", "ショートカットを入力…", "단축키 입력…"]
        case .hkReset: return ["Reset to default", "Вернуть по умолчанию", "Rétablir par défaut", "Restablecer", "恢复默认", "Repor predefinição", "Zurücksetzen", "Ripristina predefinita", "デフォルトに戻す", "기본값으로 재설정"]
        case .hkNeedsModifier: return ["Add ⌃, ⌥ or ⌘", "Добавьте ⌃, ⌥ или ⌘", "Ajoutez ⌃, ⌥ ou ⌘", "Añade ⌃, ⌥ o ⌘", "需加上 ⌃、⌥ 或 ⌘", "Adicione ⌃, ⌥ ou ⌘", "⌃, ⌥ oder ⌘ dazunehmen", "Aggiungi ⌃, ⌥ o ⌘", "⌃・⌥・⌘ のいずれかを含めて", "⌃, ⌥ 또는 ⌘를 함께"]
        case .hkTaken: return ["Taken: %@", "Уже занято: %@", "Déjà pris : %@", "Ya en uso: %@", "已被占用：%@", "Já em uso: %@", "Schon belegt: %@", "Già in uso: %@", "使用中：%@", "이미 사용 중: %@"]
        case .hkRefused: return ["macOS won't allow this one", "macOS не даёт это сочетание", "macOS refuse ce raccourci", "macOS no permite este atajo", "macOS 不允许此快捷键", "O macOS não permite este atalho", "macOS lässt das nicht zu", "macOS non lo consente", "macOSで使用できません", "macOS에서 허용하지 않음"]
        case .hkHint: return ["Click a shortcut to change it. Esc cancels.", "Нажмите на сочетание, чтобы изменить его. Esc — отмена.", "Cliquez sur un raccourci pour le modifier. Échap annule.", "Haz clic en un atajo para cambiarlo. Esc cancela.", "点击快捷键即可修改，按 Esc 取消。", "Clique num atalho para o alterar. Esc cancela.", "Klicke auf einen Kurzbefehl, um ihn zu ändern. Esc bricht ab.", "Fai clic su una scorciatoia per cambiarla. Esc annulla.", "ショートカットをクリックして変更。Escでキャンセル。", "단축키를 클릭해 변경하세요. Esc로 취소."]
        case .keysSearch: return ["Search shortcuts", "Поиск по шорткатам", "Rechercher un raccourci", "Buscar atajos", "搜索快捷键", "Procurar atalhos", "Kürzel suchen", "Cerca scorciatoie", "ショートカットを検索", "단축키 검색"]
        case .keysPinned: return ["Pinned", "Закреплённые", "Épinglés", "Fijados", "已固定", "Fixados", "Angeheftet", "Fissate", "ピン留め", "고정됨"]
        case .keysMine: return ["My shortcuts", "Мои шорткаты", "Mes raccourcis", "Mis atajos", "我的快捷键", "Os meus atalhos", "Meine Kürzel", "Le mie scorciatoie", "マイショートカット", "내 단축키"]
        case .keysCount: return ["%d shortcuts", "Шорткатов: %d", "%d raccourcis", "%d atajos", "%d 个快捷键", "%d atalhos", "%d Kürzel", "%d scorciatoie", "ショートカット %d 件", "단축키 %d개"]
        case .keysReading: return ["Reading menus…", "Читаю меню…", "Lecture des menus…", "Leyendo menús…", "正在读取菜单…", "A ler os menus…", "Menüs werden gelesen…", "Lettura dei menu…", "メニューを読み込み中…", "메뉴 읽는 중…"]
        case .keysAccessSub: return ["Allow Accessibility so the widget can read this app's menus.", "Разрешите Универсальный доступ, чтобы виджет мог читать меню приложения.", "Autorisez l'Accessibilité pour que le widget lise les menus de l'app.", "Permite Accesibilidad para que el widget lea los menús de la app.", "允许辅助功能，小组件才能读取此应用的菜单。", "Permita a Acessibilidade para o widget ler os menus da app.", "Erlaube Bedienungshilfen, damit das Widget die Menüs der App lesen kann.", "Consenti Accessibilità perché il widget legga i menu dell'app.", "ウィジェットがアプリのメニューを読めるよう、アクセシビリティを許可してください。", "위젯이 앱 메뉴를 읽을 수 있도록 손쉬운 사용을 허용하세요."]
        case .keysNoApp: return ["no app yet", "пока нет приложения", "aucune app", "aún no hay app", "暂无应用", "ainda sem app", "noch keine App", "nessuna app", "アプリがありません", "앱 없음"]
        case .keysNoAppSub: return ["Switch to any app to see its shortcuts", "Переключитесь на любое приложение, и здесь появятся его шорткаты", "Passez à une app pour voir ses raccourcis", "Cambia a cualquier app para ver sus atajos", "切换到任意应用即可查看它的快捷键", "Mude para qualquer app para ver os atalhos", "Wechsle zu einer App, um ihre Kürzel zu sehen", "Passa a un'app per vederne le scorciatoie", "アプリに切り替えるとショートカットが表示されます", "앱으로 전환하면 단축키가 표시됩니다"]
        case .keysNone: return ["no shortcuts found", "шорткатов не нашлось", "aucun raccourci", "no hay atajos", "未找到快捷键", "nenhum atalho", "keine Kürzel gefunden", "nessuna scorciatoia", "ショートカットが見つかりません", "단축키 없음"]
        case .keysNoneSub: return ["This app's menus have no shortcuts", "В меню этого приложения нет шорткатов", "Les menus de cette app n'ont pas de raccourcis", "Los menús de esta app no tienen atajos", "此应用的菜单中没有快捷键", "Os menus desta app não têm atalhos", "Die Menüs dieser App haben keine Kürzel", "I menu di questa app non hanno scorciatoie", "このアプリのメニューにはショートカットがありません", "이 앱의 메뉴에는 단축키가 없습니다"]
        case .keysNotRunning: return ["Open the app to read its menus.", "Откройте приложение, чтобы прочитать его меню.", "Ouvrez l'app pour lire ses menus.", "Abre la app para leer sus menús.", "打开应用以读取它的菜单。", "Abra a app para ler os menus.", "Öffne die App, um ihre Menüs zu lesen.", "Apri l'app per leggerne i menu.", "メニューを読むにはアプリを開いてください。", "메뉴를 읽으려면 앱을 여세요."]
        case .keysAddOwn: return ["Add your own", "Добавить свой", "Ajouter le vôtre", "Añadir el tuyo", "添加自己的", "Adicionar o seu", "Eigenes hinzufügen", "Aggiungi il tuo", "自分で追加", "직접 추가"]
        case .keysNew: return ["New shortcut", "Новый шорткат", "Nouveau raccourci", "Nuevo atajo", "新建快捷键", "Novo atalho", "Neues Kürzel", "Nuova scorciatoia", "新規ショートカット", "새 단축키"]
        case .keysKeys: return ["Keys", "Клавиши", "Touches", "Teclas", "按键", "Teclas", "Tasten", "Tasti", "キー", "키"]
        case .keysName: return ["Name", "Название", "Nom", "Nombre", "名称", "Nome", "Name", "Nome", "名前", "이름"]
        case .keysTags: return ["Tags", "Теги", "Tags", "Etiquetas", "标签", "Etiquetas", "Tags", "Tag", "タグ", "태그"]
        case .keysTagsHint: return ["crop, trim…", "обрезка, crop…", "recadrer, crop…", "recortar, crop…", "裁剪, crop…", "cortar, crop…", "zuschneiden, crop…", "ritaglia, crop…", "トリミング, crop…", "자르기, crop…"]
        case .keysEditTags: return ["Tags…", "Теги…", "Tags…", "Etiquetas…", "标签…", "Etiquetas…", "Tags…", "Tag…", "タグ…", "태그…"]
        case .keysPin: return ["Pin", "Закрепить", "Épingler", "Fijar", "固定", "Fixar", "Anheften", "Fissa", "ピン留め", "고정"]
        case .keysUnpin: return ["Unpin", "Открепить", "Désépingler", "Quitar fijación", "取消固定", "Desafixar", "Lösen", "Sblocca", "ピン留めを外す", "고정 해제"]
        case .keysHoldApp: return ["Keep showing this app", "Держать это приложение", "Garder cette app", "Mantener esta app", "固定显示此应用", "Manter esta app", "Diese App behalten", "Mantieni questa app", "このアプリを表示し続ける", "이 앱 계속 표시"]
        case .keysFollowApp: return ["Follow the active app", "Следовать за активным приложением", "Suivre l'app active", "Seguir la app activa", "跟随当前应用", "Seguir a app ativa", "Der aktiven App folgen", "Segui l'app attiva", "アクティブなアプリに合わせる", "활성 앱 따라가기"]
        case .keysRefresh: return ["Read menus again", "Перечитать меню", "Relire les menus", "Volver a leer los menús", "重新读取菜单", "Ler os menus de novo", "Menüs neu lesen", "Rileggi i menu", "メニューを再読み込み", "메뉴 다시 읽기"]
        case .keysImport: return ["Import key preset…", "Импортировать пресет клавиш…", "Importer un préréglage de touches…", "Importar preajuste de teclas…", "导入按键预设…", "Importar predefinição de teclas…", "Tastaturvorgabe importieren…", "Importa preset tasti…", "キープリセットを読み込む…", "키 프리셋 가져오기…"]
        case .keysUseBuiltIn: return ["Use the built-in set", "Вернуть стандартный набор", "Revenir au jeu intégré", "Usar el conjunto integrado", "使用内置组合", "Usar o conjunto integrado", "Eingebauten Satz verwenden", "Usa il set integrato", "内蔵セットに戻す", "기본 세트 사용"]
        case .keysImportFailed: return ["This file isn't the app's key preset", "Это не пресет клавиш этого приложения", "Ce fichier n'est pas un préréglage de touches de l'app", "Este archivo no es un preajuste de teclas de la app", "此文件不是该应用的按键预设", "Este ficheiro não é uma predefinição de teclas da app", "Diese Datei ist keine Tastaturvorgabe der App", "Questo file non è un preset tasti dell'app", "このファイルはアプリのキープリセットではありません", "이 파일은 앱의 키 프리셋이 아닙니다"]
        case .keysFromFile: return ["from file", "из файла", "depuis un fichier", "desde archivo", "来自文件", "do ficheiro", "aus Datei", "da file", "ファイルから", "파일에서"]
        case .keysBuiltInSet: return ["built-in set", "стандартный набор", "jeu intégré", "conjunto integrado", "内置组合", "conjunto integrado", "eingebauter Satz", "set integrato", "内蔵セット", "기본 세트"]
        case .setGeneralSub: return ["Language, startup and everyday behavior.", "Язык, запуск и повседневное поведение.", "Langue, démarrage et comportement au quotidien.", "Idioma, inicio y comportamiento diario.", "语言、启动与日常行为。", "Idioma, arranque e comportamento do dia a dia.", "Sprache, Start und Verhalten im Alltag.", "Lingua, avvio e comportamento quotidiano.", "言語、起動、ふだんの動作。", "언어, 시작, 일상적인 동작."]
        case .setAppearanceSub: return ["Materials and how the panels look.", "Материалы и вид панелей.", "Matériaux et apparence des panneaux.", "Materiales y aspecto de los paneles.", "材质与面板外观。", "Materiais e aspeto dos painéis.", "Materialien und Aussehen der Panels.", "Materiali e aspetto dei pannelli.", "素材とパネルの見た目。", "재질과 패널 모양."]
        case .setModulesSub: return ["What the widget shows, and in what order.", "Что показывает виджет и в каком порядке.", "Ce que le widget affiche, et dans quel ordre.", "Qué muestra el widget y en qué orden.", "小组件显示哪些模块及其顺序。", "O que o widget mostra e por que ordem.", "Was das Widget zeigt und in welcher Reihenfolge.", "Cosa mostra il widget e in quale ordine.", "ウィジェットに何をどの順で表示するか。", "위젯에 무엇을 어떤 순서로 보여줄지."]
        case .setAccountsSub: return ["Mail, chats and the assistant's provider.", "Почта, чаты и провайдер ассистента.", "Le courrier, les discussions et le fournisseur de l'assistant.", "El correo, los chats y el proveedor del asistente.", "邮件、聊天与助手的服务商。", "O e-mail, as conversas e o fornecedor do assistente.", "Mail, Chats und der Anbieter des Assistenten.", "La posta, le chat e il provider dell'assistente.", "メール、チャット、アシスタントのプロバイダ。", "메일, 채팅, 어시스턴트 제공자."]
        case .setPlaybooksSub: return ["One-button routines for the start of work.", "Сценарии в одну кнопку для начала работы.", "Des routines en un bouton pour se mettre au travail.", "Rutinas de un botón para empezar a trabajar.", "一键开始工作的流程。", "Rotinas de um botão para começar a trabalhar.", "Abläufe auf Knopfdruck für den Arbeitsbeginn.", "Routine a un pulsante per iniziare a lavorare.", "ボタンひとつで仕事を始めるルーティン。", "버튼 하나로 일을 시작하는 루틴."]
        case .setHotkeysSub: return ["Shortcuts that work from any app.", "Сочетания, которые работают из любого приложения.", "Des raccourcis qui marchent depuis n'importe quelle app.", "Atajos que funcionan desde cualquier app.", "在任何应用中都能用的快捷键。", "Atalhos que funcionam a partir de qualquer app.", "Kurzbefehle, die in jeder App funktionieren.", "Scorciatoie che funzionano da qualsiasi app.", "どのAppからでも使えるショートカット。", "어떤 앱에서든 작동하는 단축키."]
        case .setSenderPictures: return ["Sender pictures", "Фото отправителей", "Photos des expéditeurs", "Fotos de remitentes", "发件人头像", "Fotos dos remetentes", "Absenderbilder", "Foto dei mittenti", "差出人の写真", "보낸 사람 사진"]
        case .setSenderPicturesSub: return ["Loaded from Gravatar, which receives a hash of each sender's address", "Загружаются из Gravatar: он получает хеш адреса каждого отправителя", "Chargées depuis Gravatar, qui reçoit un hachage de l'adresse de chaque expéditeur", "Se cargan desde Gravatar, que recibe un hash de la dirección de cada remitente", "从 Gravatar 加载，它会收到每个发件人地址的哈希值", "Carregadas do Gravatar, que recebe um hash do endereço de cada remetente", "Von Gravatar geladen, das einen Hash jeder Absenderadresse erhält", "Caricate da Gravatar, che riceve un hash dell'indirizzo di ogni mittente", "Gravatarから読み込みます。差出人アドレスのハッシュが送信されます", "Gravatar에서 불러오며, 보낸 사람 주소의 해시가 전송됩니다"]
        case .obTour: return ["Welcome tour", "Знакомство", "Visite guidée", "Recorrido", "新手导览", "Tour guiado", "Willkommenstour", "Tour guidato", "ようこそツアー", "둘러보기"]
        case .obTourSub: return ["A one-minute look at the main modules", "Минутный обзор главных модулей", "Un aperçu d'une minute des modules principaux", "Un minuto por los módulos principales", "一分钟了解主要模块", "Um minuto pelos módulos principais", "Die wichtigsten Module in einer Minute", "Un minuto tra i moduli principali", "主なモジュールを1分で紹介", "주요 모듈을 1분 만에 살펴보기"]
        case .obShow: return ["Show", "Показать", "Afficher", "Mostrar", "显示", "Mostrar", "Zeigen", "Mostra", "表示", "보기"]
        case .obShowAtLaunch: return ["Show at launch", "Показывать при запуске", "Afficher au lancement", "Mostrar al iniciar", "启动时显示", "Mostrar ao iniciar", "Beim Start zeigen", "Mostra all'avvio", "起動時に表示", "시작할 때 표시"]
        case .obShowAtLaunchSub: return ["The tour opens every time the app starts", "Знакомство открывается при каждом запуске", "La visite s'ouvre à chaque lancement", "El recorrido se abre en cada inicio", "每次启动应用时打开导览", "O tour abre sempre que a app inicia", "Die Tour öffnet sich bei jedem Start", "Il tour si apre a ogni avvio", "アプリを起動するたびにツアーを開きます", "앱을 시작할 때마다 둘러보기가 열립니다"]
        case .obNext: return ["Next", "Дальше", "Suivant", "Siguiente", "下一步", "Seguinte", "Weiter", "Avanti", "次へ", "다음"]
        case .obBack: return ["Back", "Назад", "Retour", "Atrás", "上一步", "Voltar", "Zurück", "Indietro", "戻る", "이전"]
        case .obStart: return ["Get started", "Начать", "Commencer", "Empezar", "开始使用", "Começar", "Los geht's", "Inizia", "はじめる", "시작하기"]
        case .obConnect: return ["Connect", "Подключить", "Connecter", "Conectar", "连接", "Ligar", "Verbinden", "Collega", "接続", "연결"]
        case .obAllowAccess: return ["Allow access", "Разрешить доступ", "Autoriser l'accès", "Permitir acceso", "允许访问", "Permitir acesso", "Zugriff erlauben", "Consenti accesso", "アクセスを許可", "접근 허용"]
        case .obAccessGranted: return ["Access granted", "Доступ есть", "Accès autorisé", "Acceso concedido", "已获得访问权限", "Acesso concedido", "Zugriff erlaubt", "Accesso consentito", "アクセス許可済み", "접근 허용됨"]
        case .obOpenPrivacy: return ["Open Privacy settings", "Открыть настройки приватности", "Ouvrir Confidentialité", "Abrir Privacidad", "打开隐私设置", "Abrir Privacidade", "Datenschutz öffnen", "Apri Privacy", "プライバシー設定を開く", "개인정보 보호 설정 열기"]
        case .obSaved: return ["saved", "сохранено", "enregistré", "guardado", "已保存", "guardado", "gespeichert", "salvato", "保存済み", "저장됨"]
        case .obWelcomeKicker: return ["Welcome", "Привет", "Bienvenue", "Bienvenido", "欢迎", "Bem-vindo", "Willkommen", "Benvenuto", "ようこそ", "환영합니다"]
        case .obReadyKicker: return ["Ready", "Готово", "Prêt", "Listo", "就绪", "Pronto", "Bereit", "Pronto", "準備完了", "준비 완료"]
        case .obCalendarTitle: return ["The day at a glance", "День как на ладони", "La journée en un coup d'œil", "El día de un vistazo", "一眼看清今天", "O dia num relance", "Der Tag auf einen Blick", "La giornata a colpo d'occhio", "一日をひと目で", "하루를 한눈에"]
        case .obMailTitle: return ["Mail without switching", "Почта без переключений", "Le courrier sans changer d'app", "Correo sin cambiar de app", "无需切换的邮件", "E-mail sem trocar de app", "Mail ohne App-Wechsel", "Posta senza cambiare app", "切り替えなしでメール", "앱 전환 없는 메일"]
        case .obPlaybooksTitle: return ["One button to start", "Одна кнопка — и за работу", "Un bouton pour démarrer", "Un botón para empezar", "一键开工", "Um botão para começar", "Ein Knopf zum Loslegen", "Un pulsante per iniziare", "ボタンひとつで始める", "버튼 하나로 시작"]
        case .obNotesTitle: return ["Thoughts in plain files", "Мысли в простых файлах", "Des idées en fichiers simples", "Ideas en archivos simples", "想法存为普通文件", "Ideias em ficheiros simples", "Gedanken als einfache Dateien", "Idee in semplici file", "考えをシンプルなファイルに", "생각을 평범한 파일로"]
        case .obAssistantTitle: return ["Ask in plain words", "Спросите своими словами", "Demandez simplement", "Pregunta con tus palabras", "用自己的话提问", "Pergunte por palavras suas", "Frag einfach drauflos", "Chiedi a parole tue", "ふだんの言葉で聞く", "평소 말투로 물어보세요"]
        case .obFinishTitle: return ["Make it yours", "Настройте под себя", "À vous de jouer", "Hazlo tuyo", "按你的方式来", "Torne-o seu", "Mach es zu deinem", "Rendilo tuo", "自分好みに", "나에게 맞게"]
        case .obWelcomeBody: return ["One small widget for the whole day. It lives at the edge of the screen and opens right where you work. Here's a one-minute tour.", "Один небольшой виджет на весь день. Он живёт у края экрана и открывается там, где вы работаете. Вот короткое знакомство.", "Un petit widget pour toute la journée. Il vit au bord de l'écran et s'ouvre là où vous travaillez. Voici une visite d'une minute.", "Un pequeño widget para todo el día. Vive en el borde de la pantalla y se abre justo donde trabajas. Aquí tienes un recorrido de un minuto.", "一个小组件，陪你一整天。它停靠在屏幕边缘，在你工作的地方随手打开。下面用一分钟带你看看。", "Um pequeno widget para o dia todo. Vive na margem do ecrã e abre mesmo onde trabalha. Eis um tour de um minuto.", "Ein kleines Widget für den ganzen Tag. Es sitzt am Bildschirmrand und öffnet sich genau dort, wo du arbeitest. Hier ist eine Tour in einer Minute.", "Un piccolo widget per tutta la giornata. Vive sul bordo dello schermo e si apre proprio dove lavori. Ecco un tour di un minuto.", "一日じゅう使える小さなウィジェット。画面の端にいて、作業しているその場で開きます。1分で見ていきましょう。", "하루 종일 함께하는 작은 위젯. 화면 가장자리에 머물다가 작업하는 바로 그 자리에서 열립니다. 1분 만에 둘러보세요."]
        case .obCalendarBody: return ["The next meeting and how soon it starts, a join button when it's time, and a new event in a couple of clicks.", "Ближайшая встреча и сколько до неё осталось, кнопка входа в звонок и новое событие в пару кликов.", "La prochaine réunion et dans combien de temps elle commence, un bouton pour la rejoindre et un nouvel événement en deux clics.", "La próxima reunión y cuánto falta, un botón para unirte a tiempo y un evento nuevo en un par de clics.", "下一场会议还有多久开始、到点一键加入，新建日程只需点两下。", "A próxima reunião e quanto falta, um botão para entrar na hora e um novo evento em dois cliques.", "Das nächste Meeting und wann es beginnt, ein Beitreten-Knopf zur rechten Zeit und ein neuer Termin mit zwei Klicks.", "La prossima riunione e quanto manca, un pulsante per entrare al momento giusto e un nuovo evento in due clic.", "次の会議と開始までの時間、時間になったら参加ボタン、新しいイベントも数クリックで。", "다음 회의와 시작까지 남은 시간, 때가 되면 참여 버튼, 새 일정도 클릭 몇 번이면 됩니다."]
        case .obMailBody: return ["Read, reply and archive right in the widget. Any IMAP mailbox works.", "Читайте, отвечайте и убирайте в архив прямо в виджете. Подойдёт любой IMAP-ящик.", "Lisez, répondez et archivez directement dans le widget. N'importe quelle boîte IMAP convient.", "Lee, responde y archiva sin salir del widget. Funciona con cualquier buzón IMAP.", "直接在小组件里阅读、回复和归档。支持任何 IMAP 邮箱。", "Leia, responda e arquive diretamente no widget. Funciona com qualquer caixa IMAP.", "Lesen, antworten und archivieren direkt im Widget. Jedes IMAP-Postfach funktioniert.", "Leggi, rispondi e archivia direttamente nel widget. Va bene qualsiasi casella IMAP.", "ウィジェットの中で読んで、返信して、アーカイブ。IMAPメールならどれでも使えます。", "위젯 안에서 바로 읽고, 답장하고, 보관하세요. 어떤 IMAP 메일함이든 됩니다."]
        case .obPlaybooksBody: return ["A playbook opens your apps, lays out the windows, turns on Focus and starts a timer — all at once.", "Плейбук открывает нужные приложения, раскладывает окна, включает фокус и запускает таймер — разом.", "Un playbook ouvre vos apps, range les fenêtres, active la concentration et lance un minuteur — d'un coup.", "Un playbook abre tus apps, ordena las ventanas, activa el modo concentración y pone un temporizador, todo a la vez.", "一个行动手册就能打开应用、排好窗口、开启专注模式并启动计时器，一步到位。", "Um playbook abre as suas apps, organiza as janelas, ativa o foco e inicia um temporizador — tudo de uma vez.", "Ein Playbook öffnet deine Apps, ordnet die Fenster, schaltet den Fokus ein und startet einen Timer — alles auf einmal.", "Un playbook apre le tue app, dispone le finestre, attiva la concentrazione e avvia un timer, tutto insieme.", "プレイブックはAppを開き、ウインドウを並べ、集中モードをオンにしてタイマーを始めます。すべて一度に。", "플레이북 하나로 앱을 열고, 창을 배치하고, 집중 모드를 켜고, 타이머까지 한 번에 시작합니다."]
        case .obNotesBody: return ["Notes are Markdown files in a folder you pick — Obsidian opens them too. Type or dictate; everything saves as you go.", "Заметки — это Markdown-файлы в выбранной вами папке, их откроет и Obsidian. Пишите или диктуйте — всё сохраняется сразу.", "Les notes sont des fichiers Markdown dans le dossier de votre choix — Obsidian les ouvre aussi. Tapez ou dictez : tout s'enregistre au fil de l'eau.", "Las notas son archivos Markdown en la carpeta que elijas; Obsidian también las abre. Escribe o dicta: todo se guarda al momento.", "笔记就是你所选文件夹里的 Markdown 文件，Obsidian 也能打开。输入或口述，内容随写随存。", "As notas são ficheiros Markdown numa pasta à sua escolha — o Obsidian também as abre. Escreva ou dite; tudo é guardado na hora.", "Notizen sind Markdown-Dateien in einem Ordner deiner Wahl — auch Obsidian öffnet sie. Tippen oder diktieren; alles wird sofort gespeichert.", "Le note sono file Markdown in una cartella a tua scelta: le apre anche Obsidian. Scrivi o detta, tutto si salva subito.", "メモは選んだフォルダに置かれるMarkdownファイル。Obsidianでも開けます。入力でも音声でも、書いたそばから保存されます。", "메모는 직접 고른 폴더의 Markdown 파일이라 Obsidian에서도 열립니다. 타이핑이든 받아쓰기든 바로바로 저장돼요."]
        case .obAssistantBody: return ["The assistant works with your calendar, mail and notes, runs playbooks and can answer out loud. Claude, Codex or any OpenAI-compatible API.", "Ассистент работает с календарём, почтой и заметками, запускает плейбуки и умеет отвечать голосом. Claude, Codex или любой OpenAI-совместимый API.", "L'assistant travaille avec votre calendrier, vos mails et vos notes, lance des playbooks et peut répondre à voix haute. Claude, Codex ou toute API compatible OpenAI.", "El asistente trabaja con tu calendario, correo y notas, ejecuta playbooks y puede responder en voz alta. Claude, Codex o cualquier API compatible con OpenAI.", "助手能处理你的日历、邮件和笔记，运行行动手册，还能语音回答。支持 Claude、Codex 或任何兼容 OpenAI 的 API。", "O assistente trabalha com o calendário, o e-mail e as notas, executa playbooks e pode responder em voz alta. Claude, Codex ou qualquer API compatível com OpenAI.", "Der Assistent arbeitet mit Kalender, Mail und Notizen, startet Playbooks und kann laut antworten. Claude, Codex oder jede OpenAI-kompatible API.", "L'assistente lavora con calendario, posta e note, avvia i playbook e può rispondere a voce. Claude, Codex o qualsiasi API compatibile con OpenAI.", "アシスタントはカレンダー、メール、メモを扱い、プレイブックを実行し、声で答えることもできます。Claude、Codex、またはOpenAI互換のAPIで動きます。", "어시스턴트는 캘린더, 메일, 메모를 다루고 플레이북을 실행하며 음성으로 답할 수도 있습니다. Claude, Codex 또는 OpenAI 호환 API를 지원합니다."]
        case .obFinishBody: return ["Drag the widget by its dots to any edge of the screen. Settings and this tour are a right-click away.", "Перетащите виджет за точки к любому краю экрана. Настройки и это знакомство — по правому клику.", "Faites glisser le widget par ses points vers n'importe quel bord de l'écran. Réglages et visite sont à un clic droit.", "Arrastra el widget por sus puntos a cualquier borde de la pantalla. Los ajustes y este recorrido están a un clic derecho.", "按住圆点把小组件拖到屏幕任意边缘。设置和本导览随时右键即可打开。", "Arraste o widget pelos pontos para qualquer margem do ecrã. Os ajustes e este tour estão a um clique direito.", "Zieh das Widget an den Punkten an einen beliebigen Bildschirmrand. Einstellungen und diese Tour sind einen Rechtsklick entfernt.", "Trascina il widget dai puntini su qualsiasi bordo dello schermo. Impostazioni e questo tour sono a un clic destro.", "ドットをつかんでウィジェットを画面のどの端へでもドラッグ。設定とこのツアーは右クリックからいつでも。", "점을 잡고 위젯을 화면 아무 가장자리로나 끌어 놓으세요. 설정과 이 둘러보기는 오른쪽 클릭 한 번이면 열립니다."]
        case .obMockEvent1: return ["Team standup", "Стендап команды", "Point d'équipe", "Reunión diaria", "团队站会", "Reunião diária", "Team-Standup", "Standup del team", "チーム朝会", "팀 스탠드업"]
        case .obMockEvent2: return ["Design review", "Ревью дизайна", "Revue du design", "Revisión de diseño", "设计评审", "Revisão de design", "Design-Review", "Revisione design", "デザインレビュー", "디자인 리뷰"]
        case .obMockEvent3: return ["Call with Anna", "Созвон с Анной", "Appel avec Anna", "Llamada con Anna", "与 Anna 通话", "Chamada com a Anna", "Call mit Anna", "Chiamata con Anna", "アンナと通話", "Anna와 통화"]
        case .obMockEvent4: return ["Gym", "Спортзал", "Salle de sport", "Gimnasio", "健身", "Ginásio", "Fitnessstudio", "Palestra", "ジム", "헬스장"]
        case .obMockMail1: return ["Final creative round — 3 options", "Финальный раунд креативов — 3 варианта", "Dernier tour créatif — 3 options", "Ronda creativa final: 3 opciones", "最终创意方案——3 个选项", "Ronda criativa final — 3 opções", "Finale Kreativrunde — 3 Optionen", "Round creativo finale — 3 opzioni", "最終クリエイティブ案 — 3案", "최종 크리에이티브 시안 — 3가지"]
        case .obMockMail2: return ["Board deck: my comments", "Презентация для совета: мои правки", "Deck du conseil : mes commentaires", "Presentación del consejo: mis comentarios", "董事会演示稿：我的意见", "Apresentação do conselho: comentários", "Board-Deck: meine Anmerkungen", "Deck per il board: i miei commenti", "取締役会資料：コメント", "이사회 자료: 의견 남겼어요"]
        case .obMockMail3: return ["Lunch at 13:00?", "Обед в 13:00?", "Déjeuner à 13h ?", "¿Comemos a las 13:00?", "13:00 一起吃午饭？", "Almoço às 13:00?", "Mittagessen um 13:00?", "Pranzo alle 13:00?", "13時にランチ？", "13시에 점심 어때요?"]
        case .obMockReply: return ["Yes, see you there!", "Да, увидимся!", "Oui, à tout à l'heure !", "¡Sí, nos vemos allí!", "好的，到时见！", "Sim, até já!", "Ja, bis gleich!", "Sì, a dopo!", "はい、では後ほど！", "좋아요, 거기서 봬요!"]
        case .obMockPlaybook1: return ["Morning review", "Утренний обзор", "Revue du matin", "Repaso matinal", "晨间回顾", "Revisão da manhã", "Morgenrunde", "Revisione mattutina", "朝のレビュー", "아침 점검"]
        case .obMockPlaybook2: return ["Deep work", "Глубокая работа", "Travail profond", "Trabajo profundo", "深度工作", "Trabalho focado", "Deep Work", "Lavoro profondo", "ディープワーク", "딥 워크"]
        case .obMockNoteTitle: return ["Launch plan", "План запуска", "Plan de lancement", "Plan de lanzamiento", "发布计划", "Plano de lançamento", "Launch-Plan", "Piano di lancio", "ローンチ計画", "출시 계획"]
        case .obMockNoteBody: return ["— Final copy for the landing\n— Record the promo video", "— Финальный текст лендинга\n— Записать промо-видео", "— Textes finaux de la page d'accueil\n— Tourner la vidéo promo", "— Textos finales de la landing\n— Grabar el vídeo promocional", "— 定稿落地页文案\n— 录制宣传视频", "— Texto final da landing page\n— Gravar o vídeo promocional", "— Finale Texte für die Landingpage\n— Promo-Video aufnehmen", "— Testi finali della landing\n— Girare il video promo", "— ランディングページの最終文案\n— プロモ動画を撮影", "— 랜딩 페이지 최종 문구\n— 홍보 영상 촬영"]
        case .obMockNoteDictation: return ["— Book the venue for Friday", "— Забронировать зал на пятницу", "— Réserver la salle pour vendredi", "— Reservar la sala para el viernes", "— 预订周五的场地", "— Reservar a sala para sexta", "— Location für Freitag buchen", "— Prenotare la sala per venerdì", "— 金曜日の会場を予約", "— 금요일 장소 예약하기"]
        case .obMockAsk: return ["What's on tomorrow?", "Что у меня завтра?", "Qu'est-ce que j'ai demain ?", "¿Qué tengo mañana?", "我明天有什么安排？", "O que tenho amanhã?", "Was steht morgen an?", "Cosa ho domani?", "明日の予定は？", "내일 일정이 뭐야?"]
        case .obMockAnswer: return ["Three meetings: standup at 10:00, design review at 13:30 and a call with Anna at 16:00. The evening is free.", "Три встречи: стендап в 10:00, ревью дизайна в 13:30 и созвон с Анной в 16:00. Вечер свободен.", "Trois réunions : point d'équipe à 10h, revue du design à 13h30 et appel avec Anna à 16h. La soirée est libre.", "Tres reuniones: la diaria a las 10:00, revisión de diseño a las 13:30 y llamada con Anna a las 16:00. La noche está libre.", "三场会议：10:00 团队站会、13:30 设计评审、16:00 与 Anna 通话。晚上有空。", "Três reuniões: a diária às 10:00, revisão de design às 13:30 e chamada com a Anna às 16:00. A noite está livre.", "Drei Termine: Standup um 10:00, Design-Review um 13:30 und Call mit Anna um 16:00. Der Abend ist frei.", "Tre riunioni: standup alle 10:00, revisione design alle 13:30 e chiamata con Anna alle 16:00. La sera è libera.", "会議は3つ。10:00に朝会、13:30にデザインレビュー、16:00にアンナと通話。夜は空いています。", "회의가 세 개 있어요. 10:00 스탠드업, 13:30 디자인 리뷰, 16:00 Anna와 통화. 저녁은 비어 있어요."]
        case .permDragHint: return ["Drag {app} to the list above to allow {perm}", "Перетащите {app} в список выше, чтобы разрешить {perm}", "Faites glisser {app} dans la liste ci-dessus pour autoriser {perm}", "Arrastra {app} a la lista de arriba para permitir {perm}", "将 {app} 拖到上方列表以允许{perm}", "Arraste {app} para a lista acima para permitir {perm}", "Ziehe {app} in die Liste oben, um {perm} zu erlauben", "Trascina {app} nell'elenco sopra per consentire {perm}", "{app} を上のリストにドラッグして{perm}を許可", "{app}을(를) 위 목록으로 드래그해 {perm} 허용"]
        case .permToggleHint: return ["Turn on {app} in the list above to allow {perm}", "Включите {app} в списке выше, чтобы разрешить {perm}", "Activez {app} dans la liste ci-dessus pour autoriser {perm}", "Activa {app} en la lista de arriba para permitir {perm}", "在上方列表中打开 {app} 以允许{perm}", "Ative {app} na lista acima para permitir {perm}", "Aktiviere {app} in der Liste oben, um {perm} zu erlauben", "Attiva {app} nell'elenco sopra per consentire {perm}", "上のリストで {app} をオンにして{perm}を許可", "위 목록에서 {app}을(를) 켜서 {perm} 허용"]
        case .permAccessibility: return ["Accessibility", "Универсальный доступ", "Accessibilité", "Accesibilidad", "辅助功能", "Acessibilidade", "Bedienungshilfen", "Accessibilità", "アクセシビリティ", "손쉬운 사용"]
        case .playAccessNeeded: return ["Window layouts need Accessibility access", "Для раскладки окон нужен Универсальный доступ", "La disposition des fenêtres nécessite l'accès Accessibilité", "Organizar ventanas requiere acceso de Accesibilidad", "窗口布局需要辅助功能权限", "Organizar janelas requer acesso de Acessibilidade", "Fensteranordnung braucht Zugriff auf Bedienungshilfen", "La disposizione delle finestre richiede l'accesso Accessibilità", "ウインドウの配置にはアクセシビリティの許可が必要です", "창 배치에는 손쉬운 사용 권한이 필요합니다"]
        case .permCalendars: return ["Calendars", "Календари", "Calendriers", "Calendarios", "日历", "Calendários", "Kalender", "Calendari", "カレンダー", "캘린더"]
        case .licSection: return ["License", "Лицензия", "Licence", "Licencia", "许可证", "Licença", "Lizenz", "Licenza", "ライセンス", "라이선스"]
        case .licStatus: return ["Status", "Статус", "Statut", "Estado", "状态", "Estado", "Status", "Stato", "状態", "상태"]
        case .licTrial: return ["Trial", "Пробный период", "Essai", "Prueba", "试用", "Período de teste", "Testzeitraum", "Prova", "トライアル", "체험 기간"]
        case .licTrialDaysLeft: return ["Days left: %d", "Осталось дней: %d", "Jours restants : %d", "Días restantes: %d", "剩余天数：%d", "Dias restantes: %d", "Verbleibende Tage: %d", "Giorni rimasti: %d", "残り日数：%d", "남은 일수: %d"]
        case .licLicensed: return ["Licensed", "Лицензия активна", "Licence active", "Licencia activa", "已授权", "Licença ativa", "Lizenziert", "Licenza attiva", "ライセンス認証済み", "라이선스 등록됨"]
        case .licKeyLabel: return ["License key", "Лицензионный ключ", "Clé de licence", "Clave de licencia", "许可证密钥", "Chave de licença", "Lizenzschlüssel", "Chiave di licenza", "ライセンスキー", "라이선스 키"]
        case .licBuy: return ["Buy a License", "Купить лицензию", "Acheter une licence", "Comprar una licencia", "购买许可证", "Comprar uma licença", "Lizenz kaufen", "Acquista una licenza", "ライセンスを購入", "라이선스 구매"]
        case .licEnterKey: return ["Enter License key", "Ввести лицензионный ключ", "Saisir la clé de licence", "Introducir clave de licencia", "输入许可证密钥", "Inserir chave de licença", "Lizenzschlüssel eingeben", "Inserisci la chiave di licenza", "ライセンスキーを入力", "라이선스 키 입력"]
        case .licKeyPlaceholder: return ["License key", "Лицензионный ключ", "Clé de licence", "Clave de licencia", "许可证密钥", "Chave de licença", "Lizenzschlüssel", "Chiave di licenza", "ライセンスキー", "라이선스 키"]
        case .licActivate: return ["Activate", "Активировать", "Activer", "Activar", "激活", "Ativar", "Aktivieren", "Attiva", "認証", "활성화"]
        case .licActivating: return ["Activating…", "Активация…", "Activation…", "Activando…", "正在激活…", "A ativar…", "Wird aktiviert…", "Attivazione…", "認証中…", "활성화 중…"]
        case .licChecking: return ["Checking…", "Проверка…", "Vérification…", "Comprobando…", "正在检查…", "A verificar…", "Wird geprüft…", "Verifica…", "確認中…", "확인 중…"]
        case .licTryAgain: return ["Try again", "Повторить", "Réessayer", "Reintentar", "重试", "Tentar novamente", "Erneut versuchen", "Riprova", "再試行", "다시 시도"]
        case .licLockedTooltip: return ["Pocket is locked", "Pocket заблокирован", "Pocket est verrouillé", "Pocket está bloqueado", "Pocket 已锁定", "O Pocket está bloqueado", "Pocket ist gesperrt", "Pocket è bloccato", "Pocket はロックされています", "Pocket이 잠겨 있습니다"]
        case .licTrialEndedTitle: return ["Your Trial has ended", "Пробный период закончился", "Votre essai est terminé", "Tu prueba ha terminado", "试用期已结束", "O período de teste terminou", "Dein Testzeitraum ist abgelaufen", "La prova è terminata", "トライアルが終了しました", "체험 기간이 끝났습니다"]
        case .licTrialEndedSub: return ["Buy a License to keep using Pocket. Your settings and data are safe.", "Купите лицензию, чтобы пользоваться Pocket дальше. Настройки и данные в сохранности.", "Achetez une licence pour continuer à utiliser Pocket. Vos réglages et données sont conservés.", "Compra una licencia para seguir usando Pocket. Tus ajustes y datos están a salvo.", "购买许可证即可继续使用 Pocket。你的设置和数据都完好无损。", "Compre uma licença para continuar a usar o Pocket. Os seus ajustes e dados estão seguros.", "Kaufe eine Lizenz, um Pocket weiter zu nutzen. Deine Einstellungen und Daten bleiben erhalten.", "Acquista una licenza per continuare a usare Pocket. Impostazioni e dati sono al sicuro.", "Pocket を使い続けるにはライセンスを購入してください。設定とデータはそのまま残ります。", "Pocket을 계속 사용하려면 라이선스를 구매하세요. 설정과 데이터는 그대로 유지됩니다."]
        case .licNeedsConnectionTitle: return ["Connect to the internet", "Подключитесь к интернету", "Connectez-vous à Internet", "Conéctate a internet", "请连接互联网", "Ligue-se à internet", "Verbinde dich mit dem Internet", "Connettiti a internet", "インターネットに接続してください", "인터넷에 연결하세요"]
        case .licNeedsConnectionSub: return ["Pocket needs a connection once to start your Trial.", "Чтобы начать пробный период, Pocket нужно один раз выйти в сеть.", "Pocket a besoin d'une connexion une seule fois pour démarrer votre essai.", "Pocket necesita conexión una sola vez para iniciar tu prueba.", "Pocket 需要联网一次才能开始试用。", "O Pocket precisa de ligação uma única vez para iniciar o período de teste.", "Pocket braucht einmalig eine Verbindung, um deinen Testzeitraum zu starten.", "Pocket ha bisogno di una connessione una sola volta per avviare la prova.", "トライアルを開始するには、一度だけインターネット接続が必要です。", "체험 기간을 시작하려면 한 번은 인터넷 연결이 필요합니다."]
        case .licOfflineTitle: return ["Reconnect to continue", "Подключитесь, чтобы продолжить", "Reconnectez-vous pour continuer", "Vuelve a conectarte para continuar", "重新联网以继续", "Volte a ligar-se para continuar", "Verbinde dich erneut, um fortzufahren", "Riconnettiti per continuare", "続けるには再接続してください", "계속하려면 다시 연결하세요"]
        case .licOfflineSub: return ["Pocket couldn't check your License for more than 7 days. Connect to the internet and try again.", "Pocket не мог проверить лицензию больше 7 дней. Подключитесь к интернету и повторите.", "Pocket n'a pas pu vérifier votre licence depuis plus de 7 jours. Connectez-vous à Internet et réessayez.", "Pocket no ha podido comprobar tu licencia durante más de 7 días. Conéctate a internet e inténtalo de nuevo.", "Pocket 已超过 7 天无法验证你的许可证。请连接互联网后重试。", "O Pocket não conseguiu verificar a sua licença há mais de 7 dias. Ligue-se à internet e tente novamente.", "Pocket konnte deine Lizenz seit mehr als 7 Tagen nicht prüfen. Verbinde dich mit dem Internet und versuche es erneut.", "Pocket non riesce a verificare la licenza da più di 7 giorni. Connettiti a internet e riprova.", "7日以上ライセンスを確認できていません。インターネットに接続して、もう一度お試しください。", "7일 넘게 라이선스를 확인하지 못했습니다. 인터넷에 연결한 뒤 다시 시도하세요."]
        case .licInvalidTitle: return ["License is no longer valid", "Лицензия больше не действует", "La licence n'est plus valide", "La licencia ya no es válida", "许可证已失效", "A licença já não é válida", "Lizenz ist nicht mehr gültig", "La licenza non è più valida", "ライセンスは無効になりました", "라이선스가 더 이상 유효하지 않습니다"]
        case .licInvalidSub: return ["This License key was refunded or disabled. Enter another key or buy a License.", "По этому лицензионному ключу оформлен возврат, или он отключён. Введите другой ключ или купите лицензию.", "Cette clé de licence a été remboursée ou désactivée. Saisissez une autre clé ou achetez une licence.", "Esta clave de licencia fue reembolsada o desactivada. Introduce otra clave o compra una licencia.", "此许可证密钥已退款或被停用。请输入其他密钥或购买许可证。", "Esta chave de licença foi reembolsada ou desativada. Insira outra chave ou compre uma licença.", "Dieser Lizenzschlüssel wurde erstattet oder deaktiviert. Gib einen anderen Schlüssel ein oder kaufe eine Lizenz.", "Questa chiave di licenza è stata rimborsata o disattivata. Inserisci un'altra chiave o acquista una licenza.", "このライセンスキーは返金済みか、無効化されています。別のキーを入力するか、ライセンスを購入してください。", "이 라이선스 키는 환불되었거나 사용 중지되었습니다. 다른 키를 입력하거나 라이선스를 구매하세요."]
        case .licErrInvalidKey: return ["This License key isn't valid. Check for typos.", "Лицензионный ключ недействителен. Проверьте, нет ли опечаток.", "Cette clé de licence n'est pas valide. Vérifiez les fautes de frappe.", "Esta clave de licencia no es válida. Revisa si hay erratas.", "此许可证密钥无效。请检查是否输错。", "Esta chave de licença não é válida. Verifique se há erros de digitação.", "Dieser Lizenzschlüssel ist ungültig. Prüfe ihn auf Tippfehler.", "Questa chiave di licenza non è valida. Controlla eventuali errori di battitura.", "このライセンスキーは無効です。入力ミスがないか確認してください。", "유효하지 않은 라이선스 키입니다. 오타가 없는지 확인하세요."]
        case .licErrLimit: return ["This License key is already active on 3 Macs. Deactivate Pocket on one of them first.", "Этот лицензионный ключ уже активен на 3 Mac. Сначала деактивируйте Pocket на одном из них.", "Cette clé de licence est déjà active sur 3 Mac. Désactivez d'abord Pocket sur l'un d'eux.", "Esta clave de licencia ya está activa en 3 Mac. Desactiva antes Pocket en uno de ellos.", "此许可证密钥已在 3 台 Mac 上激活。请先在其中一台上停用 Pocket。", "Esta chave de licença já está ativa em 3 Mac. Desative primeiro o Pocket num deles.", "Dieser Lizenzschlüssel ist bereits auf 3 Macs aktiv. Deaktiviere Pocket zuerst auf einem davon.", "Questa chiave di licenza è già attiva su 3 Mac. Disattiva prima Pocket su uno di essi.", "このライセンスキーはすでに3台のMacで認証されています。先にいずれかのMacで Pocket の認証を解除してください。", "이 라이선스 키는 이미 Mac 3대에서 활성화되어 있습니다. 먼저 그중 한 대에서 Pocket을 비활성화하세요."]
        case .licErrWrongProduct: return ["This key is for a different product.", "Этот ключ от другого продукта.", "Cette clé correspond à un autre produit.", "Esta clave es de otro producto.", "此密钥属于其他产品。", "Esta chave é de outro produto.", "Dieser Schlüssel gehört zu einem anderen Produkt.", "Questa chiave è di un altro prodotto.", "このキーは別の製品のものです。", "다른 제품의 키입니다."]
        case .licErrNoConnection: return ["No connection. Check the internet and try again.", "Нет соединения. Проверьте интернет и повторите.", "Pas de connexion. Vérifiez Internet et réessayez.", "Sin conexión. Revisa internet e inténtalo de nuevo.", "无网络连接。请检查网络后重试。", "Sem ligação. Verifique a internet e tente novamente.", "Keine Verbindung. Prüfe das Internet und versuche es erneut.", "Nessuna connessione. Controlla internet e riprova.", "接続できません。インターネットを確認して、もう一度お試しください。", "연결되지 않았습니다. 인터넷을 확인한 뒤 다시 시도하세요."]
        case .licDeactivate: return ["Deactivate on this Mac", "Деактивировать на этом Mac", "Désactiver sur ce Mac", "Desactivar en este Mac", "在这台 Mac 上停用", "Desativar neste Mac", "Auf diesem Mac deaktivieren", "Disattiva su questo Mac", "このMacの認証を解除", "이 Mac에서 비활성화"]
        case .licManage: return ["Manage license", "Управление лицензией", "Gérer la licence", "Gestionar la licencia", "管理许可证", "Gerir a licença", "Lizenz verwalten", "Gestisci la licenza", "ライセンスを管理", "라이선스 관리"]
        case .licManageSub: return ["See your License key and your Macs on the store's page", "Ключ и ваши Mac на странице магазина", "Votre clé et vos Mac sur la page de la boutique", "Tu clave y tus Mac en la página de la tienda", "在商店页面查看许可证密钥和你的 Mac", "A sua chave e os seus Mac na página da loja", "Lizenzschlüssel und deine Macs auf der Seite des Shops", "La tua chiave e i tuoi Mac sulla pagina del negozio", "ストアのページでライセンスキーとMacを確認", "스토어 페이지에서 라이선스 키와 Mac 확인"]
        case .licManageOpen: return ["Open", "Открыть", "Ouvrir", "Abrir", "打开", "Abrir", "Öffnen", "Apri", "開く", "열기"]
        case .licDeactivateSub: return ["Frees this Mac's Activation so the License can move to another Mac", "Освобождает активацию этого Mac, чтобы перенести лицензию на другой", "Libère l'activation de ce Mac pour utiliser la licence sur un autre", "Libera la activación de este Mac para usar la licencia en otro", "释放这台 Mac 的激活，以便将许可证转到另一台 Mac", "Liberta a ativação deste Mac para usar a licença noutro", "Gibt die Aktivierung dieses Macs frei, damit die Lizenz auf einen anderen Mac umziehen kann", "Libera l'attivazione di questo Mac per spostare la licenza su un altro", "このMacの認証を解放し、ライセンスを別のMacに移せるようにします", "이 Mac의 활성화를 해제해 라이선스를 다른 Mac으로 옮길 수 있게 합니다"]
        case .licDeactivateConfirm: return ["Deactivate?", "Деактивировать?", "Désactiver ?", "¿Desactivar?", "停用？", "Desativar?", "Deaktivieren?", "Disattivare?", "認証を解除しますか？", "비활성화할까요?"]
        case .licDeactivateFailed: return ["Couldn't deactivate. Check the internet and try again.", "Не удалось деактивировать. Проверьте интернет и повторите.", "Désactivation impossible. Vérifiez Internet et réessayez.", "No se pudo desactivar. Revisa internet e inténtalo de nuevo.", "无法停用。请检查网络后重试。", "Não foi possível desativar. Verifique a internet e tente novamente.", "Deaktivieren fehlgeschlagen. Prüfe das Internet und versuche es erneut.", "Impossibile disattivare. Controlla internet e riprova.", "認証を解除できませんでした。インターネットを確認して、もう一度お試しください。", "비활성화하지 못했습니다. 인터넷을 확인한 뒤 다시 시도하세요."]
        case .setLicense: return ["License", "Лицензия", "Licence", "Licencia", "许可证", "Licença", "Lizenz", "Licenza", "ライセンス", "라이선스"]
        case .setLicenseSub: return ["Trial, License key and this Mac's Activation", "Пробный период, лицензионный ключ и активация этого Mac", "Essai, clé de licence et activation de ce Mac", "Prueba, clave de licencia y activación de este Mac", "试用、许可证密钥和这台 Mac 的激活", "Período de teste, chave de licença e ativação deste Mac", "Testzeitraum, Lizenzschlüssel und Aktivierung dieses Macs", "Prova, chiave di licenza e attivazione di questo Mac", "トライアル、ライセンスキー、このMacの認証", "체험 기간, 라이선스 키, 이 Mac의 활성화"]
        case .chatsAccountsEmpty: return ["No messenger accounts yet", "Аккаунтов мессенджеров пока нет", "Aucun compte de messagerie pour l'instant", "Aún no hay cuentas de mensajería", "还没有聊天账户", "Ainda não há contas de mensagens", "Noch keine Messenger-Konten", "Nessun account di messaggistica per ora", "メッセンジャーのアカウントはまだありません", "아직 메신저 계정이 없습니다"]
        case .chatsAddAccount: return ["Add account", "Добавить аккаунт", "Ajouter un compte", "Añadir cuenta", "添加账户", "Adicionar conta", "Konto hinzufügen", "Aggiungi account", "アカウントを追加", "계정 추가"]
        case .chatsSignOut: return ["Sign out", "Выйти", "Se déconnecter", "Cerrar sesión", "退出登录", "Terminar sessão", "Abmelden", "Esci", "サインアウト", "로그아웃"]
        case .chatsStateOnline: return ["Connected", "Подключено", "Connecté", "Conectado", "已连接", "Ligado", "Verbunden", "Connesso", "接続済み", "연결됨"]
        case .chatsStateConnecting: return ["Connecting…", "Подключение…", "Connexion…", "Conectando…", "正在连接…", "A ligar…", "Verbinde …", "Connessione…", "接続中…", "연결 중…"]
        case .chatsStateIdle: return ["Not loaded", "Не загружен", "Non chargé", "No cargado", "未加载", "Não carregado", "Nicht geladen", "Non caricato", "未読み込み", "불러오지 않음"]
        case .chatsStateRetrying: return ["Can't connect, retrying", "Нет связи, пробуем снова", "Connexion impossible, nouvel essai", "Sin conexión, reintentando", "无法连接，正在重试", "Sem ligação, a tentar de novo", "Keine Verbindung, neuer Versuch", "Connessione assente, riprovo", "接続できません。再試行中", "연결할 수 없어 다시 시도합니다"]
        case .voiceKeyNotSaved: return ["Could not save the key to the Keychain", "Не удалось сохранить ключ в связке ключей", "Impossible d'enregistrer la clé dans le trousseau", "No se pudo guardar la clave en el llavero", "无法将密钥保存到钥匙串", "Não foi possível guardar a chave no porta-chaves", "Schlüssel konnte nicht im Schlüsselbund gesichert werden", "Impossibile salvare la chiave nel portachiavi", "キーをキーチェーンに保存できませんでした", "키를 키체인에 저장하지 못했습니다"]
        case .setVoice: return ["Voice control", "Голосовое управление", "Contrôle vocal", "Control por voz", "语音控制", "Controlo por voz", "Sprachsteuerung", "Controllo vocale", "音声コントロール", "음성 제어"]
        case .setVoiceSub: return ["Hold a hotkey, say what to do, and Pocket does it.", "Зажмите сочетание, скажите, что сделать, — и Pocket сделает.", "Maintenez un raccourci, dites quoi faire, et Pocket s'en charge.", "Mantén un atajo, di qué hacer y Pocket lo hace.", "按住快捷键，说出要做的事，Pocket 就会完成。", "Mantenha um atalho, diga o que fazer e o Pocket faz.", "Halte einen Kurzbefehl, sag, was zu tun ist, und Pocket erledigt es.", "Tieni premuta una scorciatoia, di' cosa fare e Pocket lo fa.", "ショートカットを押したまま話すと、Pocketが実行します。", "단축키를 누른 채 할 일을 말하면 Pocket이 실행합니다."]
        case .voiceEnableSub: return ["Works in the app in front of you. Esc stops it.", "Работает в приложении на переднем плане. Esc — остановить.", "Agit dans l'app au premier plan. Échap l'arrête.", "Actúa en la app en primer plano. Esc lo detiene.", "在最前面的应用中操作，按 Esc 停止。", "Atua na app em primeiro plano. Esc para.", "Arbeitet in der App im Vordergrund. Esc stoppt.", "Agisce nell'app in primo piano. Esc la ferma.", "最前面のAppで操作します。Escで停止。", "앞에 있는 앱에서 작동합니다. Esc로 중지."]
        case .voiceHotkey: return ["Hold to talk", "Удерживать для речи", "Maintenir pour parler", "Mantener para hablar", "按住说话", "Manter para falar", "Halten zum Sprechen", "Tieni premuto per parlare", "押したまま話す", "눌러서 말하기"]
        case .voiceHotkeySub: return ["Hold, speak, release to run", "Зажмите, говорите, отпустите — и команда выполнится", "Maintenez, parlez, relâchez pour lancer", "Mantén, habla y suelta para ejecutar", "按住、说话、松开即执行", "Mantenha, fale e solte para executar", "Halten, sprechen, loslassen zum Ausführen", "Tieni premuto, parla, rilascia per eseguire", "押したまま話し、離すと実行", "누른 채 말하고 떼면 실행"]
        case .voiceLanguage: return ["Speech language", "Язык речи", "Langue parlée", "Idioma de voz", "语音语言", "Idioma de voz", "Sprache der Befehle", "Lingua parlata", "音声の言語", "음성 언어"]
        case .voiceLanguageSub: return ["The language you speak commands in", "На каком языке вы говорите команды", "La langue dans laquelle vous dites les commandes", "El idioma en que dices las órdenes", "你说命令时使用的语言", "O idioma em que diz os comandos", "Die Sprache, in der du Befehle sprichst", "La lingua in cui pronunci i comandi", "コマンドを話す言語", "명령을 말할 언어"]
        case .voiceLanguageSame: return ["Same as Pocket", "Как в Pocket", "Comme Pocket", "Igual que Pocket", "与 Pocket 相同", "Igual ao Pocket", "Wie Pocket", "Come Pocket", "Pocketと同じ", "Pocket과 동일"]
        case .voiceKey: return ["OpenRouter key", "Ключ OpenRouter", "Clé OpenRouter", "Clave de OpenRouter", "OpenRouter 密钥", "Chave OpenRouter", "OpenRouter-Schlüssel", "Chiave OpenRouter", "OpenRouterキー", "OpenRouter 키"]
        case .voiceKeySub: return ["Voice control's own key, kept in the Keychain", "Отдельный ключ для голосового управления, хранится в связке ключей", "Clé propre au contrôle vocal, gardée dans le trousseau", "Clave propia del control por voz, guardada en el llavero", "语音控制专用密钥，保存在钥匙串中", "Chave própria do controlo por voz, guardada no porta-chaves", "Eigener Schlüssel der Sprachsteuerung, im Schlüsselbund gesichert", "Chiave dedicata al controllo vocale, salvata nel portachiavi", "音声コントロール専用のキー。キーチェーンに保存されます", "음성 제어 전용 키, 키체인에 보관됩니다"]
        case .voiceKeyPlaceholder: return ["Paste your OpenRouter key", "Вставьте ключ OpenRouter", "Collez votre clé OpenRouter", "Pega tu clave de OpenRouter", "粘贴你的 OpenRouter 密钥", "Cole a sua chave OpenRouter", "OpenRouter-Schlüssel einfügen", "Incolla la tua chiave OpenRouter", "OpenRouterキーを貼り付け", "OpenRouter 키 붙여넣기"]
        case .voiceKeySaved: return ["Saved", "Сохранён", "Enregistrée", "Guardada", "已保存", "Guardada", "Gesichert", "Salvata", "保存済み", "저장됨"]
        case .voiceKeyRemove: return ["Remove", "Удалить", "Supprimer", "Eliminar", "移除", "Remover", "Entfernen", "Rimuovi", "削除", "삭제"]
        case .voiceKeyGet: return ["Get a key", "Получить ключ", "Obtenir une clé", "Obtener una clave", "获取密钥", "Obter uma chave", "Schlüssel holen", "Ottieni una chiave", "キーを取得", "키 받기"]
        case .voiceAccess: return ["Access", "Доступ", "Accès", "Acceso", "访问权限", "Acesso", "Zugriff", "Accesso", "アクセス", "접근 권한"]
        case .voiceMic: return ["Microphone", "Микрофон", "Micro", "Micrófono", "麦克风", "Microfone", "Mikrofon", "Microfono", "マイク", "마이크"]
        case .voiceMicSub: return ["Hears you while you hold the hotkey", "Слышит вас, пока зажато сочетание", "Vous entend tant que le raccourci est maintenu", "Te oye mientras mantienes el atajo", "按住快捷键时收听你的声音", "Ouve-o enquanto mantém o atalho", "Hört dich, solange du den Kurzbefehl hältst", "Ti ascolta mentre tieni premuta la scorciatoia", "ショートカットを押している間だけ聞き取ります", "단축키를 누르는 동안 듣습니다"]
        case .voiceSpeech: return ["Speech recognition", "Распознавание речи", "Reconnaissance vocale", "Reconocimiento de voz", "语音识别", "Reconhecimento de voz", "Spracherkennung", "Riconoscimento vocale", "音声認識", "음성 인식"]
        case .voiceSpeechSub: return ["Turns what you say into text", "Превращает сказанное в текст", "Transforme vos paroles en texte", "Convierte lo que dices en texto", "把你说的话转成文字", "Transforma o que diz em texto", "Macht aus Gesprochenem Text", "Trasforma ciò che dici in testo", "話した内容をテキストにします", "말한 내용을 텍스트로 바꿉니다"]
        case .voiceAXSub: return ["Reads and presses buttons in other apps", "Читает и нажимает кнопки в других приложениях", "Lit et appuie sur les boutons des autres apps", "Lee y pulsa botones en otras apps", "读取并点按其他应用中的按钮", "Lê e carrega em botões de outras apps", "Liest und drückt Tasten in anderen Apps", "Legge e preme i pulsanti nelle altre app", "他のAppのボタンを読み取って押します", "다른 앱의 버튼을 읽고 누릅니다"]
        case .voiceAllowed: return ["Allowed", "Разрешено", "Autorisé", "Permitido", "已允许", "Permitido", "Erlaubt", "Consentito", "許可済み", "허용됨"]
        case .voiceAllow: return ["Allow", "Разрешить", "Autoriser", "Permitir", "允许", "Permitir", "Erlauben", "Consenti", "許可", "허용"]
        case .voiceThinking: return ["Thinking…", "Думаю…", "Réflexion…", "Pensando…", "思考中…", "A pensar…", "Denke nach …", "Ci penso…", "考え中…", "생각 중…"]
        case .voiceNotHeard: return ["Didn't catch that", "Не расслышал", "Je n'ai pas compris", "No te he entendido", "没听清", "Não percebi", "Nicht verstanden", "Non ho capito", "聞き取れませんでした", "잘 듣지 못했어요"]
        case .voiceStopped: return ["Stopped", "Остановлено", "Arrêté", "Detenido", "已停止", "Parado", "Gestoppt", "Interrotto", "停止しました", "중지됨"]
        case .voiceBusy: return ["Dictation is in use", "Сейчас идёт диктовка", "La dictée est en cours", "El dictado está en uso", "正在听写中", "O ditado está em uso", "Diktat läuft gerade", "La dettatura è in corso", "音声入力の使用中です", "받아쓰기 사용 중"]
        case .voiceNeedsKey: return ["Add an OpenRouter key in Settings", "Добавьте ключ OpenRouter в настройках", "Ajoutez une clé OpenRouter dans les réglages", "Añade una clave de OpenRouter en Ajustes", "请在设置中添加 OpenRouter 密钥", "Adicione uma chave OpenRouter nos ajustes", "Füge in den Einstellungen einen OpenRouter-Schlüssel hinzu", "Aggiungi una chiave OpenRouter nelle impostazioni", "設定でOpenRouterキーを追加してください", "설정에서 OpenRouter 키를 추가하세요"]
        case .voiceNeedsSpeech: return ["Allow the microphone and speech recognition", "Разрешите микрофон и распознавание речи", "Autorisez le micro et la reconnaissance vocale", "Permite el micrófono y el reconocimiento de voz", "请允许麦克风和语音识别", "Permita o microfone e o reconhecimento de voz", "Erlaube Mikrofon und Spracherkennung", "Consenti microfono e riconoscimento vocale", "マイクと音声認識を許可してください", "마이크와 음성 인식을 허용하세요"]
        case .voiceNeedsAX: return ["Allow Accessibility in Settings", "Разрешите универсальный доступ в настройках", "Autorisez l'accessibilité dans les réglages", "Permite la accesibilidad en Ajustes", "请在设置中允许辅助功能", "Permita a acessibilidade nos ajustes", "Erlaube die Bedienungshilfen in den Einstellungen", "Consenti l'accessibilità nelle impostazioni", "設定でアクセシビリティを許可してください", "설정에서 손쉬운 사용을 허용하세요"]
        case .voiceMicFailed: return ["The microphone didn't start", "Микрофон не включился", "Le micro n'a pas démarré", "El micrófono no se ha iniciado", "麦克风未能启动", "O microfone não arrancou", "Das Mikrofon ist nicht gestartet", "Il microfono non si è avviato", "マイクを開始できませんでした", "마이크를 시작하지 못했습니다"]
        case .voiceOpening: return ["Opening %@", "Открываю %@", "Ouverture de %@", "Abriendo %@", "正在打开 %@", "Abrindo %@", "Öffne %@", "Apro %@", "%@を開いています", "%@ 여는 중"]
        case .voiceSwitching: return ["Switching to %@", "Переключаюсь на %@", "Passage à %@", "Cambiando a %@", "正在切换到 %@", "Mudando para %@", "Wechsle zu %@", "Passo a %@", "%@に切り替え中", "%@(으)로 전환 중"]
        case .voiceQuitting: return ["Quitting %@", "Закрываю %@", "Fermeture de %@", "Cerrando %@", "正在退出 %@", "Fechando %@", "Beende %@", "Chiudo %@", "%@を終了中", "%@ 종료 중"]
        case .voicePressing: return ["Pressing %@", "Нажимаю %@", "Appui sur %@", "Pulsando %@", "正在点按 %@", "Pressionando %@", "Drücke %@", "Premo %@", "%@を押しています", "%@ 누르는 중"]
        case .voiceTyping: return ["Typing %@", "Печатаю %@", "Saisie de %@", "Escribiendo %@", "正在输入 %@", "Digitando %@", "Tippe %@", "Scrivo %@", "%@を入力中", "%@ 입력 중"]
        case .voiceOpened: return ["Opened %@", "Открыл %@", "%@ ouvert", "Abierto %@", "已打开 %@", "Abri %@", "%@ geöffnet", "Aperto %@", "%@を開きました", "%@ 열었음"]
        case .voiceSwitched: return ["Switched to %@", "Переключился на %@", "Passé à %@", "Cambiado a %@", "已切换到 %@", "Mudei para %@", "Zu %@ gewechselt", "Passato a %@", "%@に切り替えました", "%@(으)로 전환함"]
        case .voiceQuitted: return ["Quit %@", "Закрыл %@", "%@ quitté", "Cerrado %@", "已退出 %@", "Fechei %@", "%@ beendet", "Chiuso %@", "%@を終了しました", "%@ 종료함"]
        case .voicePressed: return ["Pressed %@", "Нажал %@", "Appuyé sur %@", "Pulsado %@", "已点按 %@", "Pressionei %@", "%@ gedrückt", "Premuto %@", "%@を押しました", "%@ 누름"]
        case .voiceTyped: return ["Typed %@", "Напечатал %@", "%@ saisi", "Escrito %@", "已输入 %@", "Digitei %@", "%@ getippt", "Scritto %@", "%@を入力しました", "%@ 입력함"]
        case .voiceDidntWork: return ["%@ — didn't work", "%@ — не получилось", "%@ — échec", "%@ — no funcionó", "%@ — 失败", "%@ — não deu certo", "%@ — hat nicht geklappt", "%@ — non riuscito", "%@ — 失敗", "%@ — 실패"]
        case .voiceUnsure: return ["not sure what to do next", "не понял, что делать дальше", "je ne sais pas quoi faire ensuite", "no sé qué hacer ahora", "不确定下一步", "não sei o que fazer a seguir", "unklar, was als Nächstes", "non so cosa fare ora", "次の操作が分かりません", "다음 단계를 모르겠어요"]
        case .voiceStepLimit: return ["step limit reached", "слишком много шагов", "trop d'étapes", "demasiados pasos", "步骤过多", "passos demais", "zu viele Schritte", "troppi passaggi", "ステップが多すぎます", "단계가 너무 많아요"]
        case .voiceDone: return ["Done", "Готово", "Terminé", "Hecho", "完成", "Feito", "Fertig", "Fatto", "完了", "완료"]
        case .voiceStuckAt: return ["stuck at %@", "застрял на %@", "bloqué à %@", "atascado en %@", "卡在 %@", "parei em %@", "hängt bei %@", "bloccato a %@", "%@ で止まりました", "%@에서 멈춤"]
        case .voiceConfirmSend: return ["Send?", "Отправить?", "Envoyer ?", "¿Enviar?", "发送？", "Enviar?", "Senden?", "Inviare?", "送信しますか？", "보낼까요?"]
        case .voiceConfirmDelete: return ["Delete?", "Удалить?", "Supprimer ?", "¿Eliminar?", "删除？", "Apagar?", "Löschen?", "Eliminare?", "削除しますか？", "삭제할까요?"]
        case .voiceErrBadKey: return ["The OpenRouter key was rejected. Check it in Settings → Voice control.", "Ключ OpenRouter отклонён. Проверьте его в Настройках → Голосовое управление.", "La clé OpenRouter a été refusée. Vérifiez-la dans Réglages → Contrôle vocal.", "La clave de OpenRouter fue rechazada. Revísala en Ajustes → Control por voz.", "OpenRouter 密钥被拒绝。请在设置 → 语音控制中检查。", "A chave OpenRouter foi recusada. Verifique-a em Ajustes → Controlo por voz.", "Der OpenRouter-Schlüssel wurde abgelehnt. Prüfe ihn in Einstellungen → Sprachsteuerung.", "La chiave OpenRouter è stata rifiutata. Controllala in Impostazioni → Controllo vocale.", "OpenRouterキーが拒否されました。設定 → 音声コントロールで確認してください。", "OpenRouter 키가 거부되었습니다. 설정 → 음성 제어에서 확인하세요."]
        case .voiceErrNoCredits: return ["Not enough OpenRouter credits. Add more at openrouter.ai/credits.", "Недостаточно кредитов OpenRouter. Пополните на openrouter.ai/credits.", "Crédits OpenRouter insuffisants. Rechargez sur openrouter.ai/credits.", "No hay suficientes créditos de OpenRouter. Añade más en openrouter.ai/credits.", "OpenRouter 额度不足。请在 openrouter.ai/credits 充值。", "Créditos OpenRouter insuficientes. Adicione mais em openrouter.ai/credits.", "Nicht genug OpenRouter-Guthaben. Lade es auf openrouter.ai/credits auf.", "Crediti OpenRouter insufficienti. Ricarica su openrouter.ai/credits.", "OpenRouterのクレジットが足りません。openrouter.ai/credits で追加してください。", "OpenRouter 크레딧이 부족합니다. openrouter.ai/credits에서 충전하세요."]
        case .voiceErrRateLimited: return ["Too many requests. Try again in a moment.", "Слишком много запросов. Повторите через минуту.", "Trop de requêtes. Réessayez dans un instant.", "Demasiadas solicitudes. Inténtalo de nuevo en un momento.", "请求过多，请稍后再试。", "Demasiados pedidos. Tente novamente daqui a pouco.", "Zu viele Anfragen. Versuche es gleich noch einmal.", "Troppe richieste. Riprova tra poco.", "リクエストが多すぎます。少し待ってからもう一度お試しください。", "요청이 너무 많습니다. 잠시 후 다시 시도하세요."]
        case .voiceErrServer: return ["OpenRouter error %@", "Ошибка OpenRouter %@", "Erreur OpenRouter %@", "Error de OpenRouter %@", "OpenRouter 错误 %@", "Erro do OpenRouter %@", "OpenRouter-Fehler %@", "Errore OpenRouter %@", "OpenRouterエラー %@", "OpenRouter 오류 %@"]
        case .voiceErrBadResponse: return ["OpenRouter sent an unexpected response.", "OpenRouter прислал неожиданный ответ.", "OpenRouter a renvoyé une réponse inattendue.", "OpenRouter envió una respuesta inesperada.", "OpenRouter 返回了意外的响应。", "O OpenRouter enviou uma resposta inesperada.", "OpenRouter hat unerwartet geantwortet.", "OpenRouter ha inviato una risposta inattesa.", "OpenRouterから予期しない応答がありました。", "OpenRouter에서 예상치 못한 응답을 보냈습니다."]
        case .voiceConfirmDiscard: return ["Close without saving?", "Закрыть без сохранения?", "Fermer sans enregistrer ?", "¿Cerrar sin guardar?", "不保存就关闭？", "Fechar sem salvar?", "Ohne Sichern schließen?", "Chiudere senza salvare?", "保存せずに閉じますか？", "저장하지 않고 닫을까요?"]
        }
    }
}

extension DateFormatter {
    /// Localized from a template ("EEE d MMM") — field order follows the locale.
    convenience init(template: String) {
        self.init()
        setLocalizedDateFormatFromTemplate(template)
    }

    /// Fixed format, the same in every locale.
    convenience init(format: String) {
        self.init()
        dateFormat = format
    }
}
// swiftlint:enable line_length
