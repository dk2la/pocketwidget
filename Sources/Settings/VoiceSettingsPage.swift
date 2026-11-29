import AppKit
import SwiftUI

/// Settings → Voice control: the switch, the push-to-talk hotkey, the
/// speech language, voice control's own OpenRouter key, and — once it is
/// on — where each permission it needs stands.
struct VoiceSettingsPage: View {
    @Bindable var settings: AppSettings
    var voice: VoiceControlService
    var hotkeys: HotkeyService

    @State private var draftKey = ""
    @State private var keyFailed = false

    private static let keysURL = URL(string: "https://openrouter.ai/keys")

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                section(L10n.t(.setVoice)) {
                    SettingRow(title: L10n.t(.setVoice), subtitle: L10n.t(.voiceEnableSub)) {
                        InstrumentToggle(
                            isOn: Binding(
                                get: { settings.voiceControlEnabled },
                                set: { voice.setEnabled($0) }
                            )
                        )
                        .accessibilityIdentifier("settings.voice.toggle")
                    }
                    Hairline(color: Palette.hairline)
                    SettingRow(title: L10n.t(.voiceHotkey), subtitle: L10n.t(.voiceHotkeySub)) {
                        HotkeyRecorder(action: .voiceControl, hotkeys: hotkeys)
                    }
                    Hairline(color: Palette.hairline)
                    SettingRow(title: L10n.t(.voiceLanguage), subtitle: L10n.t(.voiceLanguageSub)) {
                        languagePicker
                    }
                }
                section("OpenRouter") {
                    keyRow
                }
                if settings.voiceControlEnabled {
                    section(L10n.t(.voiceAccess)) {
                        permissionRow(
                            title: L10n.t(.voiceMic),
                            subtitle: L10n.t(.voiceMicSub),
                            granted: voice.microphone == .granted
                        ) {
                            Task { await voice.requestSpeechAccess() }
                        }
                        Hairline(color: Palette.hairline)
                        permissionRow(
                            title: L10n.t(.voiceSpeech),
                            subtitle: L10n.t(.voiceSpeechSub),
                            granted: voice.speechRecognition == .granted
                        ) {
                            Task { await voice.requestSpeechAccess() }
                        }
                        Hairline(color: Palette.hairline)
                        permissionRow(
                            title: L10n.t(.permAccessibility),
                            subtitle: L10n.t(.voiceAXSub),
                            granted: voice.accessibility
                        ) {
                            voice.requestAccessibility()
                        }
                    }
                    .transition(.opacity)
                }
            }
            .padding(.bottom, 8)
            .animation(Theme.stateSpring, value: settings.voiceControlEnabled)
        }
        // Access is granted in System Settings, out of our sight: look
        // again every second while the page is open.
        .task {
            voice.loadKeyState()
            while !Task.isCancelled {
                voice.refreshPermissions()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ rows: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(title)
            SettingsCard(content: rows)
        }
    }

    // MARK: Key

    @ViewBuilder
    private var keyRow: some View {
        SettingRow(title: L10n.t(.voiceKey), subtitle: L10n.t(.voiceKeySub)) {
            if voice.keySaved {
                HStack(spacing: 10) {
                    Label(L10n.t(.voiceKeySaved), systemImage: "checkmark.circle.fill")
                        .font(Theme.subFont)
                        .fontWeight(.medium)
                        .foregroundStyle(Palette.accent)
                    PillButton(L10n.t(.voiceKeyRemove), size: .small) {
                        voice.removeKey()
                    }
                    .accessibilityIdentifier("settings.voice.key.remove")
                }
            } else {
                PaletteButton(L10n.t(.voiceKeyGet)) {
                    if let url = Self.keysURL {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
        if !voice.keySaved {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    SecureField(L10n.t(.voiceKeyPlaceholder), text: $draftKey)
                        .textFieldStyle(.plain)
                        .font(Theme.bodyFont)
                        .foregroundStyle(Theme.textPrimary)
                        .onSubmit(saveKey)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .accessibilityIdentifier("settings.voice.key.field")
                    PillButton(L10n.t(.calSave), size: .small, action: saveKey)
                        .disabled(trimmedKey.isEmpty)
                }
                if keyFailed {
                    Text(L10n.t(.voiceKeyNotSaved))
                        .font(Theme.subFont)
                        .foregroundStyle(Theme.critical.opacity(0.9))
                }
            }
            .padding(.bottom, 12)
        }
    }

    private var trimmedKey: String {
        draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func saveKey() {
        guard !trimmedKey.isEmpty else { return }
        keyFailed = !voice.saveKey(trimmedKey)
        if !keyFailed {
            draftKey = ""
        }
    }

    // MARK: Language

    private var languageTitle: String {
        settings.voiceLanguage?.title ?? L10n.t(.voiceLanguageSame)
    }

    private var languagePicker: some View {
        Menu {
            Button {
                settings.voiceLanguage = nil
            } label: {
                if settings.voiceLanguage == nil {
                    Label(L10n.t(.voiceLanguageSame), systemImage: "checkmark")
                } else {
                    Text(L10n.t(.voiceLanguageSame))
                }
            }
            Divider()
            ForEach(AppLanguage.allCases) { lang in
                Button {
                    settings.voiceLanguage = lang
                } label: {
                    if settings.voiceLanguage == lang {
                        Label(lang.title, systemImage: "checkmark")
                    } else {
                        Text(lang.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(languageTitle)
                    .font(Theme.subFont)
                    .fontWeight(.medium)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(Capsule().fill(Theme.textPrimary.opacity(0.10)))
            .overlay(Capsule().strokeBorder(Theme.textPrimary.opacity(0.12), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    // MARK: Access

    private func permissionRow(
        title: String,
        subtitle: String,
        granted: Bool,
        allow: @escaping () -> Void
    ) -> some View {
        SettingRow(title: title, subtitle: subtitle) {
            if granted {
                Label(L10n.t(.voiceAllowed), systemImage: "checkmark.circle.fill")
                    .font(Theme.subFont)
                    .fontWeight(.medium)
                    .foregroundStyle(Palette.accent)
            } else {
                PillButton(L10n.t(.voiceAllow), size: .small, action: allow)
            }
        }
    }
}
