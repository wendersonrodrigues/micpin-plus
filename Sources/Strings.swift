import Foundation

enum Language: String {
    case ptBR = "pt-BR"
    case en
}

// Every string the user can read, in both languages side by side, so a new one
// cannot be added to one language and forgotten in the other. Logs stay in
// English and are not listed here.
enum L10n {
    static var language = Language.ptBR

    private static func t(_ ptBR: String, _ en: String) -> String {
        language == .ptBR ? ptBR : en
    }

    // MARK: Menu

    static var microphone: String { t("Microfone", "Microphone") }
    static var noInputDevices: String { t("Nenhuma entrada encontrada", "No input devices found") }
    static var useAsPreferred: String { t("Usar como preferido", "Use as preferred") }
    static var inputVolume: String { t("Volume de entrada", "Input volume") }
    static var volumeUnsupported: String {
        t("Volume não ajustável neste microfone", "This mic’s volume cannot be changed")
    }
    static var useForHour: String { t("Usar por 1 hora", "Use for 1 hour") }
    static var useUntilDisconnect: String { t("Usar até desconectar", "Use until disconnected") }
    static var neverUse: String { t("Nunca usar automaticamente", "Never use automatically") }
    static var quitOriginal: String { t("Encerrar o MicPin original", "Quit the original MicPin") }
    static var appEnabled: String { t("MicPin+ ativo", "MicPin+ on") }
    static var activeShort: String { t("Ativo", "On") }
    static var appSettings: String { t("Ajustes do MicPin+…", "MicPin+ Settings…") }
    static var soundSettings: String { t("Ajustes de Som…", "Sound Settings…") }
    static var quit: String { t("Encerrar MicPin+", "Quit MicPin+") }
    static var inUse: String { t("em uso", "in use") }
    static var notInUse: String { t("não está em uso", "not in use") }

    static var returnToAutomatic: String { t("Voltar ao automático", "Back to automatic") }
    static var noOtherMic: String { t("Nenhum outro microfone para trocar", "No other mic to switch to") }
    static var unknownMic: String { t("Microfone desconhecido", "Unknown microphone") }

    static func switchTo(_ name: String) -> String {
        t("Trocar para \(name)", "Switch to \(name)")
    }

    static func backTo(_ name: String) -> String {
        t("Voltar para \(name)", "Back to \(name)")
    }

    static func currently(_ name: String, _ reason: String) -> String {
        t("Em uso: \(name), \(reason)", "In use: \(name), \(reason)")
    }

    static func microphoneWith(_ output: String) -> String {
        t("Microfone com \(output)", "Microphone with \(output)")
    }

    static func alwaysUseWith(_ output: String) -> String {
        t("Usar sempre com \(output)", "Always use with \(output)")
    }

    static func pin(_ output: String) -> String {
        t("Fixar com \(output)", "Pin to \(output)")
    }

    static func unpin(_ output: String) -> String {
        t("Remover do \(output)", "Unpin from \(output)")
    }

    static func quickSwitchHint(_ shortcut: String?) -> String {
        quickSwitchSection + (shortcut.map { " (\($0))" } ?? "")
    }

    // MARK: Trying the mic

    static var tryMic: String { t("Testar: ouvir meu microfone", "Test: hear my microphone") }
    static var stopTrying: String { t("Parar o teste", "Stop the test") }
    static var tryNeedsHeadset: String {
        t("Conecte um fone para se ouvir", "Connect a headset to hear yourself")
    }
    static var hearingYourself: String { t("Você está se ouvindo", "You are hearing yourself") }
    static var tryUsesHeadsetMic: String {
        t("O teste usa o microfone do fone", "The test is using the headset mic")
    }

    static func verdict(_ verdict: LevelMeter.Verdict) -> String {
        switch verdict {
        case .silent: return t("Fale para testar", "Speak to test")
        case .low: return t("Baixo", "Low")
        case .good: return t("Nível bom", "Good level")
        case .high: return t("Alto demais", "Too loud")
        }
    }

    static var microphoneDeniedNotice: String {
        t("Sem permissão de microfone. Libere o MicPin+ em Ajustes do Sistema, Privacidade e Segurança, Microfone.",
          "No microphone permission. Allow MicPin+ in System Settings, Privacy & Security, Microphone.")
    }
    static var tryFailedNotice: String {
        t("Não foi possível abrir o microfone para o teste.", "Couldn’t open the microphone for the test.")
    }

    static func notConnected(_ name: String) -> String {
        t("\(name) (não conectado)", "\(name) (not connected)")
    }

    // MARK: Sound quality

    static func quality(_ quality: SoundQuality) -> String {
        switch quality {
        case .full: return t("Máxima", "Maximum")
        case .reduced: return t("Reduzida", "Reduced")
        case .call: return t("Ligação", "Call")
        }
    }

    static func kilohertz(_ sampleRate: Double) -> String {
        let value = (sampleRate / 100).rounded() / 10
        let number = value == value.rounded() ? "\(Int(value))" : String(format: "%.1f", value)

        return t(number.replacingOccurrences(of: ".", with: ","), number) + " kHz"
    }

    static func soundTitle(_ level: SoundQuality) -> String {
        "\(qualityLabel): \(quality(level))"
    }

    static var qualityLabel: String { t("Qualidade", "Quality") }
    static var headsetSound: String { t("Som do fone", "Headset sound") }

    static func stuckNotice(_ name: String) -> String {
        t("\(name): som preso em qualidade reduzida. Abra o menu do MicPin+ para resolver.",
          "\(name): sound stuck in reduced quality. Open the MicPin+ menu to fix it.")
    }

    static func reconnectedNotice(_ level: SoundQuality, _ sampleRate: Double) -> String {
        "\(soundTitle(level)), \(kilohertz(sampleRate))"
    }

    static var stillReducedNotice: String {
        t("O fone reconectou, mas o som continua reduzido. Guarde-o no estojo por 10 segundos.",
          "The headset reconnected, but the sound is still reduced. Put it in its case for 10 seconds.")
    }

    static var reconnectFailedNotice: String {
        t("Não foi possível reconectar o fone. Reconecte pelo menu Bluetooth.",
          "Couldn’t reconnect the headset. Reconnect it from the Bluetooth menu.")
    }

    static var bluetoothDeniedNotice: String {
        t("Sem permissão de Bluetooth. Libere o MicPin+ em Ajustes do Sistema, Privacidade e Segurança, Bluetooth.",
          "No Bluetooth permission. Allow MicPin+ in System Settings, Privacy & Security, Bluetooth.")
    }

    static var stuckSubtitle: String {
        t("Preso: nenhum app usa o microfone do fone", "Stuck: no app is using the headset mic")
    }
    static var headsetMicInUse: String {
        t("Um app está usando o microfone do fone", "An app is using the headset mic")
    }
    static var reconnect: String { t("Reconectar o fone", "Reconnect the headset") }
    static var openBluetoothSettings: String { t("Abrir Ajustes de Bluetooth", "Open Bluetooth Settings") }
    static var reconnecting: String { t("Reconectando…", "Reconnecting…") }

    // MARK: Settings

    static var warnWhenStuck: String { t("Avisar quando o som ficar preso", "Warn when the sound gets stuck") }
    static var showQualityInMenuBar: String {
        t("Mostrar qualidade na barra de menus", "Show quality in the menu bar")
    }
    static var reconnectWithClick: String {
        t("Reconectar o fone com um clique", "Reconnect the headset with one click")
    }
    static var reconnectHint: String {
        t("O macOS pede permissão de Bluetooth ao ligar.",
          "macOS asks for Bluetooth permission when you turn it on.")
    }

    // MARK: About

    static func version(_ number: String) -> String { t("Versão \(number)", "Version \(number)") }
    static var checkForUpdates: String { t("Verificar atualização", "Check for updates") }
    static var checking: String { t("Verificando…", "Checking…") }
    static var isUpToDate: String { t("Você já tem a versão mais recente", "You have the latest version") }
    static var checkFailed: String {
        t("Não foi possível verificar agora", "Couldn’t check right now")
    }
    static var download: String { t("Baixar", "Download") }
    static var projectLabel: String { t("Projeto no GitHub", "Project on GitHub") }
    static var visit: String { t("Abrir", "Open") }
    static var licenseLabel: String { t("Licença", "License") }

    static func isAvailable(_ number: String) -> String {
        t("Versão \(number) disponível", "Version \(number) is available")
    }

    static var settingsTitle: String { t("Ajustes do MicPin+", "MicPin+ Settings") }
    static var general: String { t("Geral", "General") }
    static var quickSwitchSection: String { t("Troca rápida", "Quick switch") }
    static var languageLabel: String { t("Idioma", "Language") }
    static var showNotices: String { t("Mostrar avisos", "Show notices") }
    static var openAtLogin: String { t("Abrir ao iniciar sessão", "Open at login") }
    static var microphonesLabel: String { t("Microfones", "Microphones") }
    static var microphonesHint: String {
        t("Sem regra para o fone, vale o primeiro da reserva que estiver conectado. Arraste para ordenar.",
          "Without a rule for the headset, the first connected reserve mic is used. Drag to reorder.")
    }
    static var inReserve: String { t("Na reserva", "In reserve") }
    static var unlisted: String { t("Fora da lista", "Not in list") }
    static var neverUseShort: String { t("Nunca usar", "Never use") }
    static var loginItemFailed: String {
        t("Não foi possível alterar o item de início", "Couldn’t change the login item")
    }

    // MARK: Notices

    static var standDownNotice: String {
        t("Outro app está trocando o microfone. MicPin+ parou de insistir.",
          "Another app keeps changing the microphone. MicPin+ stopped insisting.")
    }

    static var originalRunningNotice: String {
        t("O MicPin original está em execução e disputa o microfone.",
          "The original MicPin is running and competes for the microphone.")
    }

    static func notice(_ mic: String, _ reason: Reason) -> String {
        "Mic: \(mic) – \(midSentence(reason))"
    }

    // Written out rather than lowercasing `reason`, which would also flatten
    // the device names inside it.
    private static func midSentence(_ reason: Reason) -> String {
        switch reason {
        case .paused: return t("MicPin+ pausado", "MicPin+ paused")
        case .quickSwitch: return t("troca rápida", "quick switch")
        case .temporary: return t("uso temporário", "temporary use")
        case .untilDisconnect: return t("até desconectar", "until disconnected")
        case .rule(let output): return t("regra do \(output)", "rule for \(output)")
        case .reserve: return t("lista de reserva", "reserve list")
        case .blockedFallback: return t("o anterior está bloqueado", "the previous one is blocked")
        case .nothingAvailable: return t("escolhido pelo macOS", "chosen by macOS")
        }
    }

    // MARK: Shortcut

    static var shortcutLabel: String { t("Atalho", "Shortcut") }
    static var noShortcut: String { t("Sem atalho", "No shortcut") }
    static var typeShortcut: String { t("Digite o atalho…", "Type the shortcut…") }
    static var clear: String { t("Limpar", "Clear") }
    static var spaceKey: String { t("Espaço", "Space") }

    static func shortcutInUse(_ shortcut: String) -> String {
        t("\(shortcut) já está em uso", "\(shortcut) is already in use")
    }

    // MARK: Reasons and overrides

    static func reason(_ reason: Reason) -> String {
        switch reason {
        case .paused: return t("MicPin+ pausado", "MicPin+ paused")
        case .quickSwitch: return t("Troca rápida", "Quick switch")
        case .temporary: return t("Uso temporário", "Temporary use")
        case .untilDisconnect: return t("Até desconectar", "Until disconnected")
        case .rule(let output): return t("Regra do \(output)", "Rule for \(output)")
        case .reserve: return t("Lista de reserva", "Reserve list")
        case .blockedFallback: return t("Microfone atual bloqueado", "Current mic is blocked")
        case .nothingAvailable: return t("Escolhido pelo macOS", "Chosen by macOS")
        }
    }

    /// What is left of an override.
    static func remaining(_ kind: Override.Kind, now: Date) -> String {
        switch kind {
        case .quick:
            return reason(.quickSwitch)
        case .untilDisconnect:
            return reason(.untilDisconnect)
        case .until(let end):
            let minutes = max(0, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
            return t("Faltam \(minutes) min", "\(minutes) min left")
        }
    }

    // MARK: --status

    static var statusOutput: String { t("saída atual", "current output") }
    static var statusSound: String { t("qualidade", "quality") }

    static func statusSoundValue(_ level: SoundQuality, _ sampleRate: Double, isStuck: Bool) -> String {
        let value = "\(quality(level)) (\(kilohertz(sampleRate)))"

        return isStuck ? value + t(", presa", ", stuck") : value
    }
    static var statusInput: String { t("entrada atual", "current input") }
    static var statusRule: String { t("regra aplicada", "applied rule") }
    static var statusReason: String { t("motivo", "reason") }
    static var statusOverride: String { t("troca ativa", "active override") }
    static var statusReserve: String { t("reserva", "reserve") }
    static var statusBlocked: String { t("nunca usar", "never use") }
    static var statusPaused: String { t("pausado", "paused") }
    static var statusRunning: String { t("em execução", "running") }
    static var statusInputs: String { t("entradas", "inputs") }
    static var statusNotInEffect: String { t("sem efeito agora", "not in effect now") }
    static var none: String { t("(nenhum)", "(none)") }
    static var unknown: String { t("desconhecida", "unknown") }

    static func yesNo(_ value: Bool) -> String {
        value ? t("sim", "yes") : t("não", "no")
    }

    // MARK: --devices

    static var defaultInput: String { t("entrada padrão", "default input") }
    static var defaultOutput: String { t("saída padrão", "default output") }
    static var devicesTransport: String { t("transporte", "transport") }
    static var devicesChannels: String { t("canais", "channels") }
    static var devicesSampleRate: String { t("taxa de amostragem", "sample rate") }
    static var devicesVolume: String { t("volume de entrada", "input volume") }
    static var devicesPairedMic: String { t("microfone pareado", "paired mic") }

    static func channels(input: UInt32, output: UInt32) -> String {
        t("entrada \(input), saída \(output)", "input \(input), output \(output)")
    }

    static func volume(onMainControl: Bool, percent: Int) -> String {
        let control = onMainControl ? t("controle principal", "main control") : t("por canal", "per channel")

        return t("ajustável (\(control)), \(percent)%", "adjustable (\(control)), \(percent)%")
    }

    static var volumeNotAdjustable: String { t("não ajustável", "not adjustable") }

    static var transportBuiltIn: String { t("integrado", "built-in") }
    static var transportContinuity: String { t("iPhone (Continuidade)", "iPhone (Continuity)") }
    static var transportVirtual: String { t("virtual", "virtual") }
    static var transportAggregate: String { t("agregado", "aggregate") }
    static var transportOther: String { t("outro", "other") }
}
