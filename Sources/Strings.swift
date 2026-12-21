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

    static var appOff: String { t("MicPin+ desativado", "MicPin+ is off") }
    static var chooseMicrophone: String { t("Escolha um microfone", "Choose a microphone") }
    static var yourMicrophone: String { t("Seu microfone", "Your microphone") }
    static var inputDevice: String { t("Dispositivo de entrada", "Input device") }
    static var noInputDevices: String { t("Nenhuma entrada encontrada", "No input devices found") }
    static var openAtLogin: String { t("Abrir ao iniciar sessão", "Open at login") }
    static var soundSettings: String { t("Ajustes de Som…", "Sound Settings…") }
    static var quit: String { t("Encerrar MicPin+", "Quit MicPin+") }
    static var pinned: String { t("fixado", "pinned") }
    static var notPinned: String { t("não fixado", "not pinned") }
    static var loginItemFailed: String {
        t("Não foi possível alterar o item de início", "Couldn’t change the login item")
    }

    static func unplugged(_ name: String) -> String {
        t("\(name) está desconectado", "\(name) is unplugged")
    }

    static func holding(_ name: String) -> String {
        t("Mantendo \(name)", "Holding \(name)")
    }

    static func notConnected(_ name: String) -> String {
        t("\(name) (não conectado)", "\(name) (not connected)")
    }

    // MARK: --status

    static var statusPinned: String { t("fixado", "pinned") }
    static var statusConnected: String { t("conectado", "connected") }
    static var statusPaused: String { t("pausado", "paused") }
    static var statusDefaultInput: String { t("entrada padrão", "default input") }
    static var statusHolding: String { t("mantendo", "holding") }
    static var statusRunning: String { t("em execução", "running") }
    static var statusInputs: String { t("entradas", "inputs") }
    static var nothing: String { t("(nada)", "(nothing)") }
    static var unknown: String { t("desconhecida", "unknown") }

    static func yesNo(_ value: Bool) -> String {
        value ? t("sim", "yes") : t("não", "no")
    }
}
